import Cocoa
import ChatHistoryModel
import HostedRows
import Localization
import MessageTextUtils
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import Quartz.ImageKit

final class ChatHistoryContentFallbackItem: HostedRowItem, ChatHistoryMessageRow {
    private static let padding: CGFloat = 8

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let renderedMessage: Message
    let isBubbled: Bool
    let isIncoming: Bool
    let historyChannelCommentButton: Bool?
    var draftLiftAnchor: HostedRowResizeAnchor?
    let textLayout: TextViewLayout
    let updateLayout: TextViewLayout?
    let bubbleColor: NSColor
    private(set) var contentFrame = CGRect.zero

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool?, lastResort: Bool = false) -> ChatHistoryContentFallbackItem? {
        let context = interaction.interactionContext
        let messages = entry.messages
        for message in messages where !ChatMessageEligibility.isUnsupported(message) {
            let restricted = message.restrictedText(context.contentSettings)
            let loadingStory = (message.media.first as? TelegramMediaStory).map { story in
                !story.isMention && message.associatedStories[story.storyId] == nil
                    && context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
            } ?? false
            var text = restricted == nil && loadingStory ? L.chat.inlineRequestLoading : summary(for: message, restrictedText: restricted, messagesCount: messages.count)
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
        return ChatHistoryContentFallbackItem(size, entry: entry, message: message, text: L.voiceOver.chatMessage, restricted: false, hasMessageText: false,
                                              interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
    }

    static func summary(for message: Message, restrictedText: String?, messagesCount: Int = 1) -> String {
        if let restrictedText { return restrictedText }
        if message.containsSecretMedia {
            return L.voiceOver.chatMessage
        }
        if message.text.isEmpty, let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first {
            let preview = instantPagePreview(rich.instantPage, concealSpoilers: true).text
            return preview.isEmpty ? L.voiceOver.chatMessage : preview
        }
        if message.text.isEmpty {
            if message.media.contains(where: { $0 is TelegramMediaPoll }) { return L.voiceOver.chatPoll }
            if message.media.contains(where: { $0 is TelegramMediaTodo }) { return L.chat.messageTodoTitleSingle }
        }
        let preview = pullText(from: message, mediaViewType: .text, messagesCount: messagesCount)
        return message.text.isEmpty ? preview.string as String : preview.justSpoiled
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, text: String, restricted: Bool, hasMessageText: Bool, interaction: ChatInteraction,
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
        self.bubbleColor = bubbled ? presentation.chat.bubbleBackgroundColor(incoming, true) : .clear
        let font = restricted ? NSFont.italic(presentation.fontSize) : .normal(presentation.fontSize)
        let color = restricted ? presentation.colors.grayText : presentation.chat.textColor(incoming, bubbled)
        let links = hasMessageText && (entry.additionalData.canHighlightLinks || !incoming) ? Self.visibleLinks(in: text, message: message) : []
        let body: NSAttributedString
        if links.isEmpty {
            body = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        } else {
            body = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: links)], for: text, message: message,
                                                            context: interaction.interactionContext, fontSize: presentation.fontSize, openInfo: interaction.openInfo,
                                                            botCommand: interaction.sendPlainText, hashtag: interaction.hashtag, applyProxy: interaction.applyProxy,
                                                            textColor: color, linkColor: presentation.chat.linkColor(incoming, bubbled), openBank: interaction.openBank,
                                                            isDark: presentation.colors.isDark, bubbled: bubbled,
                                                            openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu)
        }
        if !restricted && ChatMessageEligibility.hasUnsupportedAttachment(message) {
            let action = ChatCompactUnsupportedItem.updateLink(color: presentation.chat.linkColor(incoming, bubbled), font: .medium(presentation.fontSize))
            let layout = TextViewLayout(action, maximumNumberOfLines: 1, alwaysStaticItems: true, mayItems: false)
            layout.interactions = LinkHooks.shared.globalLinkExecutor()
            self.updateLayout = layout
        } else {
            self.updateLayout = nil
        }
        self.textLayout = TextViewLayout(body, alwaysStaticItems: true, mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData))
        self.textLayout.interactions = LinkHooks.shared.globalLinkExecutor()
        super.init(size, stableId: entry.stableId)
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

    override var backdorColor: NSColor { .clear }
    override var height: CGFloat { contentFrame.height + 4 }
    override var accessibilityLabel: String? { TGUIKitAccessibility.spokenText(textLayout.attributedString) }
    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard let updateLayout else { return nil }
        return [NSAccessibilityCustomAction(name: updateLayout.attributedString.string, handler: {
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
    var renderType: ChatItemRenderType { entry.renderType }
    var itemType: ChatItemType {
        if case let .groupedPhotos(entries, _) = entry, let type = entries.first?.itemType { return type }
        return entry.itemType ?? .Full(rank: nil, rankType: .none, header: .normal)
    }
    var hasBubble: Bool { isBubbled }
    var isSharable: Bool { false }
    var canHasFloatingPhoto: Bool { false }
    var isSelectedMessage: Bool { messages.allSatisfy { chatInteraction.presentation.isSelectedMessageId($0.id) } }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions.compactMessage(self, message: renderedMessage, sending: renderedMessage.flags.contains(.Unsent),
                                             isFailed: renderedMessage.flags.contains(.Failed))
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { contentFrame }
    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }
    func toggleSelect() { select() }

    func select(selected: Bool? = nil) {
        guard isSelectable else { return }
        let targets = messages
        chatInteraction.withToggledSelectedMessage { current in
            let selected = selected ?? !targets.allSatisfy { current.isSelectedMessageId($0.id) }
            return targets.reduce(current) { current, message in
                current.isSelectedMessageId(message.id) == selected ? current : current.withToggledSelectedMessage(message.id)
            }
        }
    }

    func drawn() -> ChatLoomDrawnService {
        let origin = CGPoint(x: contentFrame.minX + textOrigin.x, y: contentFrame.minY + textOrigin.y)
        var result = ChatLoomDrawnService(kind: .service)
        if isBubbled { result.layers.append(.fill(contentFrame, bubbleColor, radius: 12)) }
        result.layers.append(.text("body", textLayout, origin))
        if let updateLayout {
            let action = updateFrame.offsetBy(dx: contentFrame.minX, dy: contentFrame.minY)
            result.layers.append(.text("update", updateLayout, action.origin))
        }
        return result
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let base = isBubbled ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction))
        let sidebar = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: true, isList: !isBubbled)
        let left = base + sidebar
        let right = ChatCompactRowGeometry.rightInset
        let padding = isBubbled ? Self.padding : 0
        let available = max(1, min(420, width - left - right - 2 * padding))
        textLayout.measure(width: available)
        updateLayout?.measure(width: available)
        let textWidth = max(textLayout.layoutSize.width, updateLayout?.layoutSize.width ?? 0)
        let textHeight = updateLayout == nil ? textLayout.layoutSize.height : updateFrame.maxY - Self.padding
        let size = CGSize(width: ceil(textWidth) + 2 * padding, height: ceil(textHeight) + 2 * Self.padding)
        let x = isBubbled && !isIncoming ? max(left, width - right - size.width) : left
        contentFrame = CGRect(origin: CGPoint(x: x, y: 2), size: size)
        return super.makeSize(width, oldWidth: oldWidth)
    }

    var textOrigin: CGPoint { CGPoint(x: isBubbled ? Self.padding : 0, y: Self.padding) }
    var updateFrame: CGRect {
        CGRect(origin: CGPoint(x: textOrigin.x, y: textOrigin.y + ceil(textLayout.layoutSize.height) + 4), size: updateLayout?.layoutSize ?? .zero)
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: renderedMessage, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    override func viewClass() -> AnyClass { ChatHistoryContentFallbackView.self }
}

private final class ChatHistoryContentFallbackView: HostedRowView {
    private let bubble = View(frame: .zero)
    private let text = TextView()
    private let update = TextView()

    required init(frame: CGRect) {
        super.init(frame: frame)
        bubble.layer?.cornerRadius = 12
        addSubview(bubble)
        bubble.addSubview(text)
        bubble.addSubview(update)
    }

    override var backdorColor: NSColor { .clear }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? ChatHistoryContentFallbackItem else { return }
        bubble.backgroundColor = item.bubbleColor
        text.update(item.textLayout)
        update.update(item.updateLayout)
        update.isHidden = item.updateLayout == nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? ChatHistoryContentFallbackItem else { return }
        bubble.frame = item.contentFrame
        text.frame = CGRect(origin: item.textOrigin, size: item.textLayout.layoutSize)
        update.frame = item.updateFrame
    }
}
