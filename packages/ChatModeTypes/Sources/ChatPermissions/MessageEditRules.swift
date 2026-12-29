import TelegramCore

package func canManageOwnChannelPost(_ flags: EngineMessage.Flags, isService: Bool, channel: TelegramChannel) -> Bool {
    channel.hasPermission(.sendText) && !flags.contains(.Incoming) && !isService
}

package func hasFixedContent(_ media: EngineMedia?, isAnimatedEmoji: Bool, ignorePoll: Bool = false) -> Bool {
    switch media {
    case let .file(file):
        return file.isStaticSticker || (file.isAnimatedSticker && !isAnimatedEmoji) || file.isInstantVideo
    case .contact, .action, .geo, .dice:
        return true
    case .poll:
        return !ignorePoll
    default:
        return false
    }
}

public func canEditMessage(_ message: EngineMessage, media: EngineMedia?, isAnimatedEmoji: Bool, accountPeerId: EnginePeer.Id, timestamp: Int32, interval: Int32, ignorePoll: Bool = false) -> Bool {
    let peer = message.peers[message.id.peerId]
    guard message.forwardInfo == nil, message.flags.isDisjoint(with: [.Unsent, .Failed]),
          message.id.namespace != Namespaces.Message.Local, !(message.media.first is TelegramMediaStory),
          !(peer is TelegramSecretChat), !hasFixedContent(media, isAnimatedEmoji: isAnimatedEmoji, ignorePoll: ignorePoll) else {
        return false
    }

    var withinLimit = Int(message.timestamp) + Int(interval) > timestamp || message.media.first is TelegramMediaTodo
    var sawSuggestion = false
    for attribute in message.attributes {
        if attribute is InlineBotMessageAttribute { return false }
        if let timer = attribute as? AutoremoveTimeoutMessageAttribute, timer.timeout <= 60 { return false }
        if !sawSuggestion, let suggestion = attribute as? SuggestedPostMessageAttribute {
            sawSuggestion = true
            if suggestion.state == nil { withinLimit = true }
        }
    }

    if let channel = peer as? TelegramChannel {
        if case .broadcast = channel.info {
            if Namespaces.Message.allScheduled.contains(message.id.namespace) {
                return channel.hasPermission(.sendText) || channel.hasPermission(.editAllMessages)
            }
            guard withinLimit || channel.hasPermission(.pinMessages) else { return false }
            return channel.hasPermission(.editAllMessages) || canManageOwnChannelPost(message.flags, isService: message.media.first is TelegramMediaAction, channel: channel)
        }
        if case .group = channel.info, !message.flags.contains(.Incoming) {
            return withinLimit || channel.hasPermission(.pinMessages)
        }
    }
    return message.id.peerId == accountPeerId || (withinLimit && !message.effectivelyIncoming(accountPeerId))
}
