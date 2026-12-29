import TelegramCore
import ChatHistoryModel
import TelegramUtils

public enum ChatMessageEligibility {
    public static func hidesReply(to attribute: ReplyMessageAttribute, in message: EngineMessage, threadId: Int64?) -> Bool {
        if threadId == message.threadId && Int64(attribute.messageId.id) == threadId {
            return true
        }
        if !attribute.isQuote, attribute.messageId.peerId == message.id.peerId, Int64(attribute.messageId.id) == message.threadId,
           let action = message.associatedMessages[attribute.messageId]?.media.first as? TelegramMediaAction, case .topicCreated = action.action {
            return true
        }
        if !attribute.isQuote, attribute.quote == nil, attribute.innerSubject == nil,
           let topic = message.threadId, topic > 1,
           attribute.messageId.peerId == message.id.peerId,
           attribute.messageId.namespace == Namespaces.Message.Cloud,
           Int64(attribute.messageId.id) == topic,
           let user = message.peers[message.id.peerId] as? TelegramUser,
           let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
            return true
        }
        return message.media.first is TelegramMediaGiveawayResults
    }

    static func effectiveCommentMessage(_ entry: ChatHistoryEntry) -> EngineMessage? {
        switch entry {
        case let .MessageEntry(message, _, _, _, _, _, _):
            return EngineMessage(message)
        case let .groupedPhotos(entries, groupInfo: _):
            return entries.first?.message.map(EngineMessage.init)
        default:
            return nil
        }
    }

    public static func hasChannelCommentButton(for message: EngineMessage?, discussionGroupId: CachedChannelData.LinkedDiscussionPeerId) -> Bool {
        guard let message, let peer = message.peers[message.id.peerId] as? TelegramChannel,
              case let .broadcast(info) = peer.info, info.flags.contains(.hasDiscussionGroup) else {
            return false
        }
        if !message.flags.intersection([.Sending, .Failed, .Unsent]).isEmpty {
            switch discussionGroupId {
            case .unknown: return false
            case .known: return true
            }
        }
        guard let thread = message.attributes.first(where: { $0 is ReplyThreadMessageAttribute }) as? ReplyThreadMessageAttribute else { return false }
        switch discussionGroupId {
        case .unknown: return true
        case let .known(peerId): return thread.commentsPeerId == peerId
        }
    }

    public static func unsupportedMessage(in entry: ChatHistoryEntry) -> EngineMessage? {
        guard let message = entry.message.map(EngineMessage.init), isUnsupported(message) else { return nil }
        return message
    }

    public static func hasUnsupportedAttachment(_ message: EngineMessage) -> Bool {
        !message.text.isEmpty && message._asMessage().anyMedia is TelegramMediaUnsupported
    }

    /// Static so a subclass can answer it before `super.init` — the layout overrides it drives are
    /// consulted from inside `ChatRowItem.init`, long before `self.message` exists.
    public static func hasPrivateNamespace(_ id: EngineMessage.Id) -> Bool {
        Namespaces.Message.allEphemeral.contains(id.namespace) || Namespaces.Message.allWelcomeMessages.contains(id.namespace)
    }

    public static func allowsPrivateReply(_ source: EngineMessage, accountPeerId: EnginePeer.Id) -> Bool {
        let message = source._asMessage()
        guard message.activeEphemeralReplacementMessage == nil else { return false }
        if Namespaces.Message.allEphemeral.contains(message.id.namespace) {
            return message.flags.contains(.Incoming) && ephemeralReplyBotPeerId(message, accountPeerId: accountPeerId) != nil
        }
        return true
    }

    public static func isUnsupported(_ source: EngineMessage?) -> Bool {
        guard let message = source?._asMessage(), message.text.isEmpty,
              !message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return false }
        return message.anyMedia is TelegramMediaUnsupported || (message.media.isEmpty && message.inlinePeer == nil)
    }
}
