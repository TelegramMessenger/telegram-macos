import PlatformServices
import Postbox
import TelegramCore

enum NotificationKey {
    static func message(_ id: EngineMessage.Id) -> String { "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)" }
    static func reaction(_ id: EngineMessage.Id, author: EnginePeer.Id, value: MessageReaction.Reaction, timestamp: Int32) -> String {
        let prefix = "\(message(id))_\(author.toInt64())_\(timestamp)_"
        switch value {
        case let .builtin(emoji): return prefix + "b" + emoji
        case let .custom(fileId): return prefix + "c" + String(fileId)
        case .stars: return prefix + "s"
        }
    }
    static func deliveredMessage(_ id: EngineMessage.Id, accountId: AccountRecordId) -> String { "msg_\(accountId.int64)_\(message(id))" }
    static func deliveredStory(_ peerId: EnginePeer.Id, accountId: AccountRecordId) -> String { "story_\(accountId.int64)_\(peerId.toInt64())" }
}

public func getNotificationMessageId(userInfo: [AnyHashable: Any], for prefix: String) -> EngineMessage.Id? {
    guard let msgId = userInfo["\(prefix).message.id"] as? Int32, let msgNamespace = userInfo["\(prefix).message.namespace"] as? Int32, let namespace = userInfo["\(prefix).peer.namespace"] as? Int32, let id = userInfo["\(prefix).peer.id"] as? Int64 else { return nil }
    return EngineMessage.Id(peerId: EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(namespace), id: EnginePeer.Id.Id._internalFromInt64Value(id)), namespace: msgNamespace, id: msgId)
}

func setNotificationMessageId(_ messageId: EngineMessage.Id, for prefix: String, in userInfo: inout [String: Any]) {
    userInfo["\(prefix).message.id"] = messageId.id
    userInfo["\(prefix).message.namespace"] = messageId.namespace
    userInfo["\(prefix).peer.id"] = messageId.peerId.id._internalGetInt64Value()
    userInfo["\(prefix).peer.namespace"] = messageId.peerId.namespace._internalGetInt32Value()
}

public func notificationPeerId(_ userInfo: [AnyHashable: Any]) -> EnginePeer.Id? {
    if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") { return messageId.peerId }
    guard let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 else { return nil }
    return EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(namespace), id: EnginePeer.Id.Id._internalFromInt64Value(id))
}

public enum NotificationRead: Equatable { case chat, topic(Int64), wholeTopic(Int64), mention, reaction }

public func notificationReads(_ message: EngineMessage, isNewestInTopic: Bool) -> [NotificationRead] {
    if message.id.peerId.namespace == Namespaces.Peer.SecretChat { return [] }
    var reads: [NotificationRead] = message._asMessage().reactionsAttribute?.hasUnseen == true ? [.reaction] : []
    let isUnheard = message.attributes.contains { ($0 as? ConsumableContentMessageAttribute)?.consumed == false }
    if !isUnheard, message.attributes.contains(where: { $0 is ConsumablePersonalMentionMessageAttribute }) { reads.append(.mention) }
    if message.flags.isDisjoint(with: .IsIncomingMask) { return reads }
    guard let threadId = message.threadId, message.associatedThreadInfo != nil, message.peers[message.id.peerId]?.isForumOrMonoForum == true else { return reads + [.chat] }
    return reads + (isNewestInTopic ? [.wholeTopic(threadId)] : []) + [.topic(threadId)]
}

public func notificationBelongs(_ userInfo: [AnyHashable: Any], to peerIds: Set<EnginePeer.Id>, accountId: AccountRecordId) -> Bool {
    userInfo["accountId"] as? Int64 == accountId.int64 && notificationPeerId(userInfo).map(peerIds.contains) ?? false
}

public func notificationIsRead(_ userInfo: [AnyHashable: Any], in peerId: EnginePeer.Id, upTo maxId: EngineMessage.Id, accountId: AccountRecordId) -> Bool {
    guard userInfo["accountId"] as? Int64 == accountId.int64, let id = getNotificationMessageId(userInfo: userInfo, for: "reply") else { return false }
    return id.peerId == peerId && id <= maxId
}

public func readNotifications(_ notifications: [PlatformDeliveredNotification], accountId: AccountRecordId, transaction: Transaction) -> [PlatformDeliveredNotification] {
    notifications.filter { notification in
        guard notification.userInfo["accountId"] as? Int64 == accountId.int64, let id = getNotificationMessageId(userInfo: notification.userInfo, for: "reply") else { return false }
        return isReadOrDeleted(id, isUnseenReaction: notification.userInfo["reaction"] != nil, transaction: transaction)
    }
}

public func isReadOrDeleted(_ id: EngineMessage.Id, isUnseenReaction: Bool, transaction: Transaction) -> Bool {
    guard let message = transaction.getMessage(id) else { return true }
    if isUnseenReaction { return message.reactionsAttribute?.hasUnseen != true }
    guard message.flags.contains(.Incoming) else { return false }
    if let threadId = message.threadId, let thread = transaction.getMessageHistoryThreadInfo(peerId: id.peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
        return id.namespace == Namespaces.Message.Cloud && id.id <= thread.maxIncomingReadId
    }
    return transaction.getCombinedPeerReadState(id.peerId)?.isIncomingMessageIndexRead(message.index) ?? false
}

public func notificationReplyDestination(for target: EngineMessage.Id, peer: EnginePeer?, threadId: Int64?) -> (threadId: Int64?, replyTo: EngineMessageReplySubject?) {
    guard target.peerId.namespace == Namespaces.Peer.CloudUser else {
        return (nil, EngineMessageReplySubject(messageId: target, quote: nil, innerSubject: nil))
    }
    guard let peer, peer._asPeer().isForum else { return (nil, nil) }
    guard let threadId, threadId != EngineMessage.newTopicThreadId else { return (threadId, nil) }
    let topic = EngineMessage.Id(peerId: target.peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))
    return (threadId, EngineMessageReplySubject(messageId: topic, quote: nil, innerSubject: nil))
}
