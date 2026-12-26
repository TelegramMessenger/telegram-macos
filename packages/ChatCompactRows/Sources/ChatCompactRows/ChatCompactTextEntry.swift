import Foundation
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils

public enum ChatCompactTextEntry {
    public static func blocks(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                              incoming: Bool, bubbled: Bool, syntax: Bool) -> ChatTextSpans.Blocks {
        let chat = presentation.chat
        let context = interaction.interactionContext
        let messageIncoming = message.isIncoming(context.account, bubbled)
        let textColor = chat.bubble(incoming, bubbled).text
        let fontSize = presentation.fontSize
        let isDark = presentation.colors.isDark
        let syntaxData = entry.additionalData.codeSyntaxData
        let load = interaction.interactionEnqueueCodeSyntax
        return ChatTextSpans.Blocks(quote: chat.blockColor(context.peerNameColors, message: message, isIncoming: incoming, bubbled: bubbled),
                                    code: theme.chat.bubble(messageIncoming, bubbled).activity, pre: chat.bubble(incoming, bubbled).monospacedPre,
                                    isDark: theme.colors.isDark, syntax: !syntax ? nil : { text, range, language in
            codeSyntaxColors(text, range, language, message: message, isIncoming: messageIncoming, bubbled: bubbled, isDark: isDark, textColor: textColor, fontSize: fontSize, cached: syntaxData, load: load)
        })
    }

    public static func eligible(_ entry: ChatHistoryEntry, interaction: ChatInteraction, context: any AccountContextProtocol) -> Bool {
        guard case let .MessageEntry(message, _, _, renderType, itemType, _, data) = entry else { return false }
        let scheduled = interaction.mode == .scheduled
        let business = businessInput(interaction.mode)
        guard scheduled || business ? interaction.chatLocation.threadMsgId == nil : ChatCompactChrome.supportsHistory(message, interaction: interaction, threadRoot: true),
              business || interaction.mode.customChatContents == nil || ChatCompactChrome.localConversation(interaction.mode),
              !interaction.isGlobalSearchMessage, !interaction.isMemberTagPreview,
              admitsMessageId(message, mode: interaction.mode), message.adAttribute == nil,
              ChatCompactChrome.chat(message, interaction: interaction, text: true) != nil,
              !ChatCompactChrome.hasTopicLink(message, renderType: renderType, itemType: itemType, interaction: interaction) else { return false }
        let restricted = message.restrictedText(context.contentSettings) != nil
        let richDocument = self.richDocument(message, entry: entry) != nil
        guard message.media.isEmpty || editedOriginal(message, entry: entry, interaction: interaction) != nil || webpage(message, entry: entry, interaction: interaction) != nil || ChatHistoryReply.isExpiredStoryMessage(message) || isLoadingStory(message, context: context),
              ChatCompactForward.supports(message, psa: true),
              !message.text.isEmpty || restricted || richDocument || hasNoBody(message, loading: isLoadingStory(message, context: context)),
              !richDocument || !restricted,
              message.timestamp != scheduleWhenOnlineTimestamp,
              !message.flags.contains(.Sending) || message.flags.contains(.Unsent) || ChatCompactVisibilityBadge.hasPrivateNamespace(message) else { return false }
        return (data.additionData.eventLog == nil || interaction.isLogInteraction) && !data.isFakeMessage
    }

    public static func admitsMessageId(_ message: Message, mode: ChatMode) -> Bool {
        let scheduled = mode == .scheduled
        let business = businessInput(mode)
        if scheduled { return message.id.namespace == Namespaces.Message.ScheduledCloud }
        if business { return message.id.namespace == Namespaces.Message.QuickReplyCloud }
        return message.id.namespace == Namespaces.Message.Cloud || ChatCompactVisibilityBadge.hasPrivateNamespace(message) || secret(message) || ChatCompactChrome.localMessage(message, mode: mode)
            || (message.id.namespace == Namespaces.Message.Local && (!message.flags.isDisjoint(with: [.Unsent, .Failed]) || typingDraft(message)))
            || AppUpdateMessage.text(of: message) != nil
    }

    public static func typingDraft(_ message: Message) -> Bool {
        message.attributes.contains(where: { $0 is TypingDraftMessageAttribute })
    }

    public static func editedOriginal(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction) -> TelegramMediaWebpageLoadedContent? {
        guard interaction.isLogInteraction, message.media.count == 1, let webpage = message.media.first as? TelegramMediaWebpage,
              case let .Loaded(content) = webpage.content, content.type == "edited", content.image == nil, content.file == nil,
              content.story == nil, content.instantPage == nil, content.title == nil, content.author == nil,
              entry.additionalData.canHighlightLinks || !message.isIncoming(interaction.interactionContext.account, entry.renderType == .bubble) else { return nil }
        return content
    }

    public struct RichDocument {
        public let page: InstantPage
        public let showsMore: Bool
        public var streaming = false
        public var draftGroups: [TypingDraftBlockGroup] = []
    }

    private static let expandedMessages = Atomic<Set<MessageId>>(value: [])

    public static func setExpanded(_ messageId: MessageId, _ value: Bool) {
        _ = expandedMessages.modify { value ? $0.union([messageId]) : $0.subtracting([messageId]) }
    }

    public static func richDocument(_ message: Message, entry: ChatHistoryEntry) -> RichDocument? {
        guard let attribute = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first else { return nil }
        let draft = message.attributes.first(where: { $0 is TypingDraftMessageAttribute }) as? TypingDraftMessageAttribute
        let expanded = expandedMessages.with({ $0.contains(message.id) }) ? attribute.fullInstantPage : nil
        if case let .complete(language)? = entry.additionalData.translate {
            if let translated = message.translationAttribute(toLang: language)?.instantPage {
                return .init(page: translated, showsMore: false, streaming: draft != nil)
            }
            return .init(page: expanded ?? attribute.instantPage, showsMore: false, streaming: draft != nil)
        }
        if let expanded {
            return .init(page: expanded, showsMore: false, streaming: draft != nil, draftGroups: draft?.blockGroups ?? [])
        }
        let showsMore = draft == nil && message.id.namespace == Namespaces.Message.Cloud && !attribute.instantPage.isComplete
        return .init(page: attribute.instantPage, showsMore: showsMore, streaming: draft != nil, draftGroups: draft?.blockGroups ?? [])
    }

    public enum Webpage {
        case ignored
        case content(TelegramMediaWebpageLoadedContent)
    }

    public static func webpage(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction) -> Webpage? {
        let allowsPreview = entry.additionalData.canHighlightLinks || !message.isIncoming(interaction.interactionContext.account, entry.renderType == .bubble)
        return webpage(message, allowsPreview: allowsPreview && editedOriginal(message, entry: entry, interaction: interaction) == nil)
    }

    #if DEBUG
    public static var loadingStoryProbe: ((Message) -> Bool)?
    #endif

    public static func isLoadingStory(_ message: Message, context: any AccountContextProtocol) -> Bool {
        guard message.media.count == 1, let story = message.media.first as? TelegramMediaStory, !story.isMention else { return false }
        #if DEBUG
        if let loadingStoryProbe { return loadingStoryProbe(message) }
        #endif
        return ChatCompactStoryMentionItem.isLoading(message, story: story, context: context)
    }

    public static func hasNoBody(_ message: Message, loading: Bool) -> Bool {
        message.text.isEmpty && (game(message) != nil || ChatHistoryReply.isExpiredStoryMessage(message) || loading)
    }

    public static func game(_ message: Message) -> TelegramMediaGame? {
        message.media.count == 1 ? message.media.first as? TelegramMediaGame : nil
    }

    public static func gameContent(_ game: TelegramMediaGame) -> TelegramMediaWebpageLoadedContent {
        TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: "photo", websiteName: game.title, title: nil, text: game.description, embedUrl: nil,
                                          embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                                          image: game.image, file: game.file, story: nil, attributes: [], instantPage: nil)
    }

    public static func webpage(_ message: Message, allowsPreview: Bool) -> Webpage? {
        if let game = game(message), message.adAttribute == nil {
            return allowsPreview ? .content(gameContent(game)) : .ignored
        }
        guard message.media.count == 1, let webpage = message.media.first as? TelegramMediaWebpage, message.adAttribute == nil else { return nil }
        guard allowsPreview, case let .Loaded(content) = webpage.content else { return .ignored }
        return .content(content)
    }

    public static func businessInput(_ mode: ChatMode) -> Bool {
        switch mode.customChatContents?.kind {
        case .quickReplyMessageInput, .greetingMessageInput, .awayMessageInput:
            return true
        default:
            return false
        }
    }

    public static func secret(_ message: Message) -> Bool {
        message.id.peerId.namespace == Namespaces.Peer.SecretChat && (message.id.namespace == Namespaces.Message.Local || message.id.namespace == Namespaces.Message.SecretIncoming)
    }

    public static func replacementText(_ message: Message, entry: ChatHistoryEntry) -> (text: String, entities: [MessageTextEntity])? {
        if case let .complete(language)? = entry.additionalData.summarize,
           let summary = message.summarizeAttribute?.summaryForLang(language), !summary.text.isEmpty {
            return (summary.text, summary.entities)
        }
        if case let .complete(language)? = entry.additionalData.translate,
           let translation = message.translationAttribute(toLang: language), !translation.text.isEmpty {
            return (translation.text, translation.entities)
        }
        return nil
    }

    public static func hasBlocks(_ message: Message, replacement: (text: String, entities: [MessageTextEntity])?) -> Bool {
        replacement.map { $0.entities.contains(where: blockEntity) } ?? hasBlocks(message)
    }

    public static func showsShimmer(_ entry: ChatHistoryEntry) -> Bool {
        if case .loading? = entry.additionalData.translate { return true }
        if case .loading? = entry.additionalData.summarize { return true }
        return false
    }

    public static func previewEligible(_ entry: ChatHistoryEntry, message: Message, context: any AccountContextProtocol) -> Bool {
        guard entry.renderType == .bubble || entry.renderType == .list,
              !message.text.isEmpty, message.media.isEmpty, message.forwardInfo == nil, message.groupingKey == nil,
              message.adAttribute == nil, message.activeEphemeralReplacementMessage == nil,
              message.timestamp != scheduleWhenOnlineTimestamp,
              message.flags.isDisjoint(with: [.Failed, .Unsent, .Sending]), !message.tags.contains(.pinned),
              message.restrictedText(context.contentSettings) == nil,
              !(context.sharedContext.baseSettings.bigEmoji && message.isOnlyEmoji) else { return false }
        return message.attributes.allSatisfy { attribute in
            if let reply = attribute as? ReplyMessageAttribute {
                guard !reply.isQuote, let source = message.associatedMessages[reply.messageId] else { return false }
                return source.media.isEmpty && !source.text.isEmpty
            }
            if let entities = attribute as? TextEntitiesMessageAttribute {
                return entities.entities.allSatisfy { inline($0.type) }
            }
            return attribute is OutgoingMessageInfoAttribute || attribute is NotificationInfoMessageAttribute
                || attribute is ChannelMessageStateVersionAttribute || attribute is NonPremiumMessageAttribute
        }
    }

    public static func newsPreviewEligible(_ message: Message, contentSettings: ContentSettings?) -> Bool {
        guard !message.text.isEmpty, message.media.isEmpty,
              message.adAttribute == nil, message.activeEphemeralReplacementMessage == nil,
              message.timestamp != scheduleWhenOnlineTimestamp,
              message.flags.isDisjoint(with: [.Failed, .Unsent, .Sending]),
              message.restrictedText(contentSettings) == nil else { return false }
        return message.attributes.allSatisfy { attribute in
            if let entities = attribute as? TextEntitiesMessageAttribute {
                return entities.entities.allSatisfy {
                    switch $0.type {
                    case .Spoiler, .BankCard, .TonAddress, .FormattedDate:
                        return true
                    default:
                        return inline($0.type) || blockEntity($0)
                    }
                }
            }
            return ChatCompactChrome.isChannelMetadata(attribute) || ChatCompactChrome.isBookkeeping(attribute)
                || ChatCompactChrome.acceptsGroupHeader(attribute, chat: .group)
                || attribute is EditedMessageAttribute || attribute is SourceReferenceMessageAttribute
                || attribute is RestrictedContentMessageAttribute || attribute is ReplyMessageAttribute
                || attribute is ReactionsMessageAttribute || attribute is PendingReactionsMessageAttribute
                || attribute is PendingStarsReactionsMessageAttribute || attribute is WebpagePreviewMessageAttribute
        }
    }

    public static func inline(_ type: MessageTextEntityType) -> Bool {
        switch type {
        case .Bold, .Italic, .Underline, .Strikethrough, .Url, .TextUrl, .Mention, .TextMention, .Hashtag, .BotCommand, .Email, .PhoneNumber:
            return true
        default:
            return false
        }
    }

    public static func blockEntity(_ entity: MessageTextEntity) -> Bool {
        switch entity.type {
        case .BlockQuote, .Pre, .Code:
            return true
        default:
            return false
        }
    }

    public static func hasBlocks(_ message: Message) -> Bool {
        message.textEntitiesAttribute.map { $0.entities.contains(where: blockEntity) } ?? false
    }
}
