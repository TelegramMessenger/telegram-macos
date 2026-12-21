import Foundation
import RichTextEditorCore

@available(macOS 12, *)
final class MediaGroupBlockBox: CaptionedMediaBlock {
    let id: BlockID
    var kind: MediaGroupKind
    var mediaIDs: [String]
    var spoilers: [Bool]
    static var measuredCaptionLineHeight: CGFloat?
    let caption: BlockLayout
    let mapper: AttributedStringMapper

    var frame: CGRect = .zero
    var nodeStart: Int = 0
    var layoutWidth: CGFloat

    var mosaicProvider: (([String], CGFloat) -> [CGRect])?
    var hostHeight: CGFloat?

    static let placeholderHeight: CGFloat = 200

    var contentMargin: CGFloat = CanvasMetrics.pageMargin

    init(group block: MediaGroupBlock, mapper: AttributedStringMapper, width: CGFloat) {
        id = block.id
        kind = block.kind
        mediaIDs = block.mediaIDs
        spoilers = block.spoilers
        self.mapper = mapper
        layoutWidth = max(width, 1)
        caption = Self.makeCaptionLayout(id: block.id, runs: block.caption, mapper: mapper, width: width)
    }

    var canvasWidth: CGFloat { layoutWidth + contentMargin * 2 }

    func tileFrames() -> [CGRect] {
        guard let mosaic = mosaicProvider, !mediaIDs.isEmpty else { return [] }
        return mosaic(mediaIDs, max(canvasWidth, 1))
    }

    var mediaAreaHeight: CGFloat {
        switch kind {
        case .collage:
            let frames = tileFrames()
            guard !frames.isEmpty else { return MediaGroupBlockBox.placeholderHeight }
            return min(frames.map { $0.maxY }.max() ?? MediaGroupBlockBox.placeholderHeight, CanvasMetrics.maxMediaHeight)
        case .slideshow:
            return min(hostHeight ?? MediaGroupBlockBox.placeholderHeight, CanvasMetrics.maxMediaHeight)
        }
    }

    var mediaOrigin: CGPoint {
        CGPoint(x: frame.minX - contentMargin, y: frame.minY + Self.verticalInset)
    }

    func currentModelBlock() -> CanvasModelBlock {
        .mediaGroup(MediaGroupBlock(id: id, kind: kind, mediaIDs: mediaIDs,
                                    caption: mapper.runs(from: caption.attributedString), spoilers: spoilers))
    }
}
