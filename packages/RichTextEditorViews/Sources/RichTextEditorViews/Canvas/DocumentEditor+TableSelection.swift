import Colors; import Foundation; import LoomApp; import LoomTelegram; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
struct TableStructuralSelection: Equatable {
    let isColumn: Bool
    var range: ClosedRange<Int>

    static func rows(_ range: ClosedRange<Int>) -> Self { Self(isColumn: false, range: range) }
    static func columns(_ range: ClosedRange<Int>) -> Self { Self(isColumn: true, range: range) }

    func cells(in table: TableBlockBox) -> [[BlockStack]] {
        if isColumn {
            return table.cells.map { row in range.compactMap { row.indices.contains($0) ? row[$0] : nil } }
        }
        return range.compactMap { table.cells.indices.contains($0) ? table.cells[$0] : nil }
    }

    func firstCell(in table: TableBlockBox) -> Int? {
        let start = range.lowerBound
        return table.cellTextStart(row: isColumn ? 0 : start, column: isColumn ? start : 0)
    }
}

@available(macOS 12, *)
enum TableRangeEnd: String { case lower, upper }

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
extension DocumentEditor {
    func geometricTableHandleHit(at point: CGPoint) -> (box: TableBlockBox, kind: TableStructuralSelection)? {
        let slack: CGFloat = 8
        for case let t as TableBlockBox in boxes {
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
            if let position = clicked.firstCell(in: box) { placeCaret(position) }
            if extending, let current = tableSelection, current.table == box.id,
               current.kind.isColumn == clicked.isColumn {
                let existing = current.kind.range
                let added = clicked.range
                selection.range = min(existing.lowerBound, added.lowerBound)...max(existing.upperBound, added.upperBound)
            }
        }
        guard let active = activeTable(), let position = selection.firstCell(in: active.box) else { return }
        placeCaret(position)
        tableSelection = (active.box.id, selection)
        notifySelectionChanged()
    }

    func tableStructuralSelectionRegions() -> [LeafTextRegion]? {
        guard let sel = tableSelection,
              let box = boxes.lazy.compactMap({ $0 as? TableBlockBox }).first(where: { $0.id == sel.table }) else { return nil }
        return sel.kind.cells(in: box).joined().flatMap { $0.leafRegions() }
    }

    func clearTableSelection() {
        guard tableSelection != nil else { return }
        tableSelection = nil
        notifySelectionChanged()
    }

    func structuralRowRange() -> ClosedRange<Int>? { tableSelection?.kind.isColumn == false ? tableSelection?.kind.range : nil }
    func structuralColumnRange() -> ClosedRange<Int>? { tableSelection?.kind.isColumn == true ? tableSelection?.kind.range : nil }

    func tableMenuFacts() -> Value? {
        guard let selection = tableSelection, let active = activeTable(), active.box.id == selection.table else { return nil }
        let range = selection.kind.range, table = active.box
        return TableMenuFacts(column: selection.kind.isColumn, lower: range.lowerBound, upper: range.upperBound,
                              rows: table.rowCount, columns: table.columnCount, headers: (0..<table.rowCount).filter(table.isHeaderRow),
                              bordered: table.bordered, compact: table.compact).loomValue
    }

    func performTableMenuAction(_ id: String) {
        guard let selection = tableSelection, activeTable()?.box.id == selection.table else { return }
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
              let box = boxes.lazy.compactMap({ $0 as? TableBlockBox }).first(where: { $0.id == sel.table }) else { return }
        let range = sel.kind.range
        let isColumn = sel.kind.isColumn
        let index = isColumn ? box.columnIndex(atX: point.x) : box.rowIndex(atY: point.y)
        let lastIndex = (isColumn ? box.columnCount : box.rowCount) - 1
        switch end {
        case .lower:
            tableSelection?.kind.range = min(max(index, 0), range.upperBound)...range.upperBound
        case .upper:
            tableSelection?.kind.range = range.lowerBound...max(min(index, lastIndex), range.lowerBound)
        }
    }
}
