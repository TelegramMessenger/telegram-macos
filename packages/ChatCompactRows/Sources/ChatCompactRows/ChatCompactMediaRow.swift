import Foundation
import ChatCore
import ChatCompactRows
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import InputView
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramTheme

open class ChatCompactBubbleItem: HostedRowItem {
    public let entry: ChatHistoryEntry
    public let chatInteraction: ChatInteraction
    public let presentation: TelegramPresentationTheme
    public let isIncoming: Bool
    public let itemType: ChatItemType
    public let statusLook: ChatHistoryStatus.Look
    public let sending: Bool
    public let isFailed: Bool
    public let compactReply: ChatCompactReply?
    public let neighbors: MessageBubbleImageNeighbors

    public init(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                incoming: Bool, itemType: ChatItemType, look: ChatHistoryStatus.Look, delivery: (sending: Bool, failed: Bool),
                reply: ChatCompactReply?, neighbors: MessageBubbleImageNeighbors) {
        self.entry = entry
        chatInteraction = interaction
        self.presentation = presentation
        isIncoming = incoming
        self.itemType = itemType
        statusLook = look
        sending = delivery.sending
        isFailed = delivery.failed
        compactReply = reply
        self.neighbors = neighbors
        super.init(size, stableId: entry.stableId)
    }

    public final override var backdorColor: PlatformColor { .clear }
}

public protocol ChatCompactMediaHostedRow: ChatCompactMediaChromeRow, ChatCompactListRow {
    var stateIcon: LoomPixelImage? { get }
    var readIcon: LoomPixelImage? { get }
    var fullDate: String { get }
    var geometry: ChatCompactMediaGeometry { get }
    var statusLook: ChatHistoryStatus.Look { get }
    var reactionsFrame: CGRect? { get }
}

extension ChatCompactMediaHostedRow {
    public var chromeBubble: CGRect { geometry.bubble }
    public var chromeContent: CGRect { geometry.media }
    public var chromeStamp: CGRect { geometry.stamp }
    public var reactionsFrame: CGRect? { geometry.reactions }
    public func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    public var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed, look: statusLook)
    }
}

extension ChatCompactMediaHostedRow where Self: ChatCompactBubbleItem {
    public func mediaStatus(read: Bool, consumable: Bool) -> ChatMessageAccessibility.Status {
        if isIncoming { return .none }
        if isFailed { return .failed }
        if sending { return .sending }
        return .sent(read: read, played: consumable ? (parent.consumableContent?.consumed ?? false) : nil)
    }

    public var historyRowActions: ChatHistoryRowActions {
        .compactMedia(self, message: parent, sending: sending, isFailed: isFailed)
    }

    public var bubbleMask: (LoomPixelImage, PlatformEdgeInsets) {
        messageBubbleMaskImage(incoming: geometry.leading ?? isIncoming, neighbors: neighbors)
    }

    public var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }

    public var statusMarks: [ChatLoomTextBubble.Check] {
        [(stateIcon, geometry.state), (readIcon, geometry.read)].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return .init(image: icon, frame: rect.offsetBy(dx: listStampShift, dy: 0))
        }
    }
}

extension ChatCompactMediaChromeRow {
    public var fullDate: String {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.marks ?? mediaChrome?.marks)?.edit?.date).text
    }
}
