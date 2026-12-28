import Foundation
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputView
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramTheme

class ChatHistoryMessageItem: HostedRowItem {
    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let isIncoming: Bool

    init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, incoming: Bool) {
        self.entry = entry
        chatInteraction = interaction
        self.presentation = presentation
        isIncoming = incoming
        super.init(size, stableId: entry.stableId)
    }

    final override var backdorColor: PlatformColor { .clear }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        (self as? ChatHistoryMessageRow)?.historyResizeAnchor(previous: previous)
    }

    override var isSelectable: Bool {
        guard let row = self as? ChatHistoryMessageRow else { return false }
        return chatInteraction.chatLocation.threadMsgId != row.firstMessage?.id
    }

    override var accessibilityIsSelected: Bool {
        (self as? ChatHistoryMessageRow)?.isSelectedMessage ?? false
    }

    override func accessibilityPerformPress() -> Bool {
        (self as? ChatHistoryMessageRow)?.performSelectionPress() ?? super.accessibilityPerformPress()
    }

    override var menuAdditionView: Signal<PlatformWindow?, NoError> {
        (self as? ChatCompactMediaChromeRow)?.historyRowActions.menuAdditionView() ?? super.menuAdditionView
    }

    override var menuSideView: Signal<PlatformWindow?, NoError> {
        (self as? ChatCompactMediaChromeRow)?.historyRowActions.menuSideView() ?? super.menuSideView
    }

    override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let row = self as? ChatHistoryMessageRow, let message = row.message, !row.context.isFrozen else { return .single([]) }
        return ChatUI.chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }
}

class ChatCompactBubbleItem: ChatHistoryMessageItem {
    let itemType: ChatItemType
    let statusLook: ChatHistoryStatus.Look
    let sending: Bool
    let isFailed: Bool
    let compactReply: ChatCompactReply?
    let neighbors: MessageBubbleImageNeighbors
    var richStatusSubscriptions: [MetaDisposable] = []

    init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                incoming: Bool, itemType: ChatItemType, look: ChatHistoryStatus.Look, delivery: (sending: Bool, failed: Bool),
                reply: ChatCompactReply?, neighbors: MessageBubbleImageNeighbors) {
        self.itemType = itemType
        statusLook = look
        sending = delivery.sending
        isFailed = delivery.failed
        compactReply = reply
        self.neighbors = neighbors
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming)
    }

    deinit {
        guard !richStatusSubscriptions.isEmpty else { return }
        Queue.mainQueue().async { [richStatusSubscriptions] in richStatusSubscriptions.forEach { $0.dispose() } }
    }

    static func statusIcons(bubbled: Bool, incoming: Bool, read: Bool, log: Bool, delivery: (sending: Bool, failed: Bool),
                                   look: ChatHistoryStatus.Look, list: ChatCompactChrome.List?) -> (state: LoomPixelImage?, read: LoomPixelImage?) {
        guard bubbled else { return (list?.state, list?.read) }
        guard !incoming, !log, !delivery.sending, !delivery.failed else { return (nil, nil) }
        return (look.icon("stateIcon"), read ? look.icon("readIcon") : nil)
    }

    func makeStatusMarks(_ state: (LoomPixelImage?, CGRect?), _ read: (LoomPixelImage?, CGRect?), offset: CGPoint = .zero) -> [ChatLoomTextBubble.Check] {
        [state, read].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return .init(image: icon, frame: rect.offsetBy(dx: offset.x, dy: offset.y))
        }
    }

    func makeBackdrop(frame: CGRect, leading: Bool) -> ChatLoomBubbleBackdrop? {
        let (mask, insets) = messageBubbleMaskImage(incoming: leading, neighbors: neighbors)
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: frame, incoming: isIncoming, presentation: presentation)
    }
}

protocol ChatCompactMediaHostedRow: ChatCompactMediaChromeRow, ChatCompactListRow {
    var stateIcon: LoomPixelImage? { get }
    var readIcon: LoomPixelImage? { get }
    var fullDate: String { get }
    var geometry: ChatCompactMediaGeometry { get }
    var statusLook: ChatHistoryStatus.Look { get }
    var reactionsFrame: CGRect? { get }
}

extension ChatCompactMediaHostedRow {
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.media }
    var chromeStamp: CGRect { geometry.stamp }
    var reactionsFrame: CGRect? { geometry.reactions }
    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed, look: statusLook)
    }
}

extension ChatCompactMediaHostedRow where Self: ChatCompactBubbleItem {
    func mediaStatus(read: Bool, consumable: Bool) -> ChatMessageAccessibility.Status {
        if isIncoming { return .none }
        if isFailed { return .failed }
        if sending { return .sending }
        return .sent(read: read, played: consumable ? (parent.consumableContent?.consumed ?? false) : nil)
    }

    var historyRowActions: ChatHistoryRowActions {
        .compactMedia(self, message: parent, sending: sending, isFailed: isFailed)
    }

    var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        return makeBackdrop(frame: geometry.bubble, leading: geometry.leading ?? isIncoming)
    }

    var statusMarks: [ChatLoomTextBubble.Check] {
        makeStatusMarks((stateIcon, geometry.state), (readIcon, geometry.read), offset: CGPoint(x: listStampShift, y: 0))
    }
}

extension ChatCompactMediaChromeRow {
    var fullDate: String {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.marks ?? mediaChrome?.marks)?.edit?.date).text
    }
}
