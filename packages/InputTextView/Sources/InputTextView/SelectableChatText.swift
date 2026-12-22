import LoomUI; import PlatformServices
import InputView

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

public enum ChatTextSelectionGranularity: Equatable {
    case character
    case word
    case paragraph

    public init(clickCount: Int) {
        if clickCount >= 3 {
            self = .paragraph
        } else if clickCount == 2 {
            self = .word
        } else {
            self = .character
        }
    }

    public func unit(in value: ChatTextValue, at index: Int) -> NSRange {
        let index = min(max(0, index), value.length - 1)
        switch self {
        case .character:
            return NSMakeRange(index, 1)
        case .word:
            return value.doubleClick(at: index)
        case .paragraph:
            return value.paragraphRange(at: index)
        }
    }
}

extension SelectableChatText {
    public func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint, granularity: ChatTextSelectionGranularity, anchor: NSPoint?) -> NSRange {
        let range = drawnSelectedRange(startPoint: startPoint, currentPoint: currentPoint)
        let string = value
        guard granularity != .character, string.length > 0 else { return range }
        var lower: Int?
        var upper: Int?
        func include(_ unit: NSRange) {
            guard unit.location != NSNotFound else { return }
            lower = min(lower ?? unit.location, unit.location)
            upper = max(upper ?? NSMaxRange(unit), NSMaxRange(unit))
        }
        if range.location != NSNotFound, range.length > 0 {
            include(granularity.unit(in: string, at: range.location))
            include(granularity.unit(in: string, at: NSMaxRange(range) - 1))
        }
        if let anchor {
            let index = drawnCharacterIndex(at: anchor)
            if index >= 0, index < string.length {
                include(granularity.unit(in: string, at: index))
            }
        }
        guard let lower, let upper, upper > lower else { return range }
        return NSMakeRange(lower, min(upper, string.length) - lower)
    }
}
