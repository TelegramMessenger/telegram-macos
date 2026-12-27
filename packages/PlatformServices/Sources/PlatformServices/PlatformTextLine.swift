import Foundation

public struct TextLineMetrics: Equatable {
    public let width: CGFloat
    public let ascent: CGFloat
    public let descent: CGFloat
    public let leading: CGFloat

    public init(width: CGFloat, ascent: CGFloat, descent: CGFloat, leading: CGFloat) {
        (self.width, self.ascent, self.descent, self.leading) = (width, ascent, descent, leading)
    }
}

public protocol PlatformTextLine {
    var metrics: TextLineMetrics { get }
    var width: CGFloat { get }
    var trailingWhitespace: CGFloat { get }
    var stringRange: NSRange { get }
    var containsRightToLeft: Bool { get }
    func offset(at index: Int) -> CGFloat
    func index(at position: CGPoint) -> Int
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)]
}

public struct TextLineRun {
    let range: NSRange
    let minX: CGFloat
    let maxX: CGFloat
    let isRightToLeft: Bool

    public init(range: NSRange, minX: CGFloat, maxX: CGFloat, isRightToLeft: Bool) {
        (self.range, self.minX, self.maxX, self.isRightToLeft) = (range, minX, maxX, isRightToLeft)
    }
}

public extension PlatformTextLine {
    var trimmedWidth: CGFloat { width - trailingWhitespace }
    var containsRightToLeft: Bool { false }

    func spans(of range: NSRange, in runs: [TextLineRun]) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = []
        for run in runs {
            let start = max(range.location, run.range.location), end = min(NSMaxRange(range), NSMaxRange(run.range))
            guard start < end else { continue }
            let edges = run.isRightToLeft ? (run.maxX, run.minX) : (run.minX, run.maxX)
            let leading = start == run.range.location ? edges.0 : offset(at: start), trailing = end == NSMaxRange(run.range) ? edges.1 : offset(at: end)
            let span = (minX: min(leading, trailing), maxX: max(leading, trailing))
            if let last = result.last, abs(last.maxX - span.minX) < 0.5 { result[result.count - 1].maxX = span.maxX } else { result.append(span) }
        }
        return result
    }
}
