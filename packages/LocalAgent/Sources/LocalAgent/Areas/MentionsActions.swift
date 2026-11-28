import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentMentionsEnvironment: AnyObject {
    func unreadMentionCounts(_ chats: [LocalAgentChat]) -> [String: (mentions: Int, reactions: Int)]
    func firstUnreadMention(in chat: LocalAgentChat) -> Int32?
}

public extension LocalAgentMentionsEnvironment {
    func unreadMentionCounts(_ chats: [LocalAgentChat]) -> [String: (mentions: Int, reactions: Int)] {
        return [:]
    }

    func firstUnreadMention(in chat: LocalAgentChat) -> Int32? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performMentions(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "unread_mentions" else {
            return nil
        }
        let chats = visibleChats(limit: 500, permissions: permissions)
        let counts = environment.unreadMentionCounts(chats)
        let limit = LocalAgentActionDispatcher.int(params["limit"], default: 10, range: 1 ... 30)
        let found = chats.filter { counts[$0.id] != nil }.prefix(limit).map { chat -> [String: Any] in
            let count = counts[chat.id] ?? (0, 0)
            var object: [String: Any] = ["chat": chat.json]
            if count.mentions > 0 {
                object["unread_mentions"] = count.mentions
                if let first = self.environment.firstUnreadMention(in: chat) {
                    object["first_mention_id"] = Int(first)
                }
            }
            if count.reactions > 0 {
                object["unread_reactions"] = count.reactions
            }
            return object
        }
        return .success(["chats": found, "count": found.count, "note": "Read mentions with message_context (chat and first_mention_id); see reactions with read_messages. mark_read clears both."])
    }
}

extension TelegramAgentEnvironment {
    func unreadMentionCounts(_ chats: [LocalAgentChat]) -> [String: (mentions: Int, reactions: Int)] {
        let ids = chats.compactMap { chat in peerId(chat).map { (chat.id, $0) } }
        return wait(context.account.postbox.transaction { transaction -> [String: (mentions: Int, reactions: Int)] in
            var result: [String: (mentions: Int, reactions: Int)] = [:]
            for (id, peerId) in ids {
                let count: (MessageCounterKind) -> Int = { kind in
                    Int(transaction.getMessageCounterStats(MessageCounterKey(peerId: peerId, threadId: nil, kind: kind))?.count ?? 0)
                }
                let mentions = count(.mention)
                let reactions = count(.reaction)
                if mentions > 0 || reactions > 0 {
                    result[id] = (mentions, reactions)
                }
            }
            return result
        }) ?? [:]
    }

    func firstUnreadMention(in chat: LocalAgentChat) -> Int32? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        let signal = context.engine.messages.earliestUnseenPersonalMentionMessage(peerId: peerId, threadId: nil) |> filter { $0 != .loading } |> take(1)
        guard case let .result(messageId)? = wait(signal, timeout: 15) else {
            return nil
        }
        return messageId?.id
    }
}
