import Postbox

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
    if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
        return messageId.peerId
    }
    if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 {
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
    }
    return nil
}
