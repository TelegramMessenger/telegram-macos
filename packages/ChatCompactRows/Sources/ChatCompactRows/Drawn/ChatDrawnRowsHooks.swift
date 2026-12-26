import AppAnalytics
import InputDataUI
import TelegramMedia
import ChatCore
import ChatHistoryModel
import HostedRows
import InAppSettings
import Foundation; import InputTextView
import InputView
import InstantPageRendering
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramTheme

public struct ChatLoomDrawnPreview: Equatable {
    public let media: QuickPreviewMedia
    public let frame: CGRect

    public init(_ media: QuickPreviewMedia, _ frame: CGRect) {
        self.media = media
        self.frame = frame
    }
}

public protocol ChatDrawnUnsupportedWarningArtwork {
    var drawnUpdateAction: PlatformAccessibilityAction { get }
    func drawnAdmit(images: ChatLoomBubbleImages) -> ChatLoomTextBubble.Registered?
}

public final class DrawnRowLease {
    public init() {}
}

public protocol ChatDrawnStickerPlayer: LoomHostedLayer {
    func playAgain()
}

protocol ChatDrawnVideoAutoplayPlayer: AnyObject {
    var status: Signal<MediaPlayerStatus, NoError> { get }
    func attachPlayerSurface(_ surface: MediaPlayerSurface)
    func setActionAtEnd(_ action: MediaPlayerActionAtEnd)
    func play()
    func pause()
    func seek(timestamp: Double, play: Bool?)
}

public protocol ChatDrawnRichDocumentRow: HostedRowItem {
    var context: any AccountContextProtocol { get }
    var chatInteraction: ChatInteraction { get }
    var message: Message? { get }
    var presentation: TelegramPresentationTheme { get }
    var richDocumentLayout: InstantPageV2Layout { get }
    var richDocumentDownload: AutomaticMediaDownloadSettings { get }
    var richDocumentAutoplay: AutoplayMediaPreferences { get }
    var richDocumentBubbled: Bool { get }
}

extension ChatDrawnRichDocumentRow {
    func richMedia(_ index: Int) -> InstantPageMedia? {
        richDocumentLayout.allMedias().first(where: { $0.index == index })
    }
}

public protocol ChatDrawnRichTextRow: AnyObject {
    var richTextMayItems: Bool { get }
    func revealRichTextSpoilers()
    func richSelectable(_ entry: ChatLoomDrawnRichTextHost.Entry, source: ChatHostSelectableText, id: String) -> ChatDrawnSelectableText?
    func configureRichTextLinks(_ interactions: TextViewInteractions)
    var linkText: ChatDrawnSelectableText? { get }
    func pressRichButton(_ index: Int) -> (() -> Void)?
}

public protocol ChatHistoryServiceRow: ChatHistoryMessageRow {
    func serviceLayout(width: CGFloat, textSize: CGSize) -> LoomRecord
    var serviceText: ChatHostSelectableText { get }
    var servicePill: Value { get }
}

public protocol ChatDrawnWidgetMediaRow: AnyObject {
    var drawnWidgetSourcePrefix: String { get }
    var drawnWidgetCorners: LoomImageOptions { get }
    var drawnWidgetNetworkNotice: String? { get }
    var drawnWidgetNetworkNoticeOrigin: CGPoint { get }
}

public struct ChatLoomQuoteLayout {
    public struct Selection {
        public let layout: ChatDrawnSelectableText
        public let range: NSRange
        let clip: CGRect?

        public func rects() -> [CGRect] {
            let saved = layout.selectedRange
            defer { layout.selectedRange = saved }
            layout.selectedRange.range = range
            let rects = layout.drawnSelectionRects(size: layout.layoutSize)
            guard let clip else { return rects }
            return rects.map { $0.intersection(clip) }.filter { !$0.isEmpty }
        }
    }

    private let value: ChatTextValue
    private let blocks: [(layout: ChatDrawnSelectableText, sourceRange: NSRange, clip: CGRect?)]

    public init(_ text: ChatDrawnSelectableText) {
        value = text.value
        blocks = [(text, NSRange(location: 0, length: text.value.length), nil)]
    }

    public init(value: ChatTextValue, blockRanges: [NSRange],
                blocks: [(text: ChatDrawnSelectableText, fold: ChatLoomDrawnTextFold)]) {
        self.value = value
        self.blocks = blocks.compactMap { block in
            let index = block.fold.index
            guard blockRanges.indices.contains(index) else { return nil }
            return (block.text, blockRanges[index], Self.clip(for: block.fold))
        }
    }

    private static func clip(for fold: ChatLoomDrawnTextFold) -> CGRect? {
        guard fold.collapsed else { return nil }
        return fold.hidesGlyphs ? .null : fold.fadeFrame
    }

    public func selections(text: String, offset: Int?) -> [Selection] {
        ChatLoomDrawnRowNative.quoteSpans(layoutText: value, blockRanges: blocks.map(\.sourceRange),
                                        blockStrings: blocks.map { $0.layout.value.string as NSString }, text: text, offset: offset).map { span in
            let block = blocks[span.block]
            return .init(layout: block.layout, range: span.range, clip: block.clip)
        }
    }
}

public protocol ChatDrawnTopicSeparatorRow: HostedRowItem {
    var drawnTopicEntry: ChatHistoryEntry { get }
    var drawnTopicContext: (any AccountContextProtocol)? { get }
    var drawnTopicColor: PlatformColor { get }
}

public protocol ChatDrawnAudioRow: ChatHistoryMessageRow {
    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio?
}

public protocol ChatDrawnMediaGroup: ChatHistoryMessageRow {
    var visualCells: [ChatLoomVisualBubble.SourceCell] { get }
}

public protocol ChatDrawnVisualRow: ChatDrawnMediaGroup {
    var geometry: ChatCompactMediaGeometry { get }
    var backdrop: ChatLoomBubbleBackdrop? { get }
    var date: ChatHostSelectableText { get }
    var statusMarks: [ChatLoomTextBubble.Check] { get }
    var pill: ChatLoomVisualBubble.Pill? { get }
    var caption: ChatHostSelectableText? { get }
    var captionMessage: Message? { get }
    var captionLayout: ChatCompactCaption.Layout? { get }
    var visualChrome: ChatLoomDrawnRowChrome { get }
    var visualAuthor: ChatLoomDrawnTextSource? { get }
    var paidLayout: ChatLoomVisualBubble.Paid? { get }
    var visualReactionsFrame: CGRect? { get }
    func addVisualMarkup(to bubble: inout ChatLoomVisualBubble)
}

public enum ChatDrawnRowsHooks {
    public static var isCompactMessageRow: (HostedRowItem?) -> Bool = { _ in false }
    public static var makeWidgetControl: (ChatLoomDrawnRows, String, NSSize) -> LoomNativeControl? = { _, _, _ in nil }
    public static var serviceMediaControl: (ChatLoomDrawnRows, String, NSSize) -> LoomNativeControl? = { _, _, _ in nil }
    public static var makeAvatarControl: (any ChatFloatingAvatarRow, ChatLoomDrawnRows, Int, CGSize) -> LoomNativeControl? = { _, _, _, _ in nil }
    public static var makeStickerPlayer: (ChatLoomDrawnRows, Int) -> (any ChatDrawnStickerPlayer)? = { _, _ in nil }
    public static var showSingleTimeMedia: (any AccountContextProtocol, Message) -> Void = { _, _ in }
    public static var draggableVisual: (ChatLoomVisualBubble.Region, ChatHistoryMessageRow, ChatLoomDrawnRows) -> (Media, Message)? = { _, _, _ in nil }
    public static var fragmentAdMenuItem: (ChatLoomDrawnRowTarget, CGPoint) -> HostedRowItem? = { _, _ in nil }
    public static var activateRegionAnchor: (ChatLoomDrawnRowTarget, CGPoint, CGPoint, Int, LoomView, ChatLoomDrawnRowHost?) -> Bool = { _, _, _, _, _, _ in false }
    public static var performRegion: (ChatLoomTextBubble.Region, ChatLoomDrawnRowTarget, CGPoint, LoomView, ChatLoomDrawnRowHost?) -> Bool = { _, _, _, _, _ in false }
    public static var performVisual: (ChatLoomVisualBubble.Region, ChatHistoryMessageRow, ChatLoomDrawnRows) -> Void = { _, _, _ in }
    public static var showRegionMenu: (ChatLoomDrawnRowTarget, CGPoint, PlatformInputEvent, LoomView) -> Bool = { _, _, _, _ in false }
    public static var quoteLookupLayout: (ChatHistoryMessageRow, MessageId?) -> ChatLoomQuoteLayout? = { _, _ in nil }
    public static var resourceIsLocal: (ChatLoomDrawnRows, String) -> Void = { _, _ in }

    public static var chatMenuItems: (Message, ChatHistoryEntry?, (ChatDrawnSelectableText?, LinkType?)?, ChatInteraction) -> Signal<[ContextMenuItem], NoError> = { _, _, _, _ in .complete() }
    public static var activateSticker: (ChatCompactStickerItem) -> Bool = { _ in false }
    public static var makeReactionPeerMenuItem: (@escaping () -> Void, Peer, any AccountContextProtocol, ChatReactionsLayout.Reaction.Source, Int32?, Message, MessageReaction.Reaction, AnalyticsContext) -> ContextMenuItem = { handler, peer, _, _, _, _, _, _ in ContextMenuItem(peer.displayTitle, handler: handler) }
}
