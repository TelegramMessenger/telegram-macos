import Foundation
import LoomCore

public struct LoomCaptionRuler {
    let offset: (LoomShapedLine, Int) -> CGFloat
    let index: (LoomShapedLine, CGPoint) -> Int
    let pen: (_ line: LoomShapedLine, _ flush: CGFloat, _ width: CGFloat) -> CGFloat
    let tail: (LoomShapedLine) -> CGFloat

    public init(offset: @escaping (LoomShapedLine, Int) -> CGFloat, index: @escaping (LoomShapedLine, CGPoint) -> Int,
                pen: @escaping (_ line: LoomShapedLine, _ flush: CGFloat, _ width: CGFloat) -> CGFloat, tail: @escaping (LoomShapedLine) -> CGFloat) {
        self.offset = offset
        self.index = index
        self.pen = pen
        self.tail = tail
    }
}

#if !canImport(CoreGraphics)
extension LoomCaptionRuler {
    public static let clusters = LoomCaptionRuler(
        offset: { $0.caret(at: $1).primary }, index: { $0.character(at: $1) },
        pen: { $0.pen(flush: $1, width: $2) }, tail: { $0.metrics.descent - $0.metrics.leading }
    )
}
#endif
