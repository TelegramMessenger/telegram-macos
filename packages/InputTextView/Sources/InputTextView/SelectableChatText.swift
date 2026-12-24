import LoomUI; import PlatformServices
import InputView
import MessageSelection

public protocol ChatTextSelectionHolder: AnyObject {
    var selectedRange: (range: NSRange, anchor: Int) { get set }
}

public extension ChatTextSelectionHolder {
    var hasSelectText: Bool { selectedRange.range.location != NSNotFound }
}

public protocol SelectableChatText: ChatTextSelectionHolder {
    var value: ChatTextValue { get }
    var selectText: PlatformColor { get }
    var selectionHolder: ChatTextSelectionHolder { get }
    var interactions: TextViewInteractions { get }
    var mayItems: Bool { get }
    var alwaysStaticItems: Bool { get }
    var layoutSize: NSSize { get }
    var lineCount: Int { get }
    func clearSelect()
    func selectAll(at point: NSPoint)
    func selectWord(at point: NSPoint)
    func link(at point: NSPoint) -> (Any, LinkType, NSRange, NSRect)?
    func formattedDate(at point: NSPoint) -> (TextViewFormattedDateData, NSRect)?
    func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint) -> NSRange
    func drawnCharacterIndex(at point: NSPoint) -> Int
    func drawnSelectionRects(size: CGSize) -> [CGRect]
}

extension SelectableChatText {
    public var selectionHolder: ChatTextSelectionHolder { self }

    public func isSameText(as other: SelectableChatText) -> Bool {
        selectionHolder === other.selectionHolder
    }
}

extension SelectableChatText {
    public func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint, granularity: ChatTextSelectionGranularity, anchor: NSPoint?) -> NSRange {
        value.selectionUnits.extended(drawnSelectedRange(startPoint: startPoint, currentPoint: currentPoint), by: granularity) {
            anchor.map { drawnCharacterIndex(at: $0) }
        }
    }
}
