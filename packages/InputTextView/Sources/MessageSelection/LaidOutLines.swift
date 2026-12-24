import Foundation
import LoomUI
import PlatformServices

public struct LaidOutLines<Line: PlatformTextLine> {
    public let lines: [Line]
    public let origins: [CGPoint]
    public let lineHeight: CGFloat
    public let length: Int

    public init(_ lines: [Line], origins: [CGPoint], lineHeight: CGFloat, length: Int) {
        self.lines = lines
        self.origins = origins
        self.lineHeight = lineHeight
        self.length = length
    }

    public func lineIndex(_ location: CGPoint) -> Int {
        guard !lines.isEmpty else { return -1 }
        if location.y == .greatestFiniteMagnitude { return lines.count - 1 }
        if location.y == 0 { return 0 }
        let y = location.y + 5 + lineHeight / 2
        var closest = 0
        var distance = CGFloat.greatestFiniteMagnitude
        for (index, origin) in origins.enumerated() {
            if y >= origin.y && y < origin.y + lineHeight { return index }
            let d = abs(y - (origin.y + lineHeight / 2))
            if d < distance {
                distance = d
                closest = index
            }
        }
        return closest
    }

    public func hit(at point: CGPoint) -> (index: Int, line: Int, height: CGFloat)? {
        let index = lineIndex(point)
        return index == -1 ? nil : hit(at: point, inLine: index, lineX: origins[index].x)
    }

    public func hit(at point: CGPoint, inLine index: Int, lineX: CGFloat) -> (index: Int, line: Int, height: CGFloat)? {
        guard length > 0 else { return nil }
        let line = lines[index]
        let metrics = line.metrics
        let x = point.x - lineX
        guard metrics.width > x, x >= 0 else { return nil }
        let position = min(max(0, line.index(at: CGPoint(x: x, y: point.y))), length - 1)
        return (position, index, ceil(metrics.ascent + ceil(metrics.descent) + metrics.leading))
    }

    public func rect(_ range: NSRange, line index: Int, height: CGFloat) -> CGRect {
        let line = lines[index]
        let start = line.offset(at: range.location)
        let end = line.offset(at: NSMaxRange(range))
        return CGRect(x: start + origins[index].x, y: origins[index].y, width: end - start, height: height)
    }

    public func characterIndex(at point: CGPoint, inLine index: Int) -> Int {
        guard index != -1 else { return -1 }
        let line = lines[index]
        let x = point.x - origins[index].x
        guard line.width > x else { return -1 }
        let character = line.index(at: CGPoint(x: x, y: point.y))
        return character == length ? character - 1 : character
    }

    public func selectedRange(from startPoint: CGPoint, to currentPoint: CGPoint, origins: [CGPoint]? = nil) -> NSRange {
        let origins = origins ?? self.origins
        var selected = NSRange(location: NSNotFound, length: 0)
        guard currentPoint.x != -1, currentPoint.y != -1, startPoint.x != -1, startPoint.y != -1, !lines.isEmpty else { return selected }
        let first = lineIndex(startPoint)
        let current = lineIndex(currentPoint)
        let reversed = current < first
        for i in stride(from: first, through: current, by: reversed ? -1 : 1) {
            let line = lines[i]
            let lineRange = line.stringRange
            let pen = origins[i].x
            var start = line.index(at: CGPoint(x: startPoint.x - pen, y: startPoint.y))
            var end = line.index(at: CGPoint(x: currentPoint.x - pen, y: currentPoint.y))
            if first != current {
                if i != current { end = NSMaxRange(lineRange) }
                if i != first { start = lineRange.location }
                if reversed {
                    if i == first {
                        end = start
                        start = lineRange.location
                    }
                    if i == current {
                        start = end
                        end = NSMaxRange(lineRange)
                    }
                }
            }
            if start > end { swap(&start, &end) }
            if start != end, selected.location == NSNotFound || selected.location > start {
                selected.location = start
            }
            selected.length += end - start
        }
        return selected
    }

    public func selectionRects(of range: NSRange) -> [CGRect] {
        var remaining = range
        guard remaining.location != NSNotFound, !lines.isEmpty else { return [] }
        return zip(lines, origins).compactMap { line, origin in
            line.chatSelectionMetrics(range: line.stringRange, remaining: &remaining).map { metrics in
                CGRect(x: origin.x + metrics.start, y: origin.y - lineHeight + lineHeight * 0.12,
                       width: metrics.width, height: lineHeight + metrics.heightAdjustment)
            }
        }
    }

    public func frame(of range: NSRange) -> CGRect? {
        var frame: CGRect?
        for (line, origin) in zip(lines, origins) {
            guard let part = range.intersection(line.stringRange), part.length > 0 else { continue }
            let metrics = line.metrics
            let start = line.offset(at: part.location)
            let end = line.offset(at: NSMaxRange(part))
            let rect = CGRect(x: origin.x + min(start, end), y: origin.y - lineHeight + 2,
                              width: abs(end - start), height: lineHeight + ceil(metrics.descent - metrics.leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame
    }
}

extension PlatformTextLine {
    public func chatSelectionMetrics(range: NSRange, remaining: inout NSRange) -> (start: CGFloat, width: CGFloat, heightAdjustment: CGFloat)? {
        guard range.intersection(remaining) != nil else { return nil }
        let begin = remaining.location
        let length = min(NSMaxRange(range) - begin, remaining.length)
        remaining.length -= length
        remaining.location += length
        let end = min(begin + length, NSMaxRange(range))
        let metrics = self.metrics
        let startOffset = offset(at: begin)
        var endOffset = offset(at: end)
        if begin < end {
            var index = end - 1
            while endOffset == 0 && index > 0 {
                endOffset = offset(at: index)
                index -= 1
            }
        }
        return (startOffset, endOffset - startOffset, ceil(metrics.descent - metrics.leading))
    }
}
