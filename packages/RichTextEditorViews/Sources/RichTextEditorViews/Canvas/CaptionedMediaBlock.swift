import Foundation
import RichTextEditorCore

@available(macOS 12, *)
class CaptionedMediaBlock: CanvasBlock {
    static let verticalInset = BlockMetrics.shared["mediaInset"]
    static let captionGap = BlockMetrics.shared["captionGap"]
    private static var measuredCaptionLineHeight: CGFloat?

    let id: BlockID
    let caption: BlockLayout
    let mapper: AttributedStringMapper
    var frame: CGRect = .zero
    var nodeStart: Int = 0
    var layoutWidth: CGFloat
    var hostHeight: CGFloat?
    var contentMargin: CGFloat = BlockMetrics.pageMargin

    init(id: BlockID, caption runs: [TextRun], mapper: AttributedStringMapper, width: CGFloat) {
        let paragraph = ParagraphBlock(id: id, style: .caption, paragraph: ParagraphAttributes(alignment: .left), runs: runs)
        caption = BlockLayout(attributedString: mapper.attributedString(for: paragraph), width: max(width, 1))
        self.id = id
        self.mapper = mapper
        layoutWidth = max(width, 1)
    }

    var mediaAreaHeight: CGFloat { 0 }

    func updateHostHeight(_ height: CGFloat) -> Bool {
        if let hostHeight, abs(hostHeight - height) <= 0.5 { return false }
        hostHeight = height
        return true
    }

    private func captionLineHeight() -> CGFloat {
        if let height = Self.measuredCaptionLineHeight { return height }
        let sample = ParagraphBlock(id: BlockID.generate(), style: .caption, runs: [TextRun(text: "x")])
        let height = BlockLayout(attributedString: mapper.attributedString(for: sample), width: 100_000).boundingHeight
        Self.measuredCaptionLineHeight = height
        return height
    }

    var textLayout: BlockLayout? { caption }
    var nodeSize: Int { caption.length + 5 }
    var textStart: Int { nodeStart + 2 }

    var height: CGFloat {
        Self.verticalInset + mediaAreaHeight + Self.captionGap
            + max(caption.boundingHeight, captionLineHeight()) + Self.verticalInset
    }

    var textOrigin: CGPoint {
        CGPoint(x: frame.minX, y: frame.minY + Self.verticalInset + mediaAreaHeight + Self.captionGap)
    }

    func setWidth(_ width: CGFloat) {
        layoutWidth = max(width, 1)
        caption.setWidth(layoutWidth)
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        if point.y < textOrigin.y { return nodeStart }
        let local = CGPoint(x: point.x - textOrigin.x, y: point.y - textOrigin.y)
        return textStart + caption.closestOffset(toPoint: local)
    }

    func currentBlock() -> Block { .paragraph(ParagraphBlock(id: id, runs: [])) }
    func currentModelBlock() -> CanvasModelBlock { .core(currentBlock()) }

    func leafRegions() -> [LeafTextRegion] {
        [LeafTextRegion(layout: caption, globalStart: textStart, length: caption.length,
                        ref: .caption(id), canvasOrigin: textOrigin)]
    }
}
