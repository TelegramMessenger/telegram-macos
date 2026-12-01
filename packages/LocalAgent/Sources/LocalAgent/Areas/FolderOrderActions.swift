import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentFolderOrderEnvironment: AnyObject {
    func reorderFolders(_ ids: [Int32]) -> Bool
    func folderTags() -> (shown: Bool, premium: Bool)?
    func showFolderTags(_ show: Bool) -> Bool
}

public extension LocalAgentFolderOrderEnvironment {
    func reorderFolders(_ ids: [Int32]) -> Bool {
        return false
    }

    func folderTags() -> (shown: Bool, premium: Bool)? {
        return nil
    }

    func showFolderTags(_ show: Bool) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performFolderOrder(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        if action == "folder_tags" {
            return performFolderTags(params: params, rule: rule)
        }
        guard action == "reorder_folders" else {
            return nil
        }
        guard let references = params["order"] as? [Any], !references.isEmpty else {
            return .failure(.invalid("order is required: folder ids or names, first one goes on top"))
        }
        guard let folders = environment.folders() else {
            return .failure(.failed(L10n.folderOrderActionsFoldersLoadFailed))
        }
        var picked: [LocalAgentFolder] = []
        for reference in references {
            let text = LocalAgentActionDispatcher.string(reference) ?? (reference as? NSNumber)?.stringValue
            guard let text else {
                return .failure(.invalid("order holds folder ids or names"))
            }
            switch folder(["folder": text]) {
            case let .success(match):
                if !picked.contains(match) {
                    picked.append(match)
                }
            case let .failure(error):
                return .failure(error)
            }
        }
        let order = picked + folders.filter { !picked.contains($0) }
        guard order.map({ $0.id }) != folders.map({ $0.id }) else {
            return .success(["folders": order.map { $0.json }, "note": "The folders are already in this order."])
        }
        let names = order.map { "“\($0.title)”" }.joined(separator: ", ")
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.folderOrderActionsReorderFoldersTitle, text: L10n.folderOrderActionsReorderFoldersConfirmation(names), actionTitle: L10n.folderOrderActionsReorder)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.reorderFolders(order.map { $0.id }) ? .success(["folders": order.map { $0.json }]) : .failure(.failed(L10n.folderOrderActionsReorderFoldersFailed))
        }
    }
}

extension LocalAgentActionDispatcher {
    func performFolderTags(params: [String: Any], rule: LocalAgentRule) -> Result<Any, LocalAgentActionError> {
        guard let current = environment.folderTags() else {
            return .failure(.failed(L10n.folderOrderActionsSettingsLoadFailed))
        }
        guard let show = params["show"] as? Bool, show != current.shown else {
            return .success(["shown": current.shown, "premium": current.premium, "note": "Pass show: true or false to change whether chats show their folder color tags."])
        }
        guard !show || current.premium else {
            return .failure(.failed(L10n.folderOrderActionsFolderTagsPremiumRequired))
        }
        let text = show ? L10n.folderOrderActionsShowFolderTags : L10n.folderOrderActionsHideFolderTags
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.folderOrderActionsChangeFolderTagsTitle, text: L10n.folderOrderActionsChangeConfirmation(text), actionTitle: L10n.folderOrderActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.showFolderTags(show) ? .success(["shown": show]) : .failure(.failed(L10n.folderOrderActionsChangeFolderTagsFailed))
        }
    }
}

extension TelegramAgentEnvironment {
    func folderTags() -> (shown: Bool, premium: Bool)? {
        guard let shown = wait(context.engine.data.get(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags()), timeout: 20) else {
            return nil
        }
        let premium = wait(context.account.postbox.transaction { ($0.getPeer(self.context.peerId) as? TelegramUser)?.isPremium ?? false }) ?? false
        return (shown, premium)
    }

    func showFolderTags(_ show: Bool) -> Bool {
        context.engine.peers.updateChatListFiltersDisplayTags(isEnabled: show)
        return true
    }

    func reorderFolders(_ ids: [Int32]) -> Bool {
        let signal = context.engine.peers.updateChatListFiltersInteractively { filters in
            let moving = filters.filter { filter in
                if case .filter = filter {
                    return true
                }
                return false
            }
            let sorted = moving.sorted { lhs, rhs in
                (ids.firstIndex(of: lhs.id) ?? Int.max) < (ids.firstIndex(of: rhs.id) ?? Int.max)
            }
            var iterator = sorted.makeIterator()
            return filters.map { filter in
                if case .filter = filter {
                    return iterator.next() ?? filter
                }
                return filter
            }
        }
        return wait(signal) != nil
    }
}
