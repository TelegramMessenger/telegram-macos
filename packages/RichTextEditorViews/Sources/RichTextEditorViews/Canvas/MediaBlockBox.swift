import Foundation
import RichTextEditorCore

@available(macOS 12, *)
final class MediaBlockBox: CaptionedMediaBlock {
    let id: BlockID
    var kind: MediaKind
    var mediaID: String
    var spoiler: Bool
    var displayWidth: CGFloat?
    var hostHeight: CGFloat?
    static var measuredCaptionLineHeight: CGFloat?
    let caption: BlockLayout
    let mapper: AttributedStringMapper

    var frame: CGRect = .zero
    var nodeStart: Int = 0
    var layoutWidth: CGFloat

    var contentMargin: CGFloat = CanvasMetrics.pageMargin

    static let placeholderHeight: CGFloat = 60

    init(media block: MediaBlock, mapper: AttributedStringMapper, width: CGFloat) {
        id = block.id
        kind = block.kind
        mediaID = block.mediaID
        spoiler = block.spoiler
        displayWidth = block.displayWidth
        hostHeight = block.height
        self.mapper = mapper
        layoutWidth = max(width, 1)
        caption = Self.makeCaptionLayout(id: block.id, runs: block.caption, mapper: mapper, width: width)
    }

    var mediaAreaHeight: CGFloat { min(hostHeight ?? MediaBlockBox.placeholderHeight, CanvasMetrics.maxMediaHeight) }

    var mediaOrigin: CGPoint { CGPoint(x: frame.minX, y: frame.minY + Self.verticalInset) }

    var mediaBleeds: Bool { kind == .video || kind == .image }

    func currentModelBlock() -> CanvasModelBlock {
        .media(MediaBlock(id: id, kind: kind, mediaID: mediaID, displayWidth: displayWidth,
                          height: hostHeight, caption: mapper.runs(from: caption.attributedString), spoiler: spoiler))
    }
}
