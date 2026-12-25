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
