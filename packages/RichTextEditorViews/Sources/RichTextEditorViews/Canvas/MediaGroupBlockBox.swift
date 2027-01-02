import Foundation
import RichTextEditorCore

@available(macOS 12, *)
final class MediaGroupBlockBox: CaptionedMediaBlock {
    var kind: MediaGroupKind
    var mediaIDs: [String]
    var spoilers: [Bool]
    var mosaicProvider: (([String], CGFloat) -> [CGRect])?

    static let placeholderHeight = BlockMetrics.shared["groupPlaceholder"]

    init(group block: MediaGroupBlock, mapper: AttributedStringMapper, width: CGFloat) {
        kind = block.kind
        mediaIDs = block.mediaIDs
        spoilers = block.spoilers
        super.init(id: block.id, caption: block.caption, mapper: mapper, width: width)
    }

    var canvasWidth: CGFloat { layoutWidth + contentMargin * 2 }

    func tileFrames() -> [CGRect] {
        guard let mosaic = mosaicProvider, !mediaIDs.isEmpty else { return [] }
        return mosaic(mediaIDs, max(canvasWidth, 1))
    }

    override var mediaAreaHeight: CGFloat {
        switch kind {
        case .collage:
            let bottom = tileFrames().lazy.map { $0.maxY }.max()
            return min(bottom ?? MediaGroupBlockBox.placeholderHeight, BlockMetrics.maxMediaHeight)
        case .slideshow:
            return min(hostHeight ?? MediaGroupBlockBox.placeholderHeight, BlockMetrics.maxMediaHeight)
        }
    }

    var mediaOrigin: CGPoint {
        CGPoint(x: frame.minX - contentMargin, y: frame.minY + Self.verticalInset)
    }

    override func currentModelBlock() -> CanvasModelBlock {
        .mediaGroup(MediaGroupBlock(id: id, kind: kind, mediaIDs: mediaIDs,
                                    caption: mapper.runs(from: caption.attributedString), spoilers: spoilers))
    }
}
