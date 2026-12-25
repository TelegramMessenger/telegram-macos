import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import ChatPermissions
import TelegramTheme

public func canDeleteMessage(_ message:Message, account:Account, chatLocation: ChatLocation, mode: ChatMode) -> Bool {

    if case .searchHashtag = mode.customChatContents?.kind {
        return false
    }

    if mode.customChatContents != nil {
        return true
    }
    if chatLocation.threadMsgId == message.id {
        return false
    }
    if message.adAttribute != nil {
        return false
    }
    if mode.isSavedMode {
        return false
    }

    return canDelete(message, accountPeerId: account.peerId)
}

public func canForwardMessage(_ sourceMessage: Message, chatInteraction: any MessagePermissionSource) -> Bool {
    let message = messageForForwarding(sourceMessage)

    if let attribute = message.attributes.first(where: { $0 is EphemeralMessageAttribute }) as? EphemeralMessageAttribute, attribute.isForwardingDisabled {
        return false
    }
        
    if message.peers[message.id.peerId] is TelegramSecretChat {
        return false
    }
    
    if let customChatContents = chatInteraction.permissionMode.customChatContents {
        if customChatContents.canForwardMessages {
            return !message.flags.contains(.Failed) && !message.flags.contains(.Unsent)
        }
        if case .searchHashtag = customChatContents.kind {
        } else {
            return false
        }
    }
    
    if message.isExpiredStory {
        return false
    }
    
    
    if message.consumableContent != nil, let autoclear = message.autoclearTimeout, autoclear.timeout <= 60 || autoclear.timeout == viewOnceTimeout {
        return false
    }
    
    if message.flags.contains(.Failed) || message.flags.contains(.Unsent) {
        return false
    }
    if message.isScheduledMessage {
        return false
    }
    if message.adAttribute != nil {
        return false
    }
    if message.isCopyProtected(cachedData: chatInteraction.permissionCachedData) {
        return false
    }

    if message.extendedMedia is TelegramMediaAction {
        return false
    }
    
    if let peer = message.peers[message.id.peerId] as? TelegramGroup {
        if peer.flags.contains(.copyProtectionEnabled) {
            return false
        }
    }
    if let peer = message.peers[message.id.peerId] as? TelegramChannel {
        if peer.flags.contains(.copyProtectionEnabled) {
            return false
        }
    }
    
    if let peer = message.peers[message.id.peerId] as? TelegramUser {
        if peer.isUser, let timer = message.autoremoveAttribute {
            if timer.timeout <= 60 {
                return false;
            }
        }
    }
    
    return true
}

public func canReplyMessage(_ message: Message, peerId: PeerId, chatLocation: ChatLocation, mode: ChatMode, threadData: MessageHistoryThreadData? = nil) -> Bool {
    if let peer = coreMessageMainPeer(message) {
        if message.isScheduledMessage {
            return false
        }
        if let contents = mode.customChatContents, contents.allowsReplies {
            return !message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
        }
        if mode.customChatContents != nil, message.id.namespace == Namespaces.Message.Local {
            return false
        }
        if peerId == message.id.peerId, !message.flags.contains(.Unsent) && !message.flags.contains(.Failed) && (message.id.namespace != Namespaces.Message.Local || message.id.peerId.namespace == Namespaces.Peer.SecretChat) {
            
            switch mode {
            case .history, .customChatContents:
                if let channel = peer as? TelegramChannel, channel.hasPermission(.sendSomething) {
                    return true
                } else {
                    return true//peer.canSendMessage(false, threadData: threadData)
                }
            case .scheduled:
                return false
            case let .thread(mode):
                if case let .thread(data) = chatLocation {
                    switch mode {
                    case .comments, .replies, .topic:
                        if message.id.id == data.threadId {
                            return false
                        }
                        if let channel = peer as? TelegramChannel, channel.hasPermission(.sendSomething) {
                            return true
                        } else {
                            return peer.canSendMessage(false, threadData: threadData)
                        }
                    case .savedMessages:
                        return false
                    case .saved:
                        return false
                    }
                }
            case .pinned:
                return false
            case .customLink:
                return false
            case .preview:
                return false
            }
        }
    }
    return false
}

public func canEditMessage(_ message:Message, chatInteraction: any MessagePermissionSource, context: any AccountContextProtocol, ignorePoll: Bool = false) -> Bool {
    
    
    if case .searchHashtag = chatInteraction.permissionMode.customChatContents?.kind {
        return false
    }
    
    if case .welcomeMessages = chatInteraction.permissionMode.customChatContents?.kind {
        return message.id.namespace == Namespaces.Message.WelcomeMessageCloud
            && !message.flags.contains(.Unsent)
            && !message.flags.contains(.Failed)
    }

    if chatInteraction.permissionMode.customChatContents?.kind.isAIAssistant == true {
        return !message.flags.contains(.Incoming) && message.author?.id == context.peerId && message.media.isEmpty
    }

    if chatInteraction.permissionMode.customChatContents != nil {
        return true
    }
    
    return canEditMessage(message, media: message.anyMedia, isAnimatedEmoji: message.anyMedia.map(isAnimatedEmoji) == true, accountPeerId: context.peerId,
                          timestamp: context.account.network.getApproximateRemoteTimestamp(), interval: context.limitConfiguration.maxMessageEditingInterval, ignorePoll: ignorePoll)
}

private func isAnimatedEmoji(_ media: Media) -> Bool {
    (media as? TelegramMediaFile)?.isEmojiAnimatedSticker == true
}

public func canFactCheck(_ message: Message) -> Bool {
    guard let media = message.anyMedia else { return true }
    return !hasFixedContent(media, isAnimatedEmoji: isAnimatedEmoji(media)) && !(media is TelegramMediaPoll) && !isAnimatedEmoji(media)
}

public func canReportMessage(_ message: Message, _ context: any AccountContextProtocol) -> Bool {
    if message.isScheduledMessage || message.flags.contains(.Failed) || message.flags.contains(.Sending) {
        return false
    }
    if message.id.namespace == Namespaces.Message.Local {
        return false
    }
//    if let peer = message.peers[message.id.peerId], peer.isUser {
//        if context.timestamp - message.timestamp < 12 * 60 * 60 {
//            return true
//        }
//    }
    if let peer = coreMessageMainPeer(message), message.author?.id != context.peerId {
        if message.flags.contains(.Incoming) {
            return peer.isChannel || peer.isGroup || peer.isSupergroup || (message.chatPeer(context.peerId)?.isBot == true)
        }
    }
    return false
}
