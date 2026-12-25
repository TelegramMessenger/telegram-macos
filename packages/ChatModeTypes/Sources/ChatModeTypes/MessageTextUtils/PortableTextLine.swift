#if !canImport(CoreText)
import Foundation
import LoomCore
import PlatformServices

extension LoomClusterLine: @retroactive PlatformTextLine {}

public extension LoomClusterLine {
    var metrics: TextLineMetrics {
        TextLineMetrics(width: typographicBounds.width, ascent: typographicBounds.ascent, descent: typographicBounds.descent, leading: typographicBounds.leading)
    }
    var width: CGFloat { typographicBounds.width }
    var descent: CGFloat { typographicBounds.descent }
    var trailingWhitespace: CGFloat { typographicBounds.trailingWhitespace }
    var stringRange: NSRange { characterRange }
    var trimmedWidth: CGFloat { width - trailingWhitespace }
    var isRightToLeft: Bool { startsRightToLeft }
    var glyphBounds: CGRect { CGRect(x: 0, y: -typographicBounds.descent, width: typographicBounds.inkWidth, height: typographicBounds.ascent + typographicBounds.descent) }
    var inkBounds: CGRect { glyphBounds }
    func penOffset(flush: CGFloat, width: CGFloat) -> CGFloat { pen(flush: flush, width: width) }
    func offset(at index: Int) -> CGFloat { caret(at: index).primary }
    func offsets(at index: Int) -> (primary: CGFloat, secondary: CGFloat) {
        let caret = caret(at: index)
        return (caret.primary, caret.secondary)
    }
    func index(at position: CGPoint) -> Int { character(at: position) }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = []
        for run in directionRuns where !run.isToken {
            guard let extent = run.extent, let part = range.intersection(run.range), part.length > 0 else { continue }
            let edges = run.isRightToLeft ? (extent.maxX, extent.minX) : (extent.minX, extent.maxX)
            let leading = part.location == run.range.location ? edges.0 : offset(at: part.location)
            let trailing = NSMaxRange(part) == NSMaxRange(run.range) ? edges.1 : offset(at: NSMaxRange(part))
            let span = (minX: min(leading, trailing), maxX: max(leading, trailing))
            if let last = result.last, abs(last.maxX - span.minX) < 0.5 { result[result.count - 1].maxX = span.maxX } else { result.append(span) }
        }
        return result
    }
}
#endif
