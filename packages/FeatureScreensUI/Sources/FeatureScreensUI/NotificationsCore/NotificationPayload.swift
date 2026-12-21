import Postbox
import TelegramCore

enum NotificationKey {
    static func message(_ id: MessageId) -> String { "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)" }
    static func reaction(_ id: MessageId, author: PeerId, value: MessageReaction.Reaction, timestamp: Int32) -> String {
        let prefix = "\(message(id))_\(author.toInt64())_\(timestamp)_"
        switch value {
        case let .builtin(emoji): return prefix + "b" + emoji
        case let .custom(fileId): return prefix + "c" + String(fileId)
        case .stars: return prefix + "s"
        }
    }
    static func deliveredMessage(_ id: MessageId, accountId: AccountRecordId) -> String { "msg_\(accountId.int64)_\(message(id))" }
    static func deliveredStory(_ peerId: PeerId, accountId: AccountRecordId) -> String { "story_\(accountId.int64)_\(peerId.toInt64())" }
}

public func getNotificationMessageId(userInfo: [AnyHashable: Any], for prefix: String) -> MessageId? {
    if let msgId = userInfo["\(prefix).message.id"] as? Int32, let msgNamespace = userInfo["\(prefix).message.namespace"] as? Int32, let namespace = userInfo["\(prefix).peer.namespace"] as? Int32, let id = userInfo["\(prefix).peer.id"] as? Int64 {
        return MessageId(peerId: PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id)), namespace: msgNamespace, id: msgId)
    }
    return nil
}

func setNotificationMessageId(_ messageId: MessageId, for prefix: String, in userInfo: inout [String: Any]) {
    userInfo["\(prefix).message.id"] = messageId.id
    userInfo["\(prefix).message.namespace"] = messageId.namespace
    userInfo["\(prefix).peer.id"] = messageId.peerId.id._internalGetInt64Value()
    userInfo["\(prefix).peer.namespace"] = messageId.peerId.namespace._internalGetInt32Value()
}

public func notificationPeerId(_ userInfo: [AnyHashable: Any]) -> PeerId? {
    if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") { return messageId.peerId }
    if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 {
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
    }
    return nil
}
