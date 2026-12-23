import Foundation
import PlatformServices
import LoomCore
import LoomUI
import RichTextEditorCore

extension PlatformSystemColor { var ink: LoomColor { Platform.current.application.systemColor(self, appearance: nil).cgColor } }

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
enum TableRangeEnd: Equatable { case lower, upper }

@available(macOS 12, *)
extension DocumentCanvasSession {
    func tableHandles() -> [(rect: CGRect, kind: TableStructuralSelection)] {
        guard showsTableControls, let a = activeTable() else { return [] }
        let b = a.box.borderWidth
        let rowRange = structuralRowRange() ?? (a.row...a.row)
        let colRange = structuralColumnRange() ?? (a.col...a.col)
        var out: [(rect: CGRect, kind: TableStructuralSelection)] = []
        if let top = a.box.cellRect(row: rowRange.lowerBound, column: 0),
           let bot = a.box.cellRect(row: rowRange.upperBound, column: 0) {
            let y = top.minY - b
            out.append((CGRect(x: 1, y: y, width: 17, height: bot.maxY + b - y), .rows(rowRange)))
        }
        if let lo = a.box.cellRect(row: 0, column: colRange.lowerBound),
           let hi = a.box.cellRect(row: 0, column: colRange.upperBound) {
            let tableBottom = (a.box.cellRect(row: a.box.rowCount - 1, column: colRange.lowerBound)?.maxY ?? a.box.frame.maxY) + b
            let x = lo.minX - b
            out.append((CGRect(x: x, y: tableBottom, width: hi.maxX + b - x, height: 17), .columns(colRange)))
        }
        return out
    }

    func tableResizeKnobs() -> [(rect: CGRect, end: TableRangeEnd)] {
        guard let sel = tableSelection, let outline = tableSelectionOutlineRect() else { return [] }
        let hit: CGFloat = 44
        func box(_ center: CGPoint) -> CGRect {
            CGRect(x: center.x - hit / 2, y: center.y - hit / 2, width: hit, height: hit)
        }
        let lower = sel.kind.isColumn ? CGPoint(x: outline.minX, y: outline.midY) : CGPoint(x: outline.midX, y: outline.minY)
        let upper = sel.kind.isColumn ? CGPoint(x: outline.maxX, y: outline.midY) : CGPoint(x: outline.midX, y: outline.maxY)
        return [(box(lower), .lower), (box(upper), .upper)]
    }

    func tableResizeKnob(at point: CGPoint) -> TableRangeEnd? {
        tableResizeKnobs().first { $0.rect.contains(point) }?.end
    }

    var tableResizeKnobPaint: LoomContextPaint? { tableSelectionInk?.knobPaint }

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

    func tableSelectionOutlineRect() -> CGRect? {
        guard let sel = tableSelection, let a = activeTable(), a.box.id == sel.table else { return nil }
        let range = sel.kind.range
        let isColumn = sel.kind.isColumn
        guard let lower = a.box.cellRect(row: isColumn ? 0 : range.lowerBound, column: isColumn ? range.lowerBound : 0),
              let upper = a.box.cellRect(row: isColumn ? a.box.rowCount - 1 : range.upperBound,
                                         column: isColumn ? range.upperBound : a.box.columnCount - 1) else { return nil }
        return lower.union(upper).insetBy(dx: -a.box.borderWidth, dy: -a.box.borderWidth)
    }

    func refreshTableSelectionInk() {
        guard let selection = tableSelection, let active = activeTable(), active.box.id == selection.table,
              let outline = tableSelectionOutlineRect() else {
            tableSelectionInk = nil
            return
        }
        let ink = tableSelectionInk ?? DocumentTableSelectionInk()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isColumn = selection.kind.isColumn
            ink.prepare(outline: outline, range: selection.kind.range, isColumn: isColumn,
                        count: isColumn ? active.box.columnCount : active.box.rowCount,
                        knobCenters: tableResizeKnobs().map { CGPoint(x: $0.rect.midX, y: $0.rect.midY) },
                        radius: TableBlockBox.outerCornerRadius, size: bounds.size, accent: PlatformSystemColor.blue.ink)
        }
        tableSelectionInk = ink
    }

    var tableSelectionOutlinePaint: LoomContextPaint? { tableSelectionInk?.outlinePaint }

    func tableHandlePaint() -> LoomContextPaint? {
        let handles = tableHandles()
        guard !handles.isEmpty else { return nil }
        tableHandleInk.prepare(handles.map { .init(rect: $0.rect, active: tableSelection?.kind == $0.kind, column: $0.kind.isColumn) },
                               size: bounds.size, accent: PlatformSystemColor.blue.ink,
                               dot: PlatformSystemColor.secondaryLabel.ink, activeDot: PlatformSystemColor.textBackground.ink)
        return tableHandleInk.paint
    }

    func tableMenuFacts() -> Value? {
        guard let selection = tableSelection, let active = activeTable(), active.box.id == selection.table else { return nil }
        let range = selection.kind.range
        let table = active.box
        return .record([
            "kind": .string("table"),
            "column": .bool(selection.kind.isColumn),
            "lower": .int(range.lowerBound),
            "upper": .int(range.upperBound),
            "rows": .int(table.rowCount),
            "columns": .int(table.columnCount),
            "headers": .list((0..<table.rowCount).filter(table.isHeaderRow).map { .int($0) }),
            "bordered": .bool(table.bordered),
            "compact": .bool(table.compact),
        ])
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
