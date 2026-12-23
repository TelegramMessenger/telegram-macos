import Foundation; import InputTextView

enum ChatTextSelectionSources {
    case mixed([ChatTextSelectionSource])

    var count: Int {
        switch self {
        case let .mixed(sources): return sources.count
        }
    }

    subscript(index: Int) -> ChatTextSelectionSource {
        switch self {
        case let .mixed(sources): return sources[index]
        }
    }
}

enum ChatTextSelectionSource {
    case drawn(ChatLoomDrawnTextSelection)

    var textLayout: ChatDrawnSelectableText? {
        switch self {
        case let .drawn(text): return text.textLayout
        }
    }

    func selectionFrame(in coordinates: ChatSelectionCoordinates) -> NSRect {
        switch self {
        case let .drawn(text): return coordinates.rect(fromView: text.selectionFrame(in: coordinates.view))
        }
    }

    func convert(_ point: NSPoint, from coordinates: ChatSelectionCoordinates) -> NSPoint {
        switch self {
        case let .drawn(text): return text.convert(coordinates.point(inView: point), from: coordinates.view)
        }
    }

    func select(layout: ChatDrawnSelectableText, start: NSPoint, end: NSPoint, granularity: ChatTextSelectionGranularity = .character, anchor: NSPoint? = nil, manager: SelectManager, header: ChatSelectionCopyHeader?, stableId: AnyHashable, index: Int) {
        let range = layout.drawnSelectedRange(startPoint: start, currentPoint: end, granularity: granularity, anchor: anchor)
        switch self {
        case let .drawn(text):
            guard text.layout.isSameText(as: layout) else { return }
            text.select(range: range, start: start, end: end, manager: manager, header: header, stableId: stableId, index: index)
        }
    }
}
