import Foundation
import RichTextEditorCore

@available(macOS 12, *)
protocol CanvasBlock: PaintedBlock {
    var id: BlockID { get }
    var mapper: AttributedStringMapper { get }
    var nodeSize: Int { get }
    var nodeStart: Int { get set }
    var textLayout: BlockLayout? { get }
    var textStart: Int { get }
    var textOrigin: CGPoint { get }
    var frame: CGRect { get set }
    var height: CGFloat { get }
    func setWidth(_ width: CGFloat)
    func recompute()
    func currentBlock() -> Block
    func currentModelBlock() -> CanvasModelBlock
    func closestPosition(toCanvasPoint point: CGPoint) -> Int
    func leafRegions() -> [LeafTextRegion]
}

@available(macOS 12, *)
extension CanvasBlock {
    func recompute() {}
    var textStart: Int { nodeStart }
    var textLayout: BlockLayout? { nil }
    var textLength: Int { textLayout?.length ?? 0 }
    var textOrigin: CGPoint { frame.origin }

    func textOffset(at position: Int, includingSecondary: Bool = false) -> Int? {
        if !includingSecondary || self is BlockBox {
            guard let layout = textLayout else { return nil }
            let start = textStart
            return position >= start && position <= start + layout.length ? position - start : nil
        }
        for region in leafRegions() {
            if position >= region.globalStart, position <= region.globalStart + region.length { return position - region.globalStart }
        }
        return nil
    }

    func currentModelBlock() -> CanvasModelBlock { .core(currentBlock()) }
}
