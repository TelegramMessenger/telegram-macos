import TelegramCore
import TelegramContext
import TelegramUtils
import ChatPermissions
import TelegramTheme

public func canDeleteMessage(_ message: EngineRawMessage, account: Account, chatLocation: ChatLocation, mode: ChatMode) -> Bool {
    if let contents = mode.customChatContents {
        if case .searchHashtag = contents.kind { return false }
        return true
    }
    guard chatLocation.threadMsgId != message.id, message.adAttribute == nil, !mode.isSavedMode else { return false }
    return canDelete(message, accountPeerId: account.peerId)
}

public func canForwardMessage(_ sourceMessage: EngineRawMessage, chatInteraction: any MessagePermissionSource) -> Bool {
    let message = sourceMessage.activeEphemeralReplacementMessage ?? sourceMessage
    let peer = message.peers[message.id.peerId]
    guard message.flags.isDisjoint(with: [.Failed, .Unsent]), !(peer is TelegramSecretChat) else { return false }
    if let attribute = message.attributes.lazy.compactMap({ $0 as? EphemeralMessageAttribute }).first, attribute.isForwardingDisabled {
        return false
    }
    if let contents = chatInteraction.permissionMode.customChatContents {
        if contents.canForwardMessages { return true }
        guard case .searchHashtag = contents.kind else { return false }
    }

    if message.isExpiredStory { return false }
    if message.consumableContent != nil, let autoclear = message.autoclearTimeout, autoclear.timeout <= 60 || autoclear.timeout == viewOnceTimeout {
        return false
    }
    guard !message.isScheduledMessage, message.adAttribute == nil,
          !message.isCopyProtected(cachedData: chatInteraction.permissionCachedData),
          !(message.extendedMedia is TelegramMediaAction) else { return false }
    if let user = peer as? TelegramUser, user.isUser, let timer = message.autoremoveAttribute, timer.timeout <= 60 {
        return false
    }
    return true
}

public func canReplyMessage(_ message: EngineRawMessage, peerId: EnginePeer.Id, chatLocation: ChatLocation, mode: ChatMode, threadData: EngineMessageHistoryThreadData? = nil) -> Bool {
    guard let peer = coreMessageMainPeer(message), !message.isScheduledMessage,
          message.flags.isDisjoint(with: [.Unsent, .Failed]) else { return false }
    if let contents = mode.customChatContents {
        if contents.allowsReplies { return true }
        if message.id.namespace == Namespaces.Message.Local { return false }
    }
    guard peerId == message.id.peerId, message.id.namespace != Namespaces.Message.Local || peerId.namespace == Namespaces.Peer.SecretChat else { return false }
    switch mode {
    case .history, .customChatContents:
        return true
    case let .thread(thread):
        guard case let .thread(data) = chatLocation, message.id.id != data.threadId else { return false }
        switch thread {
        case .comments, .replies, .topic:
            if let channel = peer as? TelegramChannel, channel.hasPermission(.sendSomething) { return true }
            return peer.canSendMessage(false, threadData: threadData)
        case .savedMessages, .saved:
            return false
        }
    case .scheduled, .pinned, .customLink, .preview:
        return false
    }
}

public func canEditMessage(_ message: EngineRawMessage, chatInteraction: any MessagePermissionSource, context: any AccountContextProtocol, ignorePoll: Bool = false) -> Bool {
    if let contents = chatInteraction.permissionMode.customChatContents {
        if case .searchHashtag = contents.kind { return false }
        if case .welcomeMessages = contents.kind {
            return message.id.namespace == Namespaces.Message.WelcomeMessageCloud && message.flags.isDisjoint(with: [.Unsent, .Failed])
        }
        if contents.kind.isAIAssistant {
            return !message.flags.contains(.Incoming) && message.author?.id == context.peerId && message.media.isEmpty
        }
        return true
    }

    let media = message.anyMedia.map(EngineMedia.init)
    return canEditMessage(EngineMessage(message), media: media, isAnimatedEmoji: isAnimatedEmoji(media), accountPeerId: context.peerId,
                          timestamp: context.account.network.getApproximateRemoteTimestamp(), interval: context.limitConfiguration.maxMessageEditingInterval, ignorePoll: ignorePoll)
}

private func isAnimatedEmoji(_ media: EngineMedia?) -> Bool {
    guard case let .file(file)? = media else { return false }
    return file.isEmojiAnimatedSticker
}

public func canFactCheck(_ message: EngineRawMessage) -> Bool {
    let media = message.anyMedia.map(EngineMedia.init)
    return !isAnimatedEmoji(media) && !hasFixedContent(media, isAnimatedEmoji: false)
}

public func canReportMessage(_ message: EngineRawMessage, _ context: any AccountContextProtocol) -> Bool {
    if message.isScheduledMessage || message.flags.contains(.Failed) || message.flags.contains(.Sending) {
        return false
    }
    if message.id.namespace == Namespaces.Message.Local {
        return false
    }
    if let peer = coreMessageMainPeer(message), message.author?.id != context.peerId {
        if message.flags.contains(.Incoming) {
            return peer.isChannel || peer.isGroup || peer.isSupergroup || (message.chatPeer(context.peerId)?.isBot == true)
        }
    }
    return false
}
