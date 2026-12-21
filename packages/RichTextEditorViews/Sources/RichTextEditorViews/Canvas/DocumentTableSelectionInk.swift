import CoreGraphics
import Foundation
import LoomCore
import LoomUI

@available(macOS 12, *)
final class DocumentTableSelectionInk {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.table-selection")

    private struct Input: Equatable {
        let range: ClosedRange<Int>
        let outline: CGRect
        let isColumn: Bool
        let count: Int
        let knobCenters: [CGPoint]
        let radius: CGFloat
        let size: CGSize
        let accent: CGColor
    }

    private let outline = LoomContextInk(document: document)
    private let knobs = LoomContextInk(document: document)
    private var input: Input?

    func prepare(outline frame: CGRect, range: ClosedRange<Int>, isColumn: Bool, count: Int,
                 knobCenters: [CGPoint], radius: CGFloat, size: CGSize, accent: CGColor) {
        let next = Input(range: range, outline: frame, isColumn: isColumn, count: count,
                         knobCenters: knobCenters, radius: radius, size: size, accent: accent)
        guard next != input else { return }
        input = next
        var theme = LoomTheme.light
        theme.colors["editorTableSelection"] = accent
        let selection: Value = .record([
            "x": .double(frame.minX), "y": .double(frame.minY),
            "width": .double(frame.width), "height": .double(frame.height),
            "isColumn": .bool(isColumn), "first": .int(range.lowerBound),
            "last": .int(range.upperBound), "count": .int(count), "radius": .double(radius),
        ])
        let centers: Value = .list(knobCenters.enumerated().map { index, point in
            .record(["id": .int(index), "x": .double(point.x), "y": .double(point.y)])
        })
        outline.prepare(state: ["outline": selection], size: size, theme: theme)
        knobs.prepare(state: ["knobs": centers], size: size, theme: theme)
    }

    var outlinePaint: LoomContextPaint { .prepared(outline) }

    var knobPaint: LoomContextPaint { .prepared(knobs) }
}

@available(macOS 12, *)
final class DocumentTableHandleInk {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.table-selection")

    struct Handle: Equatable {
        let rect: CGRect
        let active: Bool
        let column: Bool
    }

    private struct Input: Equatable {
        let handles: [Handle]
        let size: CGSize
        let accent: CGColor
        let dot: CGColor
        let activeDot: CGColor
    }

    private let ink = LoomContextInk(document: document)
    private var input: Input?

    func prepare(_ handles: [Handle], size: CGSize, accent: CGColor, dot: CGColor, activeDot: CGColor) {
        let next = Input(handles: handles, size: size, accent: accent, dot: dot, activeDot: activeDot)
        guard next != input else { return }
        input = next
        var theme = LoomTheme.light
        theme.colors["editorTableSelection"] = accent
        theme.colors["editorTableHandleDot"] = dot
        theme.colors["editorTableHandleDotActive"] = activeDot
        let records: Value = .list(handles.enumerated().map { index, handle in
            .record([
                "id": .int(index), "x": .double(handle.rect.minX), "y": .double(handle.rect.minY),
                "width": .double(handle.rect.width), "height": .double(handle.rect.height),
                "active": .bool(handle.active), "column": .bool(handle.column),
            ])
        })
        ink.prepare(state: ["handles": records], size: size, theme: theme)
    }

    var paint: LoomContextPaint { .prepared(ink) }
}
