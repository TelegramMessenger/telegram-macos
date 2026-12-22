#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
protocol CaptionedMediaBlock: CanvasBlock {
    var caption: BlockLayout { get }
    var mediaAreaHeight: CGFloat { get }
    var layoutWidth: CGFloat { get set }
    static var measuredCaptionLineHeight: CGFloat? { get set }
}

@available(macOS 12, *)
extension CaptionedMediaBlock {
    static var verticalInset: CGFloat { 8 }
    static var captionGap: CGFloat { 4 }

    static func makeCaptionLayout(id: BlockID, runs: [TextRun], mapper: AttributedStringMapper, width: CGFloat) -> BlockLayout {
        let paragraph = ParagraphBlock(id: id, style: .caption, paragraph: ParagraphAttributes(alignment: .left), runs: runs)
        return BlockLayout(attributedString: mapper.attributedString(for: paragraph), width: max(width, 1))
    }

    private func captionLineHeight() -> CGFloat {
        if let height = Self.measuredCaptionLineHeight { return height }
        let sample = ParagraphBlock(id: BlockID.generate(), style: .caption, runs: [TextRun(text: "x")])
        let height = BlockLayout(attributedString: mapper.attributedString(for: sample), width: 100_000).boundingHeight
        Self.measuredCaptionLineHeight = height
        return height
    }

    var textLayout: BlockLayout { caption }
    var textLength: Int { caption.length }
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

    func leafRegions() -> [LeafTextRegion] {
        [LeafTextRegion(layout: caption, globalStart: textStart, length: caption.length,
                        ref: .caption(id), canvasOrigin: textOrigin)]
    }

    func contextualPaint() -> [LoomContextPaint] { [caption.textPaint(at: textOrigin)] }
}
