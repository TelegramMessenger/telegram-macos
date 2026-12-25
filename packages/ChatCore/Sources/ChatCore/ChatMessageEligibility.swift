import TelegramCore
import Postbox
import ChatHistoryModel
import TelegramUtils

public enum ChatMessageEligibility {
    public static func hidesReply(to attribute: ReplyMessageAttribute, in message: Message, threadId: Int64?) -> Bool {
        if threadId == message.threadId && Int64(attribute.messageId.id) == threadId {
            return true
        }
        if !attribute.isQuote, attribute.messageId.peerId == message.id.peerId, Int64(attribute.messageId.id) == message.threadId,
           let action = message.associatedMessages[attribute.messageId]?.media.first as? TelegramMediaAction, case .topicCreated = action.action {
            return true
        }
        return message.media.first is TelegramMediaGiveawayResults
    }

    static func effectiveCommentMessage(_ entry: ChatHistoryEntry) -> Message? {
        switch entry {
        case let .MessageEntry(message, _, _, _, _, _, _):
            return message
        case let .groupedPhotos(entries, groupInfo: _):
            return entries.first?.message
        default:
            return nil
        }
    }

    public static func hasChannelCommentButton(for message: Message?, discussionGroupId: CachedChannelData.LinkedDiscussionPeerId) -> Bool {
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

    public static func unsupportedMessage(in entry: ChatHistoryEntry) -> Message? {
        guard let message = entry.message, isUnsupported(message) else { return nil }
        return message
    }

    public static func hasUnsupportedAttachment(_ message: Message) -> Bool {
        !message.text.isEmpty && message.anyMedia is TelegramMediaUnsupported
    }

    /// Static so a subclass can answer it before `super.init` — the layout overrides it drives are
    /// consulted from inside `ChatRowItem.init`, long before `self.message` exists.
    public static func hasPrivateNamespace(_ message: Message) -> Bool {
        Namespaces.Message.allEphemeral.contains(message.id.namespace) || Namespaces.Message.allWelcomeMessages.contains(message.id.namespace)
    }

    public static func allowsPrivateReply(_ message: Message, accountPeerId: PeerId) -> Bool {
        guard message.activeEphemeralReplacementMessage == nil else { return false }
        if Namespaces.Message.allEphemeral.contains(message.id.namespace) {
            return message.flags.contains(.Incoming) && ephemeralReplyBotPeerId(message, accountPeerId: accountPeerId) != nil
        }
        return true
    }

    public static func isUnsupported(_ message: Message?) -> Bool {
        guard let message = message else {
            return false
        }
        // A rich message (RichTextMessageAttribute) carries its content in the attribute and is sent with
        // empty text + no `message.media`; it is rendered by ChatRichTextRowItem (InstantPage V2), so it is
        // NOT an unsupported/empty message and must not show the "please update" placeholder + button.
        if message.attributes.contains(where: { $0 is RichTextMessageAttribute }) {
            return false
        }
        guard message.text.isEmpty else {
            return false
        }
        // Media this build cannot parse is unsupported whoever sent it. `inlinePeer` is non-nil for every
        // message in a bot chat, so it may only gate the weaker case below — a message that is merely
        // empty, which upstream leaves blank there.
        if message.anyMedia is TelegramMediaUnsupported {
            return true
        }
        return message.media.isEmpty && message.inlinePeer == nil
    }
}
