import Foundation
import LoomApp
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

    public func hit(at point: CGPoint) -> (index: Int, line: Int)? {
        let index = lineIndex(point)
        return index == -1 ? nil : hit(at: point, inLine: index, lineX: origins[index].x)
    }

    public func hit(at point: CGPoint, inLine index: Int, lineX: CGFloat) -> (index: Int, line: Int)? {
        guard length > 0 else { return nil }
        let line = lines[index]
        let x = point.x - lineX
        guard line.metrics.width > x, x >= 0 else { return nil }
        return (min(max(0, line.index(at: CGPoint(x: x, y: point.y))), length - 1), index)
    }

    public func rect(_ range: NSRange, line index: Int) -> CGRect {
        range.intersection(lines[index].stringRange).flatMap(frame) ?? CGRect()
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
        guard range.location != NSNotFound, range.length > 0, !lines.isEmpty else { return [] }
        return zip(lines, origins).flatMap { line, origin -> [CGRect] in
            guard let part = line.stringRange.intersection(range), part.length > 0 else { return [] }
            var cursor = NSMaxRange(part), endOffset = line.offset(at: cursor)
            while part.location < cursor && endOffset == 0 && cursor > 1 {
                cursor -= 1
                endOffset = line.offset(at: cursor)
            }
            let metrics = line.metrics, top = max(metrics.ascent, lineHeight * 0.88), spans = line.containsRightToLeft ? line.spans(of: part) : []
            return (spans.isEmpty ? [(minX: line.offset(at: part.location), maxX: endOffset)] : spans).map {
                CGRect(origin: CGPoint(x: origin.x + $0.minX, y: origin.y - top), size: CGSize(width: $0.maxX - $0.minX, height: top + metrics.descent))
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
            let x: CGFloat = origin.x + min(start, end), y: CGFloat = origin.y - lineHeight + 2, w: CGFloat = abs(end - start), h: CGFloat = lineHeight + ceil(metrics.descent - metrics.leading)
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: w, height: h))
            frame = frame.map { let lx = min($0.origin.x, x), ly = min($0.origin.y, y); return CGRect(origin: CGPoint(x: lx, y: ly), size: CGSize(width: max($0.origin.x + $0.size.width, x + w) - lx, height: max($0.origin.y + $0.size.height, y + h) - ly)) } ?? rect
        }
        return frame
    }
}
