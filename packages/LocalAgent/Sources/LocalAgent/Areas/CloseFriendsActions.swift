import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentCloseFriendsEnvironment: AnyObject {
    func closeFriends() -> [LocalAgentChat]?
    func setCloseFriends(_ friends: [LocalAgentChat]) -> String?
}

public extension LocalAgentCloseFriendsEnvironment {
    func closeFriends() -> [LocalAgentChat]? {
        return nil
    }

    func setCloseFriends(_ friends: [LocalAgentChat]) -> String? {
        return "close friends are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performCloseFriends(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "close_friends" else {
            return nil
        }
        guard let current = environment.closeFriends() else {
            return .failure(.failed(L10n.closeFriendsActionsLoadFailed))
        }
        return chats(params, key: "add", permissions: permissions).flatMap { add in
            self.chats(params, key: "remove", permissions: permissions).flatMap { remove -> Result<Any, LocalAgentActionError> in
                if let notUser = (add + remove).first(where: { $0.kind != .user }) {
                    return .failure(.invalid(L10n.closeFriendsActionsPersonRequired(notUser.title)))
                }
                let removing = Set(remove.map { $0.id })
                var updated = current.filter { !removing.contains($0.id) }
                for friend in add where !updated.contains(where: { $0.id == friend.id }) {
                    updated.append(friend)
                }
                guard updated.map({ $0.id }) != current.map({ $0.id }) else {
                    return .success(["count": current.count, "close_friends": current.map { $0.json }, "note": "Pass add or remove with people to change the list. Close friends see stories posted for close friends."])
                }
                var changes: [String] = []
                let added = add.filter { friend in !current.contains { $0.id == friend.id } }
                if !added.isEmpty {
                    changes.append(L10n.closeFriendsActionsAddFriends(added.map { $0.title }.joined(separator: ", ")))
                }
                let dropped = current.filter { removing.contains($0.id) }
                if !dropped.isEmpty {
                    changes.append(L10n.closeFriendsActionsRemoveFriends(dropped.map { $0.title }.joined(separator: ", ")))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.closeFriendsActionsChangeCloseFriends, text: L10n.closeFriendsActionsChangeFriends(changes.joined(separator: " and ")), actionTitle: L10n.closeFriendsActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.setCloseFriends(updated).map { .failure(.failed($0)) } ?? .success(["count": updated.count, "close_friends": updated.map { $0.json }])
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func closeFriends() -> [LocalAgentChat]? {
        return wait(context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.CloseFriends()), timeout: 20).map { peers in
            peers.map { self.chat(from: $0._asPeer(), unread: nil) }
        }
    }

    func setCloseFriends(_ friends: [LocalAgentChat]) -> String? {
        let ids = friends.compactMap { peerId($0) }
        let signal = context.engine.privacy.updateCloseFriends(peerIds: ids) |> map { _ in true } |> `catch` { _ in Signal<Bool, NoError>.single(false) } |> then(.single(true))
        return wait(signal |> take(1), timeout: 20) == true ? nil : L10n.closeFriendsActionsUpdateFailed
    }
}
