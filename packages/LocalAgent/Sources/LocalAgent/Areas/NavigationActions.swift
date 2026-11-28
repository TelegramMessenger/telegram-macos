import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentNavigationEnvironment: AnyObject {
    func showGlobalSearch(_ query: String) -> Bool
    func showFolder(_ id: Int32?) -> Bool
    func showArchive() -> Bool
    func showChatSearch(_ chat: LocalAgentChat, query: String) -> Bool
    func appVersion() -> [String: Any]?
}

public extension LocalAgentNavigationEnvironment {
    func showGlobalSearch(_ query: String) -> Bool {
        return false
    }

    func showFolder(_ id: Int32?) -> Bool {
        return false
    }

    func showArchive() -> Bool {
        return false
    }

    func showChatSearch(_ chat: LocalAgentChat, query: String) -> Bool {
        return false
    }

    func appVersion() -> [String: Any]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func searchQuery(_ params: [String: Any]) -> Result<String, LocalAgentActionError> {
        guard let query = LocalAgentActionDispatcher.string(params["query"])?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return .failure(.invalid("query is required"))
        }
        guard query.count <= 200 else {
            return .failure(.invalid("query is at most 200 characters"))
        }
        return .success(query)
    }

    func performNavigation(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "show_search":
            return searchQuery(params).flatMap { query in
                self.confirmIfNeeded(rule, self.request(L10n.navigationActionsOpenSearch(query))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.showGlobalSearch(query) ? .success(["shown": true, "query": query]) : .failure(.failed(L10n.navigationActionsSearchUnavailable))
                }
            }
        case "show_folder":
            let reference = (LocalAgentActionDispatcher.string(params["folder"]) ?? (params["folder"] as? NSNumber)?.stringValue)?.lowercased()
            if reference == "archive" || reference == "archived" || reference == "archived chats" {
                return confirmIfNeeded(rule, request(L10n.navigationActionsShowYourArchivedChats)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.showArchive() ? .success(["shown": L10n.navigationActionsArchivedChats]) : .failure(.failed(L10n.navigationActionsChatListUnavailable))
                }
            }
            let target: Result<(id: Int32?, title: String), LocalAgentActionError>
            if reference == nil || reference == "all" || reference == "all chats" {
                target = .success((nil, "All Chats"))
            } else {
                target = folder(params).map { ($0.id, $0.title) }
            }
            return target.flatMap { target in
                self.confirmIfNeeded(rule, self.request(L10n.navigationActionsShowTheFolder(target.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.showFolder(target.id) else {
                        return .failure(.failed(L10n.navigationActionsChatListUnavailable))
                    }
                    var result: [String: Any] = ["shown": target.title]
                    if let id = target.id {
                        result["folder_id"] = Int(id)
                    }
                    return .success(result)
                }
            }
        case "show_chat_search":
            return chat(params, permissions: permissions).flatMap { chat in
                self.searchQuery(params).flatMap { query in
                    self.confirmIfNeeded(rule, self.request(L10n.navigationActionsSearchForOnYourScreen(chat.title, query))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        self.environment.showChatSearch(chat, query: query) ? .success(["shown": true, "chat": chat.json, "query": query]) : .failure(.failed(L10n.navigationActionsChatSearchUnavailable))
                    }
                }
            }
        case "app_version":
            return confirmIfNeeded(rule, request(L10n.navigationActionsSeeWhichTelegramVersionIsRunning)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let version = self.environment.appVersion() else {
                    return .failure(.failed(L10n.navigationActionsVersionUnavailable))
                }
                return .success(version)
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func showGlobalSearch(_ query: String) -> Bool {
        guard let hook = LocalAgentHooks.shared?.globalSearch else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            hook(context, query)
        }
        return true
    }

    func showFolder(_ id: Int32?) -> Bool {
        guard let hook = LocalAgentHooks.shared?.showFolder else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            hook(context, id)
        }
        return true
    }

    func showArchive() -> Bool {
        guard let hook = LocalAgentHooks.shared?.showArchive else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            hook(context)
        }
        return true
    }

    func showChatSearch(_ chat: LocalAgentChat, query: String) -> Bool {
        guard let hook = LocalAgentHooks.shared?.chatSearch, let peerId = peerId(chat) else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            hook(context, peerId, query)
        }
        return true
    }

    func appVersion() -> [String: Any]? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = info["CFBundleShortVersionString"] as? String else {
            return nil
        }
        var result: [String: Any] = ["version": version, "macos": ProcessInfo.processInfo.operatingSystemVersionString]
        if let build = info["CFBundleVersion"] as? String {
            result["build"] = build
        }
        if let hook = LocalAgentHooks.shared?.updateStatus {
            if let status = wait(hook() |> take(1), timeout: 3) {
                result["update"] = status
            }
        } else {
            result["update"] = ["state": "app_store", "note": "This build gets its updates from the Mac App Store."]
        }
        return result
    }
}
