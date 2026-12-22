import Foundation
import CoreText
import LoomUI

public enum ChatCompactTextLayout {
    public struct Decorations {
        public var strokeLinks: Bool
        public var isDomainLink: (Any, String?) -> Bool
        public var highlight: (range: NSRange, color: CGColor)?

        public init(strokeLinks: Bool, isDomainLink: @escaping (Any, String?) -> Bool, vouchedKeys _: Set<String>, highlight: (range: NSRange, color: CGColor)? = nil) {
            self.strokeLinks = strokeLinks
            self.isDomainLink = isDomainLink
            self.highlight = highlight
        }
    }
}

extension ChatCompactTextLayout {
    public static func highlights(_ range: NSRange, color: CGColor, lines: [CTLine], origins: [CGPoint], lineHeight: CGFloat) -> [(rect: CGRect, color: CGColor)] {
        var result: [(rect: CGRect, color: CGColor)] = []
        for (line, origin) in zip(lines, origins) {
            let found = spans(line, range: range)
            guard !found.isEmpty else { continue }
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            for span in found {
                let rect = CGRect(x: origin.x + span.minX, y: origin.y - lineHeight + lineHeight * 0.12, width: span.maxX - span.minX, height: lineHeight + ceil(descent - leading))
                result.append((rect, color))
            }
        }
        return result
    }

    public static func spans(_ line: CTLine, range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = []
        var runStart: CGFloat = 0
        for run in line.chatGlyphRuns {
            let runMin = runStart
            let runMax = runStart + CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
            runStart = runMax
            let cf = CTRunGetStringRange(run)
            let start = max(range.location, cf.location)
            let end = min(range.location + range.length, cf.location + cf.length)
            guard start < end else { continue }
            let rightToLeft = CTRunGetStatus(run).contains(.rightToLeft)
            let leading = start == cf.location ? (rightToLeft ? runMax : runMin) : CTLineGetOffsetForStringIndex(line, start, nil)
            let trailing = end == cf.location + cf.length ? (rightToLeft ? runMin : runMax) : CTLineGetOffsetForStringIndex(line, end, nil)
            let span = (minX: min(leading, trailing), maxX: max(leading, trailing))
            if let last = result.last, abs(last.maxX - span.minX) < 0.5 {
                result[result.count - 1].maxX = span.maxX
            } else {
                result.append(span)
            }
        }
        return result
    }
}

extension CTLine {
    @inline(__always)
    public var chatGlyphRuns: [CTRun] {
        CTLineGetGlyphRuns(self) as! [CTRun]
    }

    @inline(__always)
    public var chatFirstRunIsRTL: Bool {
        guard let first = (CTLineGetGlyphRuns(self) as NSArray).firstObject else { return false }
        return CTRunGetStatus(first as! CTRun).contains(.rightToLeft)
    }

    @inline(__always)
    public var chatRawTrimmedWidth: Double {
        CTLineGetTypographicBounds(self, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(self)
    }

    @inline(__always)
    public var chatTrimmedWidth: CGFloat {
        ceil(CGFloat(chatRawTrimmedWidth))
    }
}
