#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
protocol CanvasBlock: AnyObject {
    var id: BlockID { get }
    var mapper: AttributedStringMapper { get }
    var nodeSize: Int { get }
    var nodeStart: Int { get set }
    var textLayout: BlockLayout { get }
    var textStart: Int { get }
    var textLength: Int { get }
    var textOrigin: CGPoint { get }
    var frame: CGRect { get set }
    var height: CGFloat { get }
    func setWidth(_ width: CGFloat)
    func currentBlock() -> Block
    func currentModelBlock() -> CanvasModelBlock
    func closestPosition(toCanvasPoint point: CGPoint) -> Int
    func leafRegions() -> [LeafTextRegion]
    func contextualPaint() -> [LoomContextPaint]
}

@available(macOS 12, *)
extension CanvasBlock {
    func primaryTextOffset(at position: Int) -> Int? {
        guard let region = leafRegions().first(where: { $0.globalStart == textStart }),
              position >= region.globalStart, position <= region.globalStart + region.length else { return nil }
        return position - region.globalStart
    }

    func currentModelBlock() -> CanvasModelBlock { .core(currentBlock()) }
}
