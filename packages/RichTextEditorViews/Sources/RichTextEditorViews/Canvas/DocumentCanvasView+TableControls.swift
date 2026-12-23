import Colors; import Foundation; import LoomCore; import LoomTelegram; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
enum TableStructuralSelection: Equatable {
    case rows(ClosedRange<Int>)
    case columns(ClosedRange<Int>)

    var range: ClosedRange<Int> {
        switch self {
        case .rows(let range), .columns(let range): return range
        }
    }

    var isColumn: Bool {
        if case .columns = self { return true }
        return false
    }

    func withRange(_ range: ClosedRange<Int>) -> Self {
        isColumn ? .columns(range) : .rows(range)
    }

    func firstCell(in table: TableBlockBox) -> Int? {
        let start = range.lowerBound
        return table.cellTextStart(row: isColumn ? 0 : start, column: isColumn ? start : 0)
    }
}

@available(macOS 12, *)
enum TableRangeEnd: String { case lower, upper }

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
private struct TableMenuFacts: LoomEncodableRecord {
    let kind = "table"
    let column: Bool
    let lower: Int
    let upper: Int
    let rows: Int
    let columns: Int
    let headers: [Int]
    let bordered: Bool
    let compact: Bool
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

    func geometricTableHandleHit(at point: CGPoint) -> (box: TableBlockBox, kind: TableStructuralSelection)? {
        let slack: CGFloat = 8
        for t in boxes.compactMap({ $0 as? TableBlockBox }) {
            let gridBottom = t.frame.maxY - TableBlockBox.bottomSpacing
            if point.x >= 0, point.x < t.frame.minX + 4, point.y >= t.frame.minY - slack, point.y < gridBottom {
                let r = t.rowIndex(atY: min(max(point.y, t.frame.minY), gridBottom - 1))
                return (t, .rows(r...r))
            }
            if point.y >= gridBottom, point.y <= t.frame.maxY + slack,
               point.x >= t.frame.minX - slack, point.x <= t.frame.maxX + slack {
                let c = t.columnIndex(atX: point.x)
                return (t, .columns(c...c))
            }
        }
        return nil
    }

    func selectTable(_ clicked: TableStructuralSelection, in box: TableBlockBox? = nil, extending: Bool = false) {
        var selection = clicked
        if let box {
            if let position = clicked.firstCell(in: box) { anchor = position; head = position }
            if extending, let current = tableSelection, current.table == box.id,
               current.kind.isColumn == clicked.isColumn {
                let existing = current.kind.range
                let added = clicked.range
                selection = clicked.withRange(min(existing.lowerBound, added.lowerBound)...max(existing.upperBound, added.upperBound))
            }
        }
        guard let active = activeTable(), let position = selection.firstCell(in: active.box) else { return }
        anchor = position; head = position
        tableSelection = (active.box.id, selection)
        notifySelectionChanged(); needsDisplay = true
    }

    func tableStructuralSelectionRegions() -> [LeafTextRegion]? {
        guard let sel = tableSelection,
              let box = boxes.compactMap({ $0 as? TableBlockBox }).first(where: { $0.id == sel.table }) else { return nil }
        switch sel.kind {
        case .rows(let range):
            return range.filter { box.cells.indices.contains($0) }.flatMap { box.cells[$0].flatMap { $0.leafRegions() } }
        case .columns(let range):
            return box.cells.flatMap { row in range.compactMap { row.indices.contains($0) ? row[$0] : nil } }
                            .flatMap { $0.leafRegions() }
        }
    }

    func clearTableSelection() {
        guard tableSelection != nil else { return }
        tableSelection = nil
        notifySelectionChanged(); needsDisplay = true
    }

    func structuralRowRange() -> ClosedRange<Int>? {
        if let s = tableSelection, case .rows(let r) = s.kind { return r }
        return nil
    }
    func structuralColumnRange() -> ClosedRange<Int>? {
        if let s = tableSelection, case .columns(let c) = s.kind { return c }
        return nil
    }

    func tableMenuFacts() -> Value? {
        guard let selection = tableSelection, let active = activeTable(), active.box.id == selection.table else { return nil }
        let range = selection.kind.range, table = active.box
        return TableMenuFacts(column: selection.kind.isColumn, lower: range.lowerBound, upper: range.upperBound,
                              rows: table.rowCount, columns: table.columnCount, headers: (0..<table.rowCount).filter(table.isHeaderRow),
                              bordered: table.bordered, compact: table.compact).loomValue
    }

    func performTableMenuAction(_ id: String) {
        guard tableMenuFacts() != nil else { return }
        switch id {
        case "addColumnLeft": insertTableColumnLeft()
        case "addColumnRight": insertTableColumnRight()
        case "deleteColumns": deleteTableColumn()
        case "alignLeft": setTableColumnAlignment(.left)
        case "alignCenter": setTableColumnAlignment(.center)
        case "alignRight": setTableColumnAlignment(.right)
        case "addRowAbove": insertTableRowAbove()
        case "addRowBelow": insertTableRowBelow()
        case "deleteRows": deleteTableRow()
        case "borders": toggleTableBordered()
        case "compact": toggleTableCompact()
        default: return
        }
        clearTableSelection()
    }

    func extendTableSelection(end: TableRangeEnd, toward point: CGPoint) {
        guard let sel = tableSelection,
              let box = boxes.compactMap({ $0 as? TableBlockBox }).first(where: { $0.id == sel.table }) else { return }
        let range = sel.kind.range
        let isColumn = sel.kind.isColumn
        let index = isColumn ? box.columnIndex(atX: point.x) : box.rowIndex(atY: point.y)
        let lastIndex = (isColumn ? box.columnCount : box.rowCount) - 1
        let updated: ClosedRange<Int>
        switch end {
        case .lower: updated = min(max(index, 0), range.upperBound)...range.upperBound
        case .upper: updated = range.lowerBound...max(min(index, lastIndex), range.lowerBound)
        }
        tableSelection = (sel.table, sel.kind.withRange(updated))
        needsDisplay = true
    }
}
