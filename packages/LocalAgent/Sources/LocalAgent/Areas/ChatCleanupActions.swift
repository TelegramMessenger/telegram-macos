import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentInactiveChat: Equatable {
    public let chat: LocalAgentChat
    public let lastActive: Int32
    public let members: Int?

    public init(chat: LocalAgentChat, lastActive: Int32, members: Int?) {
        self.chat = chat
        self.lastActive = lastActive
        self.members = members
    }
}

public struct LocalAgentForumMode: Equatable {
    public let isForum: Bool
    public let tabs: Bool

    public init(isForum: Bool, tabs: Bool) {
        self.isForum = isForum
        self.tabs = tabs
    }
}

public protocol LocalAgentChatCleanupEnvironment: AnyObject {
    func inactiveChats() -> [LocalAgentInactiveChat]?
    func forumMode(_ chat: LocalAgentChat) -> LocalAgentForumMode?
    func setForumMode(_ chat: LocalAgentChat, mode: LocalAgentForumMode) -> String?
}

public extension LocalAgentChatCleanupEnvironment {
    func inactiveChats() -> [LocalAgentInactiveChat]? {
        return nil
    }

    func forumMode(_ chat: LocalAgentChat) -> LocalAgentForumMode? {
        return nil
    }

    func setForumMode(_ chat: LocalAgentChat, mode: LocalAgentForumMode) -> String? {
        return "forum settings are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performChatCleanup(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "inactive_chats":
            return confirmIfNeeded(rule, request(L10n.chatCleanupActionsSeeInactiveChats)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let found = self.environment.inactiveChats() else {
                    return .failure(.failed(L10n.chatCleanupActionsListLoadFailed))
                }
                let formatter = ISO8601DateFormatter()
                let chats = found.filter { !permissions.isBlocked($0.chat) }.sorted { $0.lastActive < $1.lastActive }.map { item -> [String: Any] in
                    var object = item.chat.json
                    object["last_active"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.lastActive)))
                    if let members = item.members {
                        object["members"] = members
                    }
                    return object
                }
                return .success(["chats": chats, "note": chats.isEmpty ? L10n.chatCleanupActionsInactiveChatsNote : L10n.chatCleanupActionsOldestActivityNote])
            }
        case "set_forum":
            return administeredChat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard chat.kind == .group else {
                    return .failure(.invalid("topics are for groups, not channels"))
                }
                guard let current = self.environment.forumMode(chat) else {
                    return .failure(.failed(L10n.chatCleanupActionsTopicsUnavailable(chat.title)))
                }
                let enabled = params["enabled"] as? Bool ?? current.isForum
                let layout = LocalAgentActionDispatcher.string(params["layout"])?.lowercased()
                if let layout, layout != "tabs", layout != "list" {
                    return .failure(.invalid("layout is tabs or list"))
                }
                guard params["enabled"] != nil || layout != nil else {
                    return .success(["chat": chat.json, "topics": current.isForum, "layout": current.tabs ? "tabs" : "list"])
                }
                let mode = LocalAgentForumMode(isForum: enabled, tabs: layout.map { $0 == "tabs" } ?? current.tabs)
                guard mode != current else {
                    return .success(["chat": chat.json, "topics": mode.isForum, "layout": mode.tabs ? "tabs" : "list", "changed": false])
                }
                let text = mode.isForum ? (current.isForum ? L10n.chatCleanupActionsChangeTopicsLayout(chat.title, mode.tabs ? L10n.chatCleanupActionsTabs : L10n.chatCleanupActionsAList) : L10n.chatCleanupActionsEnableTopics(chat.title, mode.tabs ? L10n.chatCleanupActionsTabs : L10n.chatCleanupActionsAList)) : L10n.chatCleanupActionsDisableTopics(chat.title)
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: mode.isForum && !current.isForum ? L10n.chatCleanupActionsTurnOnTopics : (mode.isForum ? L10n.chatCleanupActionsChangeTopics : L10n.chatCleanupActionsTurnOffTopics), text: text, actionTitle: mode.isForum ? L10n.chatCleanupActionsSave : L10n.chatCleanupActionsTurnOff)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setForumMode(chat, mode: mode) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "topics": mode.isForum, "layout": mode.tabs ? "tabs" : "list", "changed": true])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func inactiveChats() -> [LocalAgentInactiveChat]? {
        return wait(context.engine.peers.inactiveChannelList() |> take(1), timeout: 20).map { list in
            list.map { LocalAgentInactiveChat(chat: self.chat(from: $0.peer._asPeer(), unread: nil), lastActive: $0.lastActivityDate, members: $0.participantsCount.map(Int.init)) }
        }
    }

    func forumMode(_ chat: LocalAgentChat) -> LocalAgentForumMode? {
        guard let peerId = peerId(chat), let channel = wait(context.account.postbox.transaction { $0.getPeer(peerId) as? TelegramChannel }).flatMap({ $0 }), case .group = channel.info, !channel.flags.contains(.isMonoforum), channel.hasPermission(.changeInfo) else {
            return nil
        }
        return LocalAgentForumMode(isForum: channel.flags.contains(.isForum), tabs: channel.flags.contains(.displayForumAsTabs))
    }

    func setForumMode(_ chat: LocalAgentChat, mode: LocalAgentForumMode) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.chatCleanupActionsChatUnavailable
        }
        let signal = context.engine.peers.setChannelForumMode(id: peerId, isForum: mode.isForum, displayForumAsTabs: mode.tabs) |> map { _ in () } |> then(.single(()))
        guard wait(signal, timeout: 15) != nil else {
            return L10n.chatCleanupActionsAnswerTimedOut
        }
        return forumMode(chat) == mode ? nil : L10n.chatCleanupActionsChangeFailed
    }
}
