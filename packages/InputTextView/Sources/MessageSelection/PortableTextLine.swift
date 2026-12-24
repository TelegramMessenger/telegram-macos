#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import PlatformServices

public struct PortableTextLine: PlatformTextLine {
    private let line: LoomClusterLine

    public init(_ line: LoomClusterLine) {
        self.line = line
    }

    public var metrics: TextLineMetrics {
        let bounds = line.typographicBounds
        return TextLineMetrics(width: bounds.width, ascent: bounds.ascent, descent: bounds.descent, leading: bounds.leading)
    }

    public var width: CGFloat { line.typographicBounds.width }
    public var trailingWhitespace: CGFloat { line.typographicBounds.trailingWhitespace }
    public var stringRange: NSRange { line.characterRange }
    public func offset(at index: Int) -> CGFloat { line.caret(at: index).primary }
    public func index(at position: CGPoint) -> Int { line.character(at: position) }

    public func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = []
        for glyph in line.glyphs where !glyph.isToken && NSIntersectionRange(glyph.range, range).length > 0 {
            let span = (minX: glyph.x, maxX: glyph.x + glyph.advance)
            if let last = result.last, abs(last.maxX - span.minX) < 0.5 { result[result.count - 1].maxX = span.maxX } else { result.append(span) }
        }
        return result
    }
}
#endif
