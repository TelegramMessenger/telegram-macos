import ChatDrawnRows
import LoomCore
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import HostedRows
import PlatformServices
import Foundation

final class ChatCompactUnsupportedItem: HostedRowItem, ChatHistoryMessageRow {
    static let verticalInset: CGFloat = 4
    private static let maxWidth: CGFloat = 420

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let firstMessage: Message?
    let historyChannelCommentButton: Bool?
    let isIncoming: Bool
    let itemType: ChatItemType
    private var preparedLayout: ChatUnsupportedPapercutLayout?

    var layout: ChatUnsupportedPapercutLayout {
        preparedLayout ?? Self.makeLayout(presentation: presentation, isBubbled: isBubbled)
    }

    static func makeLayout(presentation: TelegramPresentationTheme, isBubbled: Bool) -> ChatUnsupportedPapercutLayout {
        ChatUnsupportedPapercutLayout(title: L.chat.unsupportedMessageTitle, subtitle: L.chat.unsupportedMessageInfo,
                                      action: L.chat.unsupportedUpdate,
                                      style: .make(presentation: presentation, isBubbled: isBubbled, tornEdges: false))
    }
    private(set) var cardFrame: CGRect = .zero

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool?) -> ChatCompactUnsupportedItem? {
        guard let message = ChatMessageEligibility.unsupportedMessage(in: entry), let itemType = entry.itemType else { return nil }
        return ChatCompactUnsupportedItem(size, entry: entry, message: message, itemType: itemType, interaction: interaction,
                                          presentation: presentation, channelCommentButton: channelCommentButton)
    }

    private init(_ size: CGSize, entry: ChatHistoryEntry, message: Message, itemType: ChatItemType, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, channelCommentButton: Bool?) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.historyChannelCommentButton = channelCommentButton
        self.itemType = itemType
        self.isIncoming = message.isIncoming(interaction.interactionContext.account, entry.renderType == .bubble)
        super.init(size, stableId: entry.stableId)
    }

    var isBubbled: Bool { renderType == .bubble }
    var hasBubble: Bool { false }
    var isSharable: Bool { false }
    var canHasFloatingPhoto: Bool { false }

    override var backdorColor: PlatformColor { .clear }
    override var height: CGFloat { cardFrame.height + Self.verticalInset * 2 }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != firstMessage?.id }
    override var accessibilityIsSelected: Bool { isSelectedMessage }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    var warningLeftInset: CGFloat {
        isBubbled ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction))
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let left = warningLeftInset
        let available = max(1, min(Self.maxWidth, width - left - ChatCompactRowGeometry.rightInset))
        let prepared = chatInteraction.warningLayout(width: available, presentation: presentation, bubbled: isBubbled)
        preparedLayout = prepared
        let size = prepared.size
        let x = isBubbled && !isIncoming ? width - ChatCompactRowGeometry.rightInset - size.width : left
        cardFrame = CGRect(origin: CGPoint(x: x, y: Self.verticalInset), size: size)
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { cardFrame }

    func updateApp() {
        Self.openAppUpdate()
    }

    static func openAppUpdate() {
        #if APP_STORE
        LinkHooks.shared.openExternalLink(itunesAppLink, false)
        #else
        ChatHistoryUIHooks.shared.checkForUpdates()
        #endif
    }

    static func updateLink(color: PlatformColor, font: LoomFont) -> ChatTextSpans {
        let title = L.chat.unsupportedUpdate
        return ChatTextSpans(segments: [.init(title, link: LinkHooks.shared.callbackLink(title, { _ in openAppUpdate() }))], color: color, font: font)
    }

    override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let message, !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions(stableId: stableId, timeDifference: context.timeDifference, isSelectable: isSelectable, sending: false, isFailed: false,
                              resendFailed: { _ in },
                              reply: { [weak self] in self?.replyAction() ?? false },
                              edit: { false },
                              forward: { false },
                              react: { false },
                              menuItems: { [weak self] _, point in self?.menuItems(in: point) ?? .single([]) },
                              menuAdditionView: { .single(nil) },
                              menuSideView: { .single(nil) },
                              menuPresentation: menuPresentation)
    }

    private func replyAction() -> Bool {
        guard let message, chatInteraction.presentation.canReplyInRestrictedMode, chatInteraction.chatLocation.threadMsgId != message.id else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    override var accessibilityLabel: String? { layout.title }
    override var accessibilityValue: String? { layout.subtitle }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil, isSelectable else { return false }
        toggleSelect()
        return true
    }
}

extension ChatCompactUnsupportedItem: HostedRowPreviewItem, ChatDrawnUnsupportedWarningArtwork {
    var drawnUpdateAction: PlatformAccessibilityAction {
        PlatformAccessibilityAction(layout.action, perform: { [weak self] in
            self?.updateApp()
            return true
        })
    }

    func mountPreview(in frame: CGRect) -> (any HostedRowPreviewMount)? {
        ChatUnsupportedPreviewMount(item: self, frame: frame)
    }

    var warningCard: Value {
        let layout = layout, style = layout.style
        func label(_ text: String, _ line: LoomCoreTextBackend.LabelLayout?) -> Value {
            guard let line else { return .null }
            return ["text": .string(text), "w": .double(line.size.width), "h": .double(line.size.height)]
        }
        return ["w": .double(layout.size.width), "h": .double(layout.size.height), "flat": .bool(style.isFlat), "scale": .double(System.backingScale),
                "panel": ChatLoomDrawnRecord.color(style.panelColor), "pill": ChatLoomDrawnRecord.color(style.pillColor),
                "icon": ChatLoomDrawnRecord.color(style.iconColor), "ink": ChatLoomDrawnRecord.color(style.actionColor),
                "titleInk": ChatLoomDrawnRecord.color(style.titleColor), "subtitleInk": ChatLoomDrawnRecord.color(style.subtitleColor),
                "title": label(layout.title, layout.titleLayout), "subtitle": label(layout.subtitle, layout.subtitleLayout), "action": label(layout.action, layout.actionLayout)]
    }

    func drawnAdmit(images: ChatLoomBubbleImages) -> ChatLoomTextBubble.Registered? {
        let pill = layout.pillRect(in: cardFrame)
        guard ChatLoomDrawnRecord.validRect(cardFrame), ChatLoomDrawnRecord.validRect(pill), cardFrame.contains(pill),
              let background = TelegramThemeHooks.shared.image(.iconUnsupportedBackground).cgImage,
              let foreground = TelegramThemeHooks.shared.image(.iconUnsupportedForeground).cgImage,
              let names = images.admit([background, foreground]) else { return nil }
        return .init(value: ["kind": "unsupported", "svc": true, "frame": ChatLoomDrawnRecord.rect(cardFrame), "card": warningCard,
                             "silhouette": .string(names[0]), "plane": .string(names[1])],
                     registrations: [], cost: 0, links: [:], regions: [], families: .service)
    }
}
