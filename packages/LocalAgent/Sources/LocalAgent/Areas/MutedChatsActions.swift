import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentMutedChatsEnvironment: AnyObject {
    func mutedUntil(_ chats: [LocalAgentChat]) -> [String: Int32]
}

public extension LocalAgentMutedChatsEnvironment {
    func mutedUntil(_ chats: [LocalAgentChat]) -> [String: Int32] {
        return [:]
    }
}

extension LocalAgentActionDispatcher {
    static let mutedForever: Int32 = Int32.max - 1

    func performMutedChats(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "muted_chats" else {
            return nil
        }
        let chats = visibleChats(limit: 500, permissions: permissions)
        let muted = environment.mutedUntil(chats)
        let now = Int32(Date().timeIntervalSince1970)
        let formatter = ISO8601DateFormatter()
        let limit = LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1 ... 200)
        let found = chats.compactMap { chat -> [String: Any]? in
            guard let until = muted[chat.id], until > now else {
                return nil
            }
            var object: [String: Any] = ["chat": chat.json]
            object["muted_until"] = until >= LocalAgentActionDispatcher.mutedForever ? "forever" : formatter.string(from: Date(timeIntervalSince1970: TimeInterval(until)))
            return object
        }
        return .success(["count": found.count, "chats": Array(found.prefix(limit)), "note": "Unmute one with mute_chat (unmute: true)."])
    }
}

extension TelegramAgentEnvironment {
    func mutedUntil(_ chats: [LocalAgentChat]) -> [String: Int32] {
        let ids = chats.compactMap { chat in peerId(chat).map { (chat.id, $0) } }
        return wait(context.account.postbox.transaction { transaction -> [String: Int32] in
            var result: [String: Int32] = [:]
            for (id, peerId) in ids {
                if let settings = transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings, case let .muted(until) = settings.muteState {
                    result[id] = until
                }
            }
            return result
        }) ?? [:]
    }
}
