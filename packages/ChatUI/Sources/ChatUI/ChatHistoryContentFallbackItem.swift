import Foundation
import ChatCore
import LoomAppKit
import ChatHistoryModel
import HostedRows
import InputTextView
import LoomCore
import LoomUI
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices

final class ChatHistoryContentFallbackItem: HostedRowItem, ChatHistoryMessageRow {
    private static let presentationDocument = ChatPresentationDocument("chat.history.content-fallback", bundle: .module)
    private static let summarySources = presentationDocument.initial("summarySources")?.asList?.compactMap(\.asString) ?? []
    private static let bubbleRadius = CGFloat(presentationDocument.initial("bubbleRadius")?.asDouble ?? 12)

    private static func localized(_ source: String) -> String {
        presentationDocument.format(.string(source))?.asString ?? L.voiceOver.chatMessage
    }

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let renderedMessage: Message
    let isBubbled: Bool
    let isIncoming: Bool
    let historyChannelCommentButton: Bool?
    let textLayout: ChatResizableLabel
    let updateLayout: ChatResizableLabel?
    let bubbleColor: PlatformColor
    var refusedItem: HostedRowItem?
    private(set) var contentFrame = CGRect.zero
    private(set) var bodyFrame = CGRect.zero
    private(set) var updateFrame = CGRect.zero
    private var rowHeight: CGFloat = 4
    private var measuredAt: (width: CGFloat, left: CGFloat)?

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool?, lastResort: Bool = false) -> ChatHistoryContentFallbackItem? {
        let context = interaction.interactionContext
        let messages = entry.messages
        for message in messages where !ChatMessageEligibility.isUnsupported(message) {
            let restricted = message.restrictedText(context.contentSettings)
            let loadingStory = (message.media.first as? TelegramMediaStory).map { story in
                !story.isMention && message.associatedStories[story.storyId] == nil
                    && context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
            } ?? false
            var text = summary(for: message, restrictedText: restricted, messagesCount: messages.count, loadingStory: loadingStory)
            let hasMessageText = restricted == nil && !loadingStory && !message.containsSecretMedia && !message.text.isEmpty && !text.isEmpty
            if restricted == nil, text.isEmpty, message.media.first is TelegramMediaAction || message.media.first is TelegramMediaExpiredContent {
                text = serviceMessageText(message, account: context.account).0
            }
            if !text.isEmpty {
                return ChatHistoryContentFallbackItem(size, entry: entry, message: message, text: text, restricted: restricted != nil,
                                                      hasMessageText: hasMessageText, interaction: interaction, presentation: presentation,
                                                      channelCommentButton: channelCommentButton)
            }
        }
        guard lastResort, let message = messages.first else { return nil }
        return ChatHistoryContentFallbackItem(size, entry: entry, message: message, text: localized("generic"), restricted: false, hasMessageText: false,
                                              interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
    }

    static func summary(for message: Message, restrictedText: String?, messagesCount: Int = 1, loadingStory: Bool = false) -> String {
        let richText = message.attributes.lazy.compactMap { $0 as? RichTextMessageAttribute }.first
        let secret = message.containsSecretMedia
        let facts = (restrictedText != nil ? 1 : 0) | (loadingStory ? 2 : 0) | (secret ? 4 : 0) | (!message.text.isEmpty ? 8 : 0)
            | (richText != nil ? 16 : 0) | (message.media.contains { $0 is TelegramMediaPoll } ? 32 : 0)
            | (message.media.contains { $0 is TelegramMediaTodo } ? 64 : 0)
        guard summarySources.count == 128 else { return restrictedText ?? localized("generic") }
        let source = Self.summarySources[facts]
        switch source {
        case "restriction":
            return restrictedText ?? localized("generic")
        case "richText":
            guard restrictedText == nil, !secret, let richText else { return restrictedText ?? localized("generic") }
            let text = instantPagePreview(richText.instantPage, concealSpoilers: true).text
            return text.isEmpty ? localized("generic") : text
        case "caption", "media":
            guard restrictedText == nil, !secret else { return restrictedText ?? localized("generic") }
            let preview = pullText(from: message, mediaViewType: .text, messagesCount: messagesCount)
            return source == "media" && message.text.isEmpty ? preview.string as String : preview.justSpoiled
        default:
            return localized(source)
        }
    }

    private init(_ size: CGSize, entry: ChatHistoryEntry, message: Message, text: String, restricted: Bool, hasMessageText: Bool, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, channelCommentButton: Bool?) {
        self.entry = entry
        self.renderedMessage = message
        self.chatInteraction = interaction
        self.presentation = presentation
        self.historyChannelCommentButton = channelCommentButton
        let bubbled = entry.renderType == .bubble
        let incoming = message.isIncoming(interaction.interactionContext.account, bubbled)
        self.isBubbled = bubbled
        self.isIncoming = incoming
        self.bubbleColor = bubbled ? presentation.chat.bubble(incoming, true).bubbleBackground : .clear
        let font = restricted ? LoomFont.italic(presentation.fontSize) : .normal(presentation.fontSize)
        let color = restricted ? presentation.colors.grayText : presentation.chat.bubble(incoming, bubbled).text
        let links = hasMessageText && (entry.additionalData.canHighlightLinks || !incoming) ? Self.visibleLinks(in: text, message: message) : []
        let link = presentation.chat.bubble(incoming, bubbled).link
        let context = interaction.interactionContext
        let resolve: (MessageTextEntityType, String) -> Any? = { type, text in
            ChatMessageEntities.linkValue(type, text: text, message: message, context: context, openInfo: interaction.openInfo, botCommand: interaction.sendPlainText,
                                          hashtag: interaction.hashtag, applyProxy: interaction.applyProxy, openBank: interaction.openBank,
                                          openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu, confirm: true)
        }
        let isMonoforum = message.peers[message.id.peerId]?.isMonoForum == true
        let shown = ChatMessageEntities.linkedEntities(links.filter { !(isMonoforum && $0.type == .BotCommand) }, in: text, link: resolve)
        let body = shown.isEmpty ? nil : ChatTextSpans(message: text, entities: shown, fontSize: presentation.fontSize, color: color, linkColor: link, codeColor: color,
                                                       link: resolve)
        if !restricted && ChatMessageEligibility.hasUnsupportedAttachment(message) {
            let action = ChatCompactUnsupportedItem.updateLink(color: presentation.chat.bubble(incoming, bubbled).link, font: .medium(presentation.fontSize))
            let paragraph = action.paragraph
            self.updateLayout = ChatResizableLabel(paragraph.spans, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false, alwaysStaticItems: true) {
                paragraph.layout(width: $0, lineLimit: 1)
            }
        } else {
            self.updateLayout = nil
        }
        let paragraph = (body ?? ChatTextSpans(text, color: color, font: links.isEmpty ? font : .normal(presentation.fontSize))).paragraph
        self.textLayout = ChatResizableLabel(paragraph.spans, interactions: LinkHooks.shared.globalLinkExecutor(),
                                             mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData), alwaysStaticItems: true) {
            paragraph.layout(width: $0)
        }
        super.init(size, stableId: entry.stableId)
        if size.width > 0 { _ = makeSize(size.width, oldWidth: 0) }
    }

    private static func visibleLinks(in text: String, message: Message) -> [MessageTextEntity] {
        guard let entities = message.textEntitiesAttribute?.entities, !entities.isEmpty else { return [] }
        let original = message.text as NSString
        let visible = text as NSString
        guard original.length == visible.length else { return [] }
        let spoilerRanges = entities.filter { $0.type == .Spoiler }.map(\.range)
        return entities.filter { entity in
            switch entity.type {
            case .Url, .TextUrl, .Email, .Mention, .TextMention, .Hashtag, .BotCommand, .BankCard, .PhoneNumber, .TonAddress:
                guard entity.range.lowerBound >= 0, entity.range.upperBound <= visible.length, !entity.range.isEmpty,
                      !spoilerRanges.contains(where: { $0.overlaps(entity.range) }) else { return false }
                let range = NSRange(location: entity.range.lowerBound, length: entity.range.count)
                return original.substring(with: range).utf16.elementsEqual(visible.substring(with: range).utf16)
            default:
                return false
            }
        }
    }

    override var backdorColor: PlatformColor { .clear }
    override var height: CGFloat { rowHeight }
    override var accessibilityLabel: String? { textLayout.value.spoken }
    override var accessibilityCustomActions: [PlatformAccessibilityAction]? {
        guard let updateLayout else { return nil }
        return [PlatformAccessibilityAction(updateLayout.value.string, perform: {
            ChatCompactUnsupportedItem.openAppUpdate()
            return true
        })]
    }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != renderedMessage.id }
    override var accessibilityIsSelected: Bool { isSelectedMessage }

    override func accessibilityPerformPress() -> Bool {
        guard isSelectable, chatInteraction.presentation.selectionState != nil else { return false }
        toggleSelect()
        return true
    }

    var message: Message? { renderedMessage }
    var messages: [Message] { entry.messages }
    var firstMessage: Message? { entry.firstMessage }
    var lastMessage: Message? { messages.last }
    var itemType: ChatItemType {
        if case let .groupedPhotos(entries, _) = entry, let type = entries.first?.itemType { return type }
        return entry.itemType ?? .Full(rank: nil, rankType: .none, header: .normal)
    }
    var hasBubble: Bool { isBubbled }
    var isSharable: Bool { false }
    var canHasFloatingPhoto: Bool { false }
    var isSelectedMessage: Bool { messages.allSatisfy { chatInteraction.presentation.isSelectedMessageId($0.id) } }
    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions.compactMessage(self, message: renderedMessage, sending: renderedMessage.flags.contains(.Unsent),
                                             isFailed: renderedMessage.flags.contains(.Failed))
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { contentFrame }
    func toggleSelect() { select() }

    func select(selected: Bool? = nil) {
        guard isSelectable else { return }
        chatInteraction.toggleSelection(of: messages, selected: selected)
    }

    func drawn() -> ChatLoomDrawnService {
        var result = ChatLoomDrawnService(kind: .service)
        if isBubbled { result.layers.append(.fill(contentFrame, bubbleColor, radius: Self.bubbleRadius)) }
        result.layers.append(.text("body", textLayout.label, bodyFrame.origin))
        if let updateLayout {
            result.layers.append(.text("update", updateLayout.label, updateFrame.origin))
        }
        return result
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let left = ChatCompactRowGeometry.listLeftInset(avatarColumn: !isBubbled && ChatCompactChrome.listAvatarColumn(chatInteraction))
        if measuredAt?.width != width || measuredAt?.left != left { measure(width: width, left: left) }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    private func measure(width: CGFloat, left: CGFloat) {
        let row: Value = .record([
            "width": .double(Double(width)), "left": .double(Double(left)), "right": .double(Double(ChatCompactRowGeometry.rightInset)),
            "bubble": .bool(isBubbled), "incoming": .bool(isIncoming),
        ])
        guard let available = Self.presentationDocument.value("measure", [row], slot: "availableWidth")?.asFiniteDouble else { return }
        textLayout.measure(width: CGFloat(available))
        updateLayout?.measure(width: CGFloat(available))
        let updateSize = updateLayout.map { Self.sizeValue($0.size) } ?? .null
        guard case let .record(frames)? = Self.presentationDocument.value("place", [row, Self.sizeValue(textLayout.size), updateSize], slot: "frames"),
              let content = ChatScreenLoomLayout.rect(frames["content"]), let update = ChatScreenLoomLayout.rect(frames["update"]),
              let body = ChatScreenLoomLayout.rect(frames["body"]),
              let height = frames["height"]?.asFiniteDouble else { return }
        contentFrame = content
        bodyFrame = body
        updateFrame = update
        rowHeight = CGFloat(height)
        measuredAt = (width, left)
    }

    private static func sizeValue(_ size: CGSize) -> Value {
        .list([.double(Double(size.width)), .double(Double(size.height))])
    }

    override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        guard !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: renderedMessage, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    override func viewClass() -> AnyClass { LoomView.self }
}
