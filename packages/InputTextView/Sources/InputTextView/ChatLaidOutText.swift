import Foundation
import InlineStickerLayer
import LoomUI; import PlatformServices; import FoundationUtils
import InputView
@_exported import MessageSelection

public protocol ChatLaidOutText: SelectableChatText {
    associatedtype DrawnLine: PlatformTextLine
    var drawnLines: [DrawnLine] { get }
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
    public var lastInk: PlatformColor? { value.color(at: value.length - 1) }
    public var drawnLines: [some PlatformTextLine] { lines.map(\.line) }
    public var drawnLineHeight: CGFloat { shape.lineHeight }
    public var lineCount: Int { lines.count }
    public var lastLineMaxX: CGFloat { lines.last?.frame.maxX ?? 0 }
    public func rects(of range: NSRange) -> [CGRect] { shape.textRects(for: range).map(\.rect) }
}

extension ChatLaidOutText {
    public var lineCount: Int { drawnLines.count }

    private var laidOut: LaidOutLines<DrawnLine> {
        LaidOutLines(drawnLines, origins: drawnOrigins, lineHeight: drawnLineHeight, length: value.length)
    }

    public func link(at point: NSPoint) -> (Any, LinkType, NSRange, NSRect)? {
        let laidOut = laidOut
        guard let hit = laidOut.hit(at: point), let link = value.link(at: hit.index) else { return nil }
        let type = interactions.makeLinkType((link.value, value.substring(link.range) ?? ""))
        return (link.value, type, link.range, laidOut.rect(link.range, line: hit.line, height: hit.height))
    }

    public func formattedDate(at point: NSPoint) -> (TextViewFormattedDateData, NSRect)? {
        let laidOut = laidOut
        let index = laidOut.lineIndex(point)
        guard index != -1 else { return nil }
        let paragraph = self as? TelegramTextLayout
        let x = paragraph.map { ($0.size.width - $0.lines[index].frame.width) * $0.lines[index].flush } ?? laidOut.origins[index].x
        guard let hit = laidOut.hit(at: point, inLine: index, lineX: x), let date = value.formattedDate(at: hit.index) else { return nil }
        return (date.data, laidOut.rect(date.range, line: index, height: hit.height).offsetBy(dx: paragraph == nil ? 0 : -laidOut.origins[index].x, dy: 0))
    }

    public func clearSelect() {
        selectedRange.range = NSMakeRange(NSNotFound, 0)
    }

    public func selectAll(at point: NSPoint) {
        let index = drawnCharacterIndex(at: point)
        guard index != -1 else { return }
        selectedRange = (value.selectionUnits.paragraphRange(at: index), 0)
    }

    public func selectWord(at point: NSPoint) {
        let index = drawnCharacterIndex(at: point)
        guard index != -1 else { return }
        selectedRange = (value.selectionUnits.wordRange(at: index), 0)
    }

    public func drawnCharacterIndex(at point: NSPoint) -> Int {
        let laidOut = laidOut
        let index = laidOut.lineIndex(point)
        if let paragraph = self as? TelegramTextLayout, index >= 0, paragraph.lines[index].flush == 1, point.x < floor(laidOut.origins[index].x) { return -1 }
        return laidOut.characterIndex(at: point, inLine: index)
    }

    public func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint) -> NSRange {
        let laidOut = laidOut
        var origins = laidOut.origins
        if let paragraph = self as? TelegramTextLayout, let cutout = paragraph.cutouts.topTrailing {
            for (index, line) in paragraph.lines.enumerated() where line.flush == 1 && line.frame.maxY <= cutout.height {
                origins[index].x += cutout.width
            }
        }
        return laidOut.selectedRange(from: startPoint, to: currentPoint, origins: origins)
    }

    public func drawnSelectionRects(size: CGSize) -> [CGRect] {
        laidOut.selectionRects(of: selectedRange.range)
    }
}
