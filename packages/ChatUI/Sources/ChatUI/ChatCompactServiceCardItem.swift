import Cocoa
import ChatHistoryModel
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import HostedRows
import TGUIKit

extension ChatLoomDrawnCard {
    static func cardBackground(blur: Bool, presentation: TelegramPresentationTheme, size: CGSize, radius: CGFloat = 20, into card: inout Self) {
        let bounds = CGRect(origin: .zero, size: size)
        if blur {
            card.add(.blur(bounds, tint: presentation.blurServiceColor, radius: 0, opacity: presentation.colors.isDark ? 0.6 : 1, mask: nil))
        } else {
            card.add(.fill(bounds, presentation.chatServiceItemColor, radius: radius))
        }
    }
}

class ChatCompactServiceCardItem: HostedRowItem, ChatHistoryMessageRow {
    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let firstMessage: Message?
    let historyChannelCommentButton: Bool?
    let header: ChatServicePayloads.SuggestpostHeader?
    let isIncoming = false
    let hasBubble = false
    let isSharable = false
    let canHasFloatingPhoto = false
    let itemType: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)
    var draftLiftAnchor: HostedRowResizeAnchor?

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool? = nil) -> ChatCompactServiceCardItem? {
        guard let media = ChatLoomHistoryServiceItem.action(in: entry), case .customText = media.action,
              case let .MessageEntry(message, _, _, renderType, _, _, _) = entry,
              renderType == .bubble || renderType == .list,
              message.forwardInfo == nil, message.adAttribute == nil, message.htmlBubbleState == nil,
              !message.flags.contains(.Unsent), !message.flags.contains(.Failed),
              message.activeEphemeralReplacementMessage == nil, message.scheduleRepeatPeriod == nil,
              !message.attributes.contains(where: {
                  $0 is RichTextMessageAttribute || $0 is ReactionsMessageAttribute || $0 is SourceReferenceMessageAttribute
                      || $0 is InlineBotMessageAttribute || $0 is EphemeralOutgoingMessageAttribute || $0 is ReplyMarkupMessageAttribute
              }), !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = NSMutableAttributedString()
        guard let content = ChatServiceContent.make(message: message, media: media, interaction: interaction, context: interaction.interactionContext,
                                                    entry: entry, theme: presentation, text: text),
              let header = content.suggestPostHeader, text.length == 0, content.imageArguments == nil else { return nil }
        return ChatCompactServiceCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message,
                                          header: header, channelCommentButton: channelCommentButton)
    }

    init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
         header: ChatServicePayloads.SuggestpostHeader?, channelCommentButton: Bool?) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.header = header
        self.historyChannelCommentButton = channelCommentButton
        super.init(size, stableId: entry.stableId)
    }

    var message: Message? { firstMessage }
    var lastMessage: Message? { firstMessage }
    var messages: [Message] { firstMessage.map { [$0] } ?? [] }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble && presentation.wallpaper.wallpaper != .none }
    var isSelectedMessage: Bool { firstMessage.map { chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false }
    var shouldBlurService: Bool { !context.isLite(.blur) && presentation.shouldBlurService }
    var verticalOffset: CGFloat { entry.additionalData.monoforumState == .vertical ? 40 : 0 }
    var cardTop: CGFloat { 6 + (isBubbled ? 0 : 6) }
    static let cardWidth: CGFloat = 160
    var cardWidth: CGFloat { Self.cardWidth }

    var cardHeight: CGFloat { header?.height ?? 0 }
    override var height: CGFloat { (isBubbled ? 0 : 12) + cardHeight + (isBubbled ? 9 : 6) }
    override var backdorColor: NSColor { .clear }
    override var canBeAnchor: Bool { !entry.isFakeMessage }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != firstMessage?.id }
    override var accessibilityIsSelected: Bool { isSelectedMessage }
    override var accessibilityRole: NSAccessibility.Role? { .staticText }
    override var accessibilityLabel: String? {
        guard let header else { return nil }
        return ([header.attributes.header.attributedString.string] + header.attributes.attributes.map {
            $0.name.attributedString.string + " " + $0.value.attributedString.string
        }).joined(separator: ", ")
    }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    var isIncomingBubble: Bool { false }

    func cardFrame(rowWidth: CGFloat) -> CGRect {
        CGRect(x: ChatLoomDrawnCard.centeredX(cardWidth, in: ChatLoomDrawnService.centeringWidth(rowWidth: rowWidth, list: renderType == .list)) + verticalOffset, y: cardTop, width: cardWidth, height: cardHeight)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { cardFrame(rowWidth: rowWidth) }

    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0, let header else { return nil }
        var card = ChatLoomDrawnCard(kind: .suggestPostHeader, families: .serviceCards)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let frame = cardFrame(rowWidth: width)
        guard ChatLoomDrawnCard.valid(frame) else { return nil }
        card.open(ChatLoomDrawnCard.Kind.suggestPostHeader.rawValue, frame: frame, radius: 20, clips: true,
                  appears: ChatLoomDrawnCard.animatedKinds.contains(.suggestPostHeader))
        ChatLoomDrawnCard.cardBackground(blur: shouldBlurService, presentation: presentation, size: frame.size, into: &card)
        guard ChatLoomDrawnCard.suggestPostHeader(header, size: frame.size, into: &card) else { return nil }
        return card
    }

    func toggleSelect() {
        guard let message, isSelectable else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let message, !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    override var menuSideView: Signal<Window?, NoError> {
        guard let message else { return .single(nil) }
        return ChatHistoryRowActions.shortcutsMenu(for: message, interaction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions(stableId: stableId, timeDifference: context.timeDifference, isSelectable: isSelectable, sending: false, isFailed: false,
                              resendFailed: { _ in },
                              reply: { [weak self] in self?.reply() ?? false },
                              edit: { false },
                              forward: { false },
                              react: { false },
                              menuItems: { [weak self] _, point in self?.menuItems(in: point) ?? .single([]) },
                              menuAdditionView: { .single(nil) },
                              menuSideView: { [weak self] in self?.menuSideView ?? .single(nil) },
                              menuPresentation: menuPresentation)
    }

    private func reply() -> Bool {
        guard let message, isSelectable, chatInteraction.presentation.canReplyInRestrictedMode else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    override func viewClass() -> AnyClass { ChatCompactServiceCardView.self }
}

final class ChatCompactServiceCardView: HostedRowView {
    override var backdorColor: NSColor { .clear }
}
