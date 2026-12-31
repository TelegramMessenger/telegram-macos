import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func activeTable(at position: Int? = nil, scrollable: Bool = false) -> (box: TableBlockBox, index: Int, row: Int, col: Int)? {
        let position = position ?? head
        guard let index = root.lastNodeIndex(startingAtOrBefore: position), let table = boxes[index] as? TableBlockBox,
              !scrollable || table.maxScrollX > 0, let cell = table.cellLocation(containing: position) else { return nil }
        return (table, index, cell.row, cell.column)
    }

    func replaceTable(at index: Int, with newTable: TableBlock, caretRow: Int, caretCol: Int) {
        let newBox = TableBlockBox(table: newTable, mapper: mapper, width: effectiveWidth)
        boxes[index] = newBox
        recomputeSpans()
        let r = min(max(caretRow, 0), max(newBox.rowCount - 1, 0))
        let c = min(max(caretCol, 0), max(newBox.columnCount - 1, 0))
        if let pos = newBox.cellTextStart(row: r, column: c) { placeCaret(pos) }
    }

    private func editTable(_ edit: (_ table: inout TableBlock, _ caret: inout (row: Int, column: Int), _ box: TableBlockBox) -> Void) {
        guard let active = activeTable() else { return }
        editing {
            guard case .table(var table) = active.box.currentBlock() else { return }
            var caret = (row: active.row, column: active.col)
            edit(&table, &caret, active.box)
            replaceTable(at: active.index, with: table, caretRow: caret.row, caretCol: caret.column)
        }
    }

    public func toggleTableBordered() { editTable { table, _, _ in table.bordered.toggle() } }
    public func toggleTableCompact() { editTable { table, _, _ in table.compact.toggle() } }

    public func insertTableRowAbove() { insertTableRow(above: true) }
    public func insertTableRowBelow() { insertTableRow(above: false) }

    private func insertTableRow(above: Bool) {
        editTable { table, caret, _ in
            let range = structuralRowRange() ?? (caret.row...caret.row)
            caret.row = above ? max(range.lowerBound, 1) : range.upperBound + 1
            table = table.insertingRow(at: caret.row)
        }
    }

    public func deleteTableRow() { deleteTableSelection(columns: false) }
    public func deleteTableColumn() { deleteTableSelection(columns: true) }

    func deleteTableSelection(columns: Bool) {
        guard let active = activeTable(), case let .table(table) = active.box.currentBlock() else { return }
        let selection = columns ? structuralColumnRange() : structuralRowRange()
        let current = columns ? active.col : active.row
        let range = selection ?? (current...current)
        let dropsTable = (columns ? table.columns.indices : table.rows.indices).allSatisfy(range.contains)
        if columns && dropsTable && selection == nil { return }
        editing {
            if dropsTable {
                deleteTableBlock(at: active.index)
            } else if columns {
                replaceTable(at: active.index, with: table.removingColumns(in: range), caretRow: active.row, caretCol: range.lowerBound)
            } else {
                var rows = table.rows.indices.compactMap { range.contains($0) ? nil : table.rows[$0] }
                if !rows[0].isHeader { rows[0].cells = rows[0].cells.map { var c = $0; c.isHeader = true; return c } }
                let updated = TableBlock(id: table.id, columns: table.columns, rows: rows, compact: table.compact, bordered: table.bordered)
                replaceTable(at: active.index, with: updated, caretRow: range.lowerBound, caretCol: active.col)
            }
        }
        clearTableSelection()
    }

    func deleteTableBlock(at index: Int) {
        guard removeBox(at: index) else { return }
        let target = boxes[min(index, boxes.count - 1)].textStart
        placeCaret(snapToRenderable(target, forward: true))
    }

    private func defaultNewColumnWidth(_ table: TableBlock) -> Double {
        guard !table.columns.isEmpty else { return 120 }
        return table.columns.reduce(0) { $0 + $1.width } / Double(table.columns.count)
    }

    public func insertTableColumnLeft() { insertTableColumn(left: true) }
    public func insertTableColumnRight() { insertTableColumn(left: false) }

    private func insertTableColumn(left: Bool) {
        editTable { table, caret, _ in
            let range = structuralColumnRange() ?? (caret.column...caret.column)
            caret.column = left ? range.lowerBound : range.upperBound + 1
            table = table.insertingColumn(at: caret.column, width: defaultNewColumnWidth(table))
        }
    }

    private func selectedCellRanges(in box: TableBlockBox) -> (rows: ClosedRange<Int>, columns: ClosedRange<Int>)? {
        guard let lo = box.cellLocation(containing: selFrom),
              let hi = box.cellLocation(containing: selTo) else { return nil }
        return (min(lo.row, hi.row)...max(lo.row, hi.row), min(lo.column, hi.column)...max(lo.column, hi.column))
    }

    public func setTableColumnAlignment(_ alignment: TextAlignment) {
        editTable { table, caret, box in
            let columns = structuralColumnRange() ?? selectedCellRanges(in: box)?.columns ?? (caret.column...caret.column)
            table.editCells(rows: 0...max(table.rowCount - 1, 0), columns: columns) { $0.horizontalAlignment = alignment }
        }
    }

    func setTableCellBackground(_ color: RGBAColor?) {
        editTable { table, caret, box in
            let ranges: (rows: ClosedRange<Int>, columns: ClosedRange<Int>)
            if let rows = structuralRowRange() {
                ranges = (rows, 0...max(table.columnCount - 1, 0))
            } else if let columns = structuralColumnRange() {
                ranges = (0...max(table.rowCount - 1, 0), columns)
            } else {
                ranges = selectedCellRanges(in: box) ?? (caret.row...caret.row, caret.column...caret.column)
            }
            table.editCells(rows: ranges.rows, columns: ranges.columns) { $0.background = color }
        }
    }

    public func insertTable(rows: Int, columns: Int) {
        guard !boxes.isEmpty, !isInsideTable(head),
              let resolved = resolveBox(at: head), resolved.box is BlockBox else { return }
        editing(replacingSelection: true) {
            guard let pos = resolveBox(at: head), pos.box is BlockBox else { return }
            var table = TableBlock.empty(rows: rows, columns: columns)
            table.compact = true
            let tableBox = TableBlockBox(table: table, mapper: mapper, width: effectiveWidth)
            insertBox(tableBox, in: root, at: pos.index, offset: pos.local)
            if let caret = tableBox.cellTextStart(row: 0, column: 0) { placeCaret(caret) }
        }
    }
}

@available(macOS 12, *)
extension TableBlock {
    mutating func editCells(rows: ClosedRange<Int>, columns: ClosedRange<Int>, _ edit: (inout Cell) -> Void) {
        for row in rows where self.rows.indices.contains(row) {
            for column in columns where self.rows[row].cells.indices.contains(column) {
                edit(&self.rows[row].cells[column])
            }
        }
    }
}
