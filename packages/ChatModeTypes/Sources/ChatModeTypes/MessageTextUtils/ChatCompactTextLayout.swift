import Foundation
import LoomCore
import LoomAppKit
import LoomUI

public enum ChatCompactTextLayout {
    public struct Decorations {
        public var strokeLinks: Bool
        public var isDomainLink: (Any, String?) -> Bool
        public var highlight: (range: NSRange, color: LoomColor)?

        public init(strokeLinks: Bool, isDomainLink: @escaping (Any, String?) -> Bool, vouchedKeys _: Set<String>, highlight: (range: NSRange, color: LoomColor)? = nil) {
            self.strokeLinks = strokeLinks
            self.isDomainLink = isDomainLink
            self.highlight = highlight
        }
    }
}

extension ChatCompactTextLayout {
    public static func highlights(_ range: NSRange, color: LoomColor, lines: [TextLine], origins: [CGPoint], lineHeight: CGFloat) -> [(rect: CGRect, color: LoomColor)] {
        var result: [(rect: CGRect, color: LoomColor)] = []
        for (line, origin) in zip(lines, origins) {
            let found = spans(line, range: range)
            guard !found.isEmpty else { continue }
            let metrics = line.metrics
            for span in found {
                let rect = CGRect(x: origin.x + span.minX, y: origin.y - lineHeight + lineHeight * 0.12, width: span.maxX - span.minX, height: lineHeight + ceil(metrics.descent - metrics.leading))
                result.append((rect, color))
            }
        }
        return result
    }

    public static func spans(_ line: TextLine, range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = []
        var runStart: CGFloat = 0
        for run in line.runs {
            let runMin = runStart
            let runMax = runStart + run.width
            runStart = runMax
            let cf = run.stringRange
            let start = max(range.location, cf.location)
            let end = min(range.location + range.length, cf.location + cf.length)
            guard start < end else { continue }
            let rightToLeft = run.isRightToLeft
            let leading = start == cf.location ? (rightToLeft ? runMax : runMin) : line.offset(at: start)
            let trailing = end == cf.location + cf.length ? (rightToLeft ? runMin : runMax) : line.offset(at: end)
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
