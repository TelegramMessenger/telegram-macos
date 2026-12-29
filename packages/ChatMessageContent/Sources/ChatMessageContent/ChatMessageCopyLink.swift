import TelegramCore

public enum ChatMessageCopyLinkKind: Equatable {
    case channelMessage
    case directMessages
}

public func chatMessageCopyLinkKind(messageId: EngineMessage.Id, peer: EnginePeer?, getPeer: (EnginePeer.Id) -> EnginePeer?, isService: Bool) -> ChatMessageCopyLinkKind? {
    guard messageId.namespace == Namespaces.Message.Cloud, case let .channel(channel)? = peer, !isService else {
        return nil
    }
    if channel.isMonoForum {
        guard let mainChannelId = channel.linkedMonoforumId, case let .channel(mainChannel)? = getPeer(mainChannelId), mainChannel.hasPermission(.manageDirect) else {
            return nil
        }
        return .directMessages
    }
    return .channelMessage
}

public func chatMessageCopyLink(exportedLink: String?, messageId: EngineMessage.Id, kind: ChatMessageCopyLinkKind) -> String? {
    if let exportedLink { return exportedLink }
    guard kind == .directMessages else { return nil }
    return "https://t.me/c/\(messageId.peerId.id._internalGetInt64Value())/\(messageId.id)"
}
