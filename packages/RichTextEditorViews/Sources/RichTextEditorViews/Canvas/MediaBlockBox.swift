import Foundation
import RichTextEditorCore

@available(macOS 12, *)
final class MediaBlockBox: CaptionedMediaBlock {
    var kind: MediaKind
    var mediaID: String
    var spoiler: Bool
    var displayWidth: CGFloat?

    static let placeholderHeight = BlockMetrics.shared["mediaPlaceholder"]

    init(media block: MediaBlock, mapper: AttributedStringMapper, width: CGFloat) {
        kind = block.kind
        mediaID = block.mediaID
        spoiler = block.spoiler
        displayWidth = block.displayWidth
        super.init(id: block.id, caption: block.caption, mapper: mapper, width: width)
        hostHeight = block.height
    }

    override var mediaAreaHeight: CGFloat { min(hostHeight ?? MediaBlockBox.placeholderHeight, BlockMetrics.maxMediaHeight) }

    var mediaOrigin: CGPoint { CGPoint(x: frame.minX, y: frame.minY + Self.verticalInset) }

    var mediaBleeds: Bool { kind == .video || kind == .image }

    override func currentModelBlock() -> CanvasModelBlock {
        .media(MediaBlock(id: id, kind: kind, mediaID: mediaID, displayWidth: displayWidth,
                          height: hostHeight, caption: mapper.runs(from: caption.attributedString), spoiler: spoiler))
    }
}
