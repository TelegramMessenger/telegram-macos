import Foundation
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import HostedRows
import LoomCore; import LoomUI; import PlatformServices
import ChatModeTypes

extension ChatLoomDrawnCard {
    mutating func tapRegion(_ name: String, frame: CGRect) {
        add(.tap(frame, name))
        region(name, frame)
    }

    static func centeredTextFrame(_ text: ChatDrawnSelectableText, width: CGFloat, top: CGFloat) -> CGRect? {
        ChatLoomDrawnRecord.measured(text).flatMap { centeredFrame($0, width: width, top: top) }
    }

    static func centeredFrame(_ size: CGSize, width: CGFloat, top: CGFloat) -> CGRect? {
        let frame = CGRect(origin: CGPoint(x: floor((width - size.width) / 2), y: top), size: size)
        return ChatLoomDrawnRecord.validRect(frame) ? frame : nil
    }

    mutating func addTextBlock(_ block: ChatServicePayloads.TextBlock, at origin: CGPoint) {
        if let image = block.image?.cgImage {
            add(.picture(image, CGRect(origin: origin, size: image.backingSize), flipped: true))
        }
        addText(block.label, at: CGPoint(x: origin.x + block.textOrigin.x, y: origin.y + block.textOrigin.y),
                hitFrame: CGRect(origin: origin, size: block.size))
    }

    mutating func addPillButton(_ text: ChatDrawnSelectableText, in cardSize: CGSize, height: CGFloat, padding: CGFloat,
                                top: CGFloat, color: PlatformColor) -> Bool {
        guard let label = ChatLoomDrawnRecord.measured(text) else { return false }
        let width = ceil(label.width) + padding
        let frame = CGRect(x: floor((cardSize.width - width) / 2), y: top, width: width, height: height)
        guard ChatLoomDrawnRecord.validRect(frame) else { return false }
        add(.fill(frame, color, radius: height / 2))
        add(.text(text, CGPoint(x: frame.minX + floor((width - label.width) / 2), y: frame.minY + floor((height - label.height) / 2))))
        return true
    }

    public static func cardBackground(blur: Bool, presentation: TelegramPresentationTheme, size: CGSize, radius: CGFloat = 20, into card: inout Self) {
        let bounds = CGRect(origin: .zero, size: size)
        if blur {
            card.add(.blur(bounds, tint: presentation.blurServiceColor, radius: 0, opacity: presentation.colors.isDark ? 0.6 : 1, mask: nil))
        } else {
            card.add(.fill(bounds, presentation.chatServiceItemColor, radius: radius))
        }
    }
}

public class ChatCompactServiceCardItem: HostedRowItem, ChatHistoryMessageRow {
    public let entry: ChatHistoryEntry
    public let chatInteraction: ChatInteraction
    public let presentation: TelegramPresentationTheme
    public let firstMessage: Message?
    public let historyChannelCommentButton: Bool?
    public let header: ChatServicePayloads.SuggestpostHeader?
    public let isIncoming = false
    public let hasBubble = false
    public let isSharable = false
    public let canHasFloatingPhoto = false
    public let itemType: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)

    public static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool? = nil) -> ChatCompactServiceCardItem? {
        guard let media = ChatCompactRowsHooks.shared.serviceAction(entry), case .customText = media.action,
              case let .MessageEntry(message, _, _, _, _, _, _) = entry,
              ChatCompactRowHelpers.admitsServiceCard(message),
              !message.attributes.contains(where: {
                  $0 is RichTextMessageAttribute || $0 is ReactionsMessageAttribute || $0 is SourceReferenceMessageAttribute
                      || $0 is InlineBotMessageAttribute || $0 is EphemeralOutgoingMessageAttribute || $0 is ReplyMarkupMessageAttribute
              }), !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = ChatTextComposer()
        guard let content = ChatCompactRowsHooks.shared.makeServiceContent(message, media, interaction, interaction.interactionContext,
                                                    entry, presentation, text),
              let header = content.suggestPostHeader, text.length == 0, content.imageArguments == nil else { return nil }
        return ChatCompactServiceCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message,
                                          header: header, channelCommentButton: channelCommentButton)
    }

    public init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
         header: ChatServicePayloads.SuggestpostHeader?, channelCommentButton: Bool?) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.header = header
        self.historyChannelCommentButton = channelCommentButton
        super.init(size, stableId: entry.stableId)
    }

    public var message: Message? { firstMessage }
    public var lastMessage: Message? { firstMessage }
    public var messages: [Message] { firstMessage.map { [$0] } ?? [] }
    public var context: any AccountContextProtocol { chatInteraction.interactionContext }
    public var renderType: ChatItemRenderType { entry.renderType }
    public var isBubbled: Bool { renderType == .bubble && presentation.wallpaper.wallpaper != .none }
    public var isSelectedMessage: Bool { firstMessage.map { chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false }
    public var shouldBlurService: Bool { !context.isLite(.blur) && presentation.shouldBlurService }
    public var verticalOffset: CGFloat { entry.additionalData.monoforumState == .vertical ? 40 : 0 }
    public var cardTop: CGFloat { 6 + (isBubbled ? 0 : 6) }
    public static let cardWidth: CGFloat = 160
    public var cardWidth: CGFloat { Self.cardWidth }

    public var cardHeight: CGFloat { header?.height ?? 0 }
    public override var height: CGFloat { (isBubbled ? 0 : 12) + cardHeight + (isBubbled ? 9 : 6) }
    public override var backdorColor: PlatformColor { .clear }
    public override var canBeAnchor: Bool { !entry.isFakeMessage }
    public override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != firstMessage?.id }
    public override var accessibilityIsSelected: Bool { isSelectedMessage }
    public override var accessibilityRole: PlatformAccessibilityRole? { .staticText }
    public override var accessibilityLabel: String? {
        guard let header else { return nil }
        return ([header.attributes.header.value.string] + header.attributes.attributes.map {
            $0.name.value.string + " " + $0.value.value.string
        }).joined(separator: ", ")
    }

    public override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    public func cardFrame(rowWidth: CGFloat) -> CGRect {
        CGRect(x: ChatLoomDrawnCard.centeredX(cardWidth, in: rowWidth) + verticalOffset,
               y: cardTop, width: cardWidth, height: cardHeight)
    }

    public func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { cardFrame(rowWidth: rowWidth) }

    public func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0, let header else { return nil }
        var card = ChatLoomDrawnCard(kind: .suggestPostHeader, families: .serviceCards)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let frame = cardFrame(rowWidth: width)
        guard ChatLoomDrawnRecord.validRect(frame) else { return nil }
        card.open(ChatLoomDrawnCard.Kind.suggestPostHeader.rawValue, frame: frame, radius: 20, clips: true)
        ChatLoomDrawnCard.cardBackground(blur: shouldBlurService, presentation: presentation, size: frame.size, into: &card)
        guard ChatLoomDrawnCard.suggestPostHeader(header, size: frame.size, into: &card) else { return nil }
        return card
    }

    public func toggleSelect() {
        guard let message, isSelectable else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }

    public override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let message, !context.isFrozen else { return .single([]) }
        return ChatCompactRowsHooks.shared.chatMenuItems(message, entry, nil, chatInteraction)
    }

    public override var menuSideView: Signal<PlatformWindow?, NoError> {
        guard let message else { return .single(nil) }
        return ChatHistoryRowActions.shortcutsMenu(for: message, interaction: chatInteraction)
    }

    public var historyRowActions: ChatHistoryRowActions {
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

    public var supportsLoomFallback: Bool {
        guard let message, !message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return false }
        return !message.media.contains { media in
            guard let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content else { return false }
            return content.instantPage != nil
        }
    }
}
