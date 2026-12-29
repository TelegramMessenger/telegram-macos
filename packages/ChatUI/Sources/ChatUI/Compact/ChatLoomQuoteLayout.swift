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
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramTheme

struct ChatLoomDrawnPreview: Equatable {
    let media: QuickPreviewMedia
    let frame: CGRect

    init(_ media: QuickPreviewMedia, _ frame: CGRect) {
        self.media = media
        self.frame = frame
    }
}

final class DrawnRowLease {
    init() {}
}

protocol ChatDrawnVideoAutoplayPlayer: AnyObject {
    var status: Signal<MediaPlayerStatus, NoError> { get }
    func attachPlayerSurface(_ surface: MediaPlayerSurface)
    func setActionAtEnd(_ action: MediaPlayerActionAtEnd)
    func play()
    func pause()
    func seek(timestamp: Double, play: Bool?)
}

extension ChatCompactTextItem {
    func richMedia(_ index: Int) -> InstantPageMedia? {
        richDocumentLayout.allMedias().first(where: { $0.index == index })
    }
}

struct ChatLoomQuoteLayout {
    struct Selection {
        let layout: ChatDrawnSelectableText
        let range: NSRange
        let clip: CGRect?

        func rects() -> [CGRect] {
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

    init(_ text: ChatDrawnSelectableText) {
        value = text.value
        blocks = [(text, NSRange(location: 0, length: text.value.length), nil)]
    }

    init(value: ChatTextValue, blockRanges: [NSRange],
                blocks: [(text: ChatDrawnSelectableText, fold: ChatLoomDrawnTextFold)]) {
        self.value = value
        self.blocks = blocks.compactMap { block in
            let index = block.fold.index
            guard blockRanges.indices.contains(index) else { return nil }
            return (block.text, blockRanges[index], Self.clip(for: block.fold))
        }
    }

    static func lookup(_ item: ChatHistoryMessageRow, messageId: EngineMessage.Id?) -> Self? {
        if let media = item as? ChatCompactMediaItem { return media.captionQuoteLayout(for: messageId) }
        if let grouped = item as? ChatCompactGroupedAudioItem { return grouped.captionQuoteLayout(for: messageId) }
        guard messageId == nil || item.message?.id == messageId else { return nil }
        if let file = item as? ChatCompactAttachmentItem { return file.captionQuoteLayout }
        if let audio = item as? ChatCompactMediaAudioItem { return audio.captionQuoteLayout }
        guard let text = item as? ChatCompactTextItem else { return nil }
        if let folded = text.foldedBody {
            return .init(value: text.textSpans, blockRanges: folded.blockRanges, blocks: folded.blocks.map { ($0.text, $0.fold) })
        }
        return text.body.map { .init($0) }
    }

    private static func clip(for fold: ChatLoomDrawnTextFold) -> CGRect? {
        guard fold.collapsed else { return nil }
        return fold.hidesGlyphs ? .null : fold.fadeFrame
    }

    func selections(text: String, offset: Int?) -> [Selection] {
        ChatLoomDrawnRowNative.quoteSpans(layoutText: value, blockRanges: blocks.map(\.sourceRange),
                                        blockStrings: blocks.map { $0.layout.value.string as NSString }, text: text, offset: offset).map { span in
            let block = blocks[span.block]
            return .init(layout: block.layout, range: span.range, clip: block.clip)
        }
    }
}

protocol ChatDrawnAudioRow: ChatHistoryMessageRow {
    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio?
}

protocol ChatDrawnMediaGroup: ChatHistoryMessageRow {
    var visualCells: [ChatLoomVisualBubble.SourceCell] { get }
    func message(at point: CGPoint) -> EngineRawMessage?
}
