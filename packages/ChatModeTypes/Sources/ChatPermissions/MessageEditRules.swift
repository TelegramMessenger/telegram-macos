import Postbox
import TelegramCore

package func canManageOwnChannelPost(_ message: Message, channel: TelegramChannel) -> Bool {
    channel.hasPermission(.sendText) && !message.flags.contains(.Incoming) && !(message.media.first is TelegramMediaAction)
}

package func hasFixedContent(_ media: Media, isAnimatedEmoji: Bool) -> Bool {
    if let file = media as? TelegramMediaFile {
        return file.isStaticSticker || (file.isAnimatedSticker && !isAnimatedEmoji) || file.isInstantVideo
    }
    return media is TelegramMediaContact || media is TelegramMediaAction || media is TelegramMediaMap || media is TelegramMediaDice
}

public func canEditMessage(_ message: Message, media: Media?, isAnimatedEmoji: Bool, accountPeerId: PeerId, timestamp: Int32, interval: Int32, ignorePoll: Bool = false) -> Bool {
    if message.forwardInfo != nil {
        return false
    }
    
    if message.flags.contains(.Unsent) || message.flags.contains(.Failed) || message.id.namespace == Namespaces.Message.Local {
        return false
    }
    
    if message.media.first is TelegramMediaStory {
        return false
    }
    
    if message.peers[message.id.peerId] is TelegramSecretChat {
        return false
    }
    
    if let media, hasFixedContent(media, isAnimatedEmoji: isAnimatedEmoji) || (media is TelegramMediaPoll && !ignorePoll) {
        return false
    }
    
    for attr in message.attributes {
        if attr is InlineBotMessageAttribute {
            return false
        } else if let attr = attr as? AutoremoveTimeoutMessageAttribute, attr.timeout <= 60 {
            return false
        }
    }
//    if !chatInteraction.hasSetDestructiveTimer {
//        return false
//    }
    
    var timeInCondition = Int(message.timestamp) + Int(interval) > timestamp
    
    if message.media.first is TelegramMediaTodo {
        timeInCondition = true
    }
    if let attr = message.attributes.lazy.compactMap({ $0 as? SuggestedPostMessageAttribute }).first, attr.state == nil {
        timeInCondition = true
    }
    
    if let peer = message.peers[message.id.peerId] as? TelegramChannel {
        if case .broadcast = peer.info {
            if Namespaces.Message.allScheduled.contains(message.id.namespace) {
                return peer.hasPermission(.sendText) || peer.hasPermission(.editAllMessages)
            }
            if peer.hasPermission(.pinMessages) {
                timeInCondition = true
            }
            return timeInCondition && (peer.hasPermission(.editAllMessages) || canManageOwnChannelPost(message, channel: peer))
        } else if case .group = peer.info {
            if !message.flags.contains(.Incoming) {
                if peer.hasPermission(.pinMessages) {
                    return true
                }
                return timeInCondition
            }
        }
    }
    
    if message.id.peerId == accountPeerId {
        return true
    }
    
    
    
    if message.effectivelyIncoming(accountPeerId) {
        return false
    }
    
    
    if !timeInCondition {
        return false
    }
    
    
    
    return !message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
}
