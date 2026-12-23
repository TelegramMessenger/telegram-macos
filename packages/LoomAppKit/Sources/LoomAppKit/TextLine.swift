import AppKit
import Strings

public typealias CGImage = CoreGraphics.CGImage
public typealias CGColor = CoreGraphics.CGColor
public typealias CGColorSpace = CoreGraphics.CGColorSpace
public typealias CALayer = QuartzCore.CALayer
public typealias CATransform3D = QuartzCore.CATransform3D
public typealias KeyboardKey = Strings.KeyboardKey
public typealias TextLine = CTLine
public typealias TextRun = CTRun
public typealias TextTypesetter = CTTypesetter
public typealias PlatformFont = LoomFont
public typealias PlatformResponder = NSResponder
public typealias TextAlignment = NSTextAlignment
public extension CATransform3D { static let identity = CATransform3DIdentity }
public extension CGColorSpace { static let device = CGColorSpaceCreateDeviceRGB() }

extension CTLine: @retroactive PlatformTextLine {}

public extension CTLine {
    var metrics: TextLineMetrics {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(self, &ascent, &descent, &leading)
        return TextLineMetrics(width: width, ascent: ascent, descent: descent, leading: leading)
    }
    var width: CGFloat { CTLineGetTypographicBounds(self, nil, nil, nil) }
    var inkBounds: CGRect { CTLineGetImageBounds(self, nil) }
    var glyphBounds: CGRect { CTLineGetBoundsWithOptions(self, .useGlyphPathBounds) }
    var trimmedWidth: CGFloat { width - trailingWhitespace }
    var trailingWhitespace: CGFloat { CTLineGetTrailingWhitespaceWidth(self) }
    var stringRange: NSRange { CTLineGetStringRange(self).nsRange }
    var runs: [CTRun] { CTLineGetGlyphRuns(self) as? [CTRun] ?? [] }
    var isRightToLeft: Bool { (CTLineGetGlyphRuns(self) as NSArray).firstObject.map { ($0 as! CTRun).isRightToLeft } ?? false }
    func offset(at index: Int) -> CGFloat { CTLineGetOffsetForStringIndex(self, index, nil) }
    func offsets(at index: Int) -> (primary: CGFloat, secondary: CGFloat) {
        var secondary: CGFloat = 0
        let primary = CTLineGetOffsetForStringIndex(self, index, &secondary)
        return (primary, secondary)
    }
    func index(at position: CGPoint) -> Int { CTLineGetStringIndexForPosition(self, position) }
    func penOffset(flush: CGFloat, width: CGFloat) -> CGFloat { CTLineGetPenOffsetForFlush(self, flush, width) }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = [], runMax: CGFloat = 0
        for run in runs {
            let runMin = runMax, text = run.stringRange
            runMax += run.width
            let start = max(range.location, text.location), end = min(NSMaxRange(range), NSMaxRange(text))
            guard start < end else { continue }
            let edges = run.isRightToLeft ? (runMax, runMin) : (runMin, runMax)
            let leading = start == text.location ? edges.0 : offset(at: start), trailing = end == NSMaxRange(text) ? edges.1 : offset(at: end)
            let span = (minX: min(leading, trailing), maxX: max(leading, trailing))
            if let last = result.last, abs(last.maxX - span.minX) < 0.5 { result[result.count - 1].maxX = span.maxX } else { result.append(span) }
        }
        return result
    }
    func truncated(to width: CGFloat, token: CTLine) -> CTLine? { CTLineCreateTruncatedLine(self, width, .end, token) }
}

public extension NSTextContainer {
    var lineFragments: [(frame: CGRect, text: String)] {
        guard let manager = layoutManager, let storage = manager.textStorage else { return [] }
        let string = storage.string as NSString
        var lines: [(frame: CGRect, text: String)] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: self)) { _, used, _, glyphs, _ in
            lines.append((used, string.substring(with: manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))))
        }
        return lines
    }
}

public extension CTRun {
    var stringRange: NSRange { CTRunGetStringRange(self).nsRange }
    var isRightToLeft: Bool { CTRunGetStatus(self).contains(.rightToLeft) }
    var attributes: [NSAttributedString.Key: Any] { CTRunGetAttributes(self) as? [NSAttributedString.Key: Any] ?? [:] }
    var glyphCount: Int { CTRunGetGlyphCount(self) }
    var width: CGFloat { CTRunGetTypographicBounds(self, CFRange(location: 0, length: 0), nil, nil, nil) }
    var glyphBounds: [(index: Int, bounds: CGRect)] {
        let count = glyphCount, all = CFRange(location: 0, length: count)
        guard count > 0, let font = attributes[.font] else { return [] }
        var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
        var indices = [CFIndex](repeating: 0, count: count), bounds = [CGRect](repeating: .zero, count: count)
        CTRunGetGlyphs(self, all, &glyphs)
        CTRunGetPositions(self, all, &positions)
        CTRunGetStringIndices(self, all, &indices)
        CTFontGetBoundingRectsForGlyphs(font as! CTFont, .default, &glyphs, &bounds, count)
        return zip(indices, zip(bounds, positions)).map { ($0, $1.0.offsetBy(dx: $1.1.x, dy: $1.1.y)) }
    }
}

public extension CTTypesetter {
    func lineBreak(from start: Int, width: CGFloat) -> Int { CTTypesetterSuggestLineBreak(self, start, width) }
    func clusterBreak(from start: Int, width: CGFloat) -> Int { CTTypesetterSuggestClusterBreak(self, start, width) }
    func line(_ range: NSRange) -> CTLine { CTTypesetterCreateLineWithOffset(self, CFRange(location: range.location, length: range.length), 100) }
}

public extension CTFont {
    var hasColorGlyphs: Bool { CTFontGetSymbolicTraits(self).contains(.traitColorGlyphs) }
    func scriptMetrics(of text: String, range: NSRange) -> (ascent: CGFloat, descent: CGFloat) {
        let font = CTFontCreateForString(self, text as CFString, CFRange(location: range.location, length: range.length))
        return (CTFontGetAscent(font), CTFontGetDescent(font))
    }
}

private extension CFRange {
    var nsRange: NSRange { NSRange(location: location, length: length) }
}
