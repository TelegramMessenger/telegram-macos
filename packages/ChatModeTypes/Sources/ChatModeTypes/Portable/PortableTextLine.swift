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
        spans(of: range, in: directionRuns.compactMap { run in
            guard !run.isToken, let extent = run.extent else { return nil }
            return TextLineRun(range: run.range, minX: extent.minX, maxX: extent.maxX, isRightToLeft: run.isRightToLeft)
        })
    }
}
