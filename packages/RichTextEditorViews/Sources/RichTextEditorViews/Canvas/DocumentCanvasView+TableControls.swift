#if os(macOS)
import Foundation; import LoomCore; import LoomTelegram; import LoomUI

@available(macOS 12, *)
struct DocumentTableControls: DocumentFacts {
    static let document = RichEditorLoom.requiredDocument("rich.editor.table-selection")

    struct Table: Encodable, Equatable {
        let x: CGFloat
        let y: CGFloat
        let border: CGFloat
        let radius: CGFloat
        let columns: [CGFloat]
        let rows: [CGFloat]
    }

    struct Span: Encodable, Equatable {
        let first: Int
        let last: Int

        init(_ range: ClosedRange<Int>) {
            first = range.lowerBound
            last = range.upperBound
        }
    }

    let table: Table
    let rows: Span
    let columns: Span
    let selection: String
    let controls: Bool
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    @discardableResult
    func tableControlsPaint() -> LoomContextPaint? {
        guard let active = activeTable() else { return nil }
        let selection = tableSelection?.table == active.box.id ? tableSelection?.kind : nil
        guard showsTableControls || selection != nil else { return nil }
        let table = active.box
        let facts = DocumentTableControls(
            table: .init(x: table.contentMinX, y: table.frame.minY, border: table.borderWidth, radius: TableBlockBox.outerCornerRadius,
                         columns: table.columnWidths, rows: table.rowHeights),
            rows: .init(structuralRowRange() ?? active.row...active.row), columns: .init(structuralColumnRange() ?? active.col...active.col),
            selection: selection.map { $0.isColumn ? "columns" : "rows" } ?? "none", controls: showsTableControls)
        return tableControls.prepare(facts, size: bounds.size, theme: documentTheme)
    }

    func tableHandle(at point: CGPoint) -> TableStructuralSelection? {
        guard tableControlsPaint() != nil, let active = activeTable() else { return nil }
        if tableControls.frame(of: "handle-rows")?.contains(point) == true { return .rows(structuralRowRange() ?? active.row...active.row) }
        if tableControls.frame(of: "handle-columns")?.contains(point) == true { return .columns(structuralColumnRange() ?? active.col...active.col) }
        return nil
    }

    func tableResizeKnob(at point: CGPoint) -> TableRangeEnd? {
        guard tableSelection != nil, tableControlsPaint() != nil else { return nil }
        return [TableRangeEnd.lower, .upper].first { tableControls.frame(of: "knob-\($0.rawValue)")?.contains(point) == true }
    }
}
#endif
