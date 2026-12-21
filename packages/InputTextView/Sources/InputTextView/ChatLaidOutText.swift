import Cocoa
import CoreText
import InlineStickerLayer
import LoomAppKit; import FoundationUtils
import InputView

public protocol ChatLaidOutText: SelectableChatText {
    var drawnLines: [CTLine] { get }
    var drawnOrigins: [CGPoint] { get }
    var drawnLineHeight: CGFloat { get }
}

extension TelegramTextLayout.Selection: ChatTextSelectionHolder {}

extension TelegramTextLayout: ChatLaidOutText {
    public var selectionHolder: ChatTextSelectionHolder { selection }
    public var selectedRange: (range: NSRange, anchor: Int) {
        get { selection.selectedRange }
        set { selection.selectedRange = newValue }
    }
    public var layoutSize: NSSize { size }
    public var lastInk: NSColor? { value.color(at: value.length - 1) }
    public var drawnLines: [CTLine] { lines.map(\.line) }
    public var drawnLineHeight: CGFloat { shape.lineHeight }
    public var lineCount: Int { lines.count }
    public var lastLineMaxX: CGFloat { lines.last?.frame.maxX ?? 0 }
    public func rects(of range: NSRange) -> [CGRect] { shape.textRects(for: range).map(\.rect) }
}

extension ChatLaidOutText {
    public var lineCount: Int { drawnLines.count }

    func lineIndex(_ location: NSPoint) -> Int {
        guard !drawnLines.isEmpty else { return -1 }
        if location.y == .greatestFiniteMagnitude { return drawnLines.count - 1 }
        if location.y == 0 { return 0 }
        let height = drawnLineHeight
        let y = location.y + 5 + height / 2
        var closest = 0
        var distance = CGFloat.greatestFiniteMagnitude
        for (index, origin) in drawnOrigins.enumerated() {
            if y >= origin.y && y < origin.y + height { return index }
            let d = abs(y - (origin.y + height / 2))
            if d < distance {
                distance = d
                closest = index
            }
        }
        return closest
    }

    private func hit(at point: NSPoint) -> (index: Int, line: Int, height: CGFloat)? {
        let index = lineIndex(point)
        return index == -1 ? nil : hit(at: point, inLine: index, lineX: drawnOrigins[index].x)
    }

    func hit(at point: NSPoint, inLine index: Int, lineX: CGFloat) -> (index: Int, line: Int, height: CGFloat)? {
        let length = value.length
        guard length > 0 else { return nil }
        let line = drawnLines[index]
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let x = point.x - lineX
        guard width > x, x >= 0 else { return nil }
        let pos = min(max(0, CTLineGetStringIndexForPosition(line, NSPoint(x: x, y: point.y))), length - 1)
        return (pos, index, ceil(ascent + ceil(descent) + leading))
    }

    func rect(_ range: NSRange, line index: Int, height: CGFloat) -> NSRect {
        let line = drawnLines[index]
        let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
        let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
        return NSMakeRect(start + drawnOrigins[index].x, drawnOrigins[index].y, end - start, height)
    }

    public func link(at point: NSPoint) -> (Any, LinkType, NSRange, NSRect)? {
        guard let hit = hit(at: point), let link = value.link(at: hit.index) else { return nil }
        let type = interactions.makeLinkType((link.value, value.substring(link.range) ?? ""))
        return (link.value, type, link.range, rect(link.range, line: hit.line, height: hit.height))
    }

    public func formattedDate(at point: NSPoint) -> (TextViewFormattedDateData, NSRect)? {
        let index = lineIndex(point)
        guard index != -1 else { return nil }
        let paragraph = self as? TelegramTextLayout
        let x = paragraph.map { ($0.size.width - $0.lines[index].frame.width) * $0.lines[index].flush } ?? drawnOrigins[index].x
        guard let hit = hit(at: point, inLine: index, lineX: x), let date = value.formattedDate(at: hit.index) else { return nil }
        return (date.data, rect(date.range, line: index, height: hit.height).offsetBy(dx: paragraph == nil ? 0 : -drawnOrigins[index].x, dy: 0))
    }

    public func clearSelect() {
        selectedRange.range = NSMakeRange(NSNotFound, 0)
    }

    public func selectAll(at point: NSPoint) {
        let index = drawnCharacterIndex(at: point)
        guard index != -1 else { return }
        selectedRange = (value.paragraphRange(at: index), 0)
    }

    public func selectWord(at point: NSPoint) {
        let index = drawnCharacterIndex(at: point)
        guard index != -1 else { return }
        selectedRange = (value.wordRange(at: index) ?? NSRange(location: NSNotFound, length: 0), 0)
    }

    public func drawnCharacterIndex(at point: NSPoint) -> Int {
        let index = lineIndex(point)
        if let paragraph = self as? TelegramTextLayout, index >= 0, paragraph.lines[index].flush == 1, point.x < floor(drawnOrigins[index].x) { return -1 }
        return characterIndex(at: point, inLine: index)
    }

    func characterIndex(at point: NSPoint, inLine index: Int) -> Int {
        guard index != -1 else { return -1 }
        let line = drawnLines[index]
        let x = point.x - drawnOrigins[index].x
        guard CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) > x else { return -1 }
        let charIndex = CTLineGetStringIndexForPosition(line, NSPoint(x: x, y: point.y))
        return charIndex == value.length ? charIndex - 1 : charIndex
    }

    public func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint) -> NSRange {
        var origins = drawnOrigins
        if let paragraph = self as? TelegramTextLayout, let cutout = paragraph.cutouts.topTrailing {
            for (index, line) in paragraph.lines.enumerated() where line.flush == 1 && line.frame.maxY <= cutout.height {
                origins[index].x += cutout.width
            }
        }
        return selectedRange(from: startPoint, to: currentPoint, lineOrigins: origins)
    }

    func selectedRange(from startPoint: NSPoint, to currentPoint: NSPoint, lineOrigins: [CGPoint]) -> NSRange {
        var selected = NSMakeRange(NSNotFound, 0)
        guard currentPoint.x != -1, currentPoint.y != -1, startPoint.x != -1, startPoint.y != -1, !drawnLines.isEmpty else { return selected }
        let first = lineIndex(startPoint)
        let current = lineIndex(currentPoint)
        let dif = abs(first - current)
        let reversed = current < first
        var i = first
        while reversed ? i >= current : i <= current {
            let line = drawnLines[i]
            let lineRange = CTLineGetStringRange(line)
            let pen = lineOrigins[i].x
            var startIndex = CTLineGetStringIndexForPosition(line, startPoint.offsetBy(dx: -pen, dy: 0))
            var endIndex = CTLineGetStringIndexForPosition(line, currentPoint.offsetBy(dx: -pen, dy: 0))
            if dif > 0 {
                if i != current { endIndex = lineRange.length + lineRange.location }
                if i != first { startIndex = lineRange.location }
                if reversed {
                    if i == first {
                        endIndex = startIndex
                        startIndex = lineRange.location
                    }
                    if i == current {
                        startIndex = endIndex
                        endIndex = lineRange.length + lineRange.location
                    }
                }
            }
            if startIndex > endIndex { swap(&startIndex, &endIndex) }
            if abs(startIndex - endIndex) > 0 && (selected.location == NSNotFound || selected.location > startIndex) {
                selected.location = startIndex
            }
            selected.length += endIndex - startIndex
            i += reversed ? -1 : 1
        }
        return selected
    }

    public func drawnSelectionRects(size: CGSize) -> [CGRect] {
        var less = selectedRange.range
        guard less.location != NSNotFound, !drawnLines.isEmpty else { return [] }
        var rects: [CGRect] = []
        let height = drawnLineHeight
        for (index, line) in drawnLines.enumerated() {
            guard let metrics = line.chatSelectionMetrics(range: line.chatStringRange, remaining: &less) else { continue }
            let origin = drawnOrigins[index]
            rects.append(CGRect(x: origin.x + metrics.start, y: origin.y - height + height * 0.12,
                                width: metrics.width, height: height + metrics.heightAdjustment))
        }
        return rects
    }
}

extension CTLine {
    public var chatStringRange: NSRange {
        let range = CTLineGetStringRange(self)
        return NSRange(location: range.location, length: range.length)
    }

    public func chatSelectionMetrics(range: NSRange, remaining: inout NSRange) -> (start: CGFloat, width: CGFloat, heightAdjustment: CGFloat)? {
        guard range.intersection(remaining) != nil else { return nil }
        let begin = remaining.location
        let length = min(NSMaxRange(range) - begin, remaining.length)
        remaining.length -= length
        remaining.location += length
        let end = min(begin + length, NSMaxRange(range))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(self, &ascent, &descent, &leading)
        let startOffset = CTLineGetOffsetForStringIndex(self, begin, nil)
        var endOffset = CTLineGetOffsetForStringIndex(self, end, nil)
        if begin < end {
            var index = end - 1
            while endOffset == 0 && index > 0 {
                endOffset = CTLineGetOffsetForStringIndex(self, index, nil)
                index -= 1
            }
        }
        return (startOffset, endOffset - startOffset, ceil(descent - leading))
    }
}
