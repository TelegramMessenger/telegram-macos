import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func activeTable(at position: Int? = nil) -> (box: TableBlockBox, index: Int, row: Int, col: Int)? {
        let position = position ?? head
        for (i, b) in boxes.enumerated() {
            if let t = b as? TableBlockBox, let loc = t.cellLocation(containing: position) {
                return (t, i, loc.row, loc.column)
            }
        }
        return nil
    }

    func replaceTable(at index: Int, with newTable: TableBlock, caretRow: Int, caretCol: Int) {
        let newBox = TableBlockBox(table: newTable, mapper: mapper, width: effectiveWidth)
        boxes[index] = newBox
        recomputeSpans()
        let r = min(max(caretRow, 0), max(newBox.rowCount - 1, 0))
        let c = min(max(caretCol, 0), max(newBox.columnCount - 1, 0))
        if let pos = newBox.cellTextStart(row: r, column: c) { anchor = pos; head = pos }
    }

    public func toggleTableBordered() { toggleTableFlag(\.bordered) }
    public func toggleTableCompact() { toggleTableFlag(\.compact) }

    private func toggleTableFlag(_ flag: WritableKeyPath<TableBlock, Bool>) {
        guard let active = activeTable() else { return }
        editing {
            guard case .table(var table) = active.box.currentBlock() else { return }
            table[keyPath: flag].toggle()
            replaceTable(at: active.index, with: table, caretRow: active.row, caretCol: active.col)
        }
    }

    public func insertTableRowAbove() { insertTableRow(above: true) }
    public func insertTableRowBelow() { insertTableRow(above: false) }

    private func insertTableRow(above: Bool) {
        guard let active = activeTable() else { return }
        editing {
            guard case .table(let table) = active.box.currentBlock() else { return }
            let range = structuralRowRange() ?? (active.row...active.row)
            let index = above ? max(range.lowerBound, 1) : range.upperBound + 1
            replaceTable(at: active.index, with: table.insertingRow(at: index), caretRow: index, caretCol: active.col)
        }
    }

    public func deleteTableRow() {
        guard let a = activeTable() else { return }
        guard case .table(let table) = a.box.currentBlock() else { return }
        let range = structuralRowRange() ?? (a.row...a.row)
        let kept = table.rows.indices.filter { !range.contains($0) }
        editing {
            if kept.isEmpty {
                deleteTableBlock(at: a.index)
            } else {
                var rows = kept.map { table.rows[$0] }
                if !rows[0].isHeader { rows[0].cells = rows[0].cells.map { var c = $0; c.isHeader = true; return c } }
                replaceTable(at: a.index, with: TableBlock(id: table.id, columns: table.columns, rows: rows,
                                                           compact: table.compact, bordered: table.bordered),
                             caretRow: range.lowerBound, caretCol: a.col)
            }
        }
        clearTableSelection()
    }

    func deleteTableBlock(at index: Int) {
        guard removeBox(at: index) else { return }
        let target = boxes[min(index, boxes.count - 1)].textStart
        let caret = snapToRenderable(target, forward: true)
        anchor = caret; head = caret
    }

    private func defaultNewColumnWidth(_ table: TableBlock) -> Double {
        guard !table.columns.isEmpty else { return 120 }
        return table.columns.reduce(0) { $0 + $1.width } / Double(table.columns.count)
    }

    public func insertTableColumnLeft() { insertTableColumn(left: true) }
    public func insertTableColumnRight() { insertTableColumn(left: false) }

    private func insertTableColumn(left: Bool) {
        guard let active = activeTable() else { return }
        editing {
            guard case .table(let table) = active.box.currentBlock() else { return }
            let range = structuralColumnRange() ?? (active.col...active.col)
            let index = left ? range.lowerBound : range.upperBound + 1
            let updated = table.insertingColumn(at: index, width: defaultNewColumnWidth(table))
            replaceTable(at: active.index, with: updated, caretRow: active.row, caretCol: index)
        }
    }

    public func deleteTableColumn() {
        guard let a = activeTable() else { return }
        guard case .table(let table) = a.box.currentBlock() else { return }
        let structural = structuralColumnRange()
        let range = structural ?? (a.col...a.col)
        let removable = range.filter { table.columns.indices.contains($0) }.count
        let dropsTable = structural != nil && removable >= table.columnCount
        guard dropsTable || table.columnCount > removable else { return }
        editing {
            if dropsTable {
                deleteTableBlock(at: a.index)
            } else {
                replaceTable(at: a.index, with: table.removingColumns(in: range),
                             caretRow: a.row, caretCol: range.lowerBound)
            }
        }
        clearTableSelection()
    }

    private func selectedCellRanges(in box: TableBlockBox) -> (rows: ClosedRange<Int>, columns: ClosedRange<Int>)? {
        guard let lo = box.cellLocation(containing: selFrom),
              let hi = box.cellLocation(containing: selTo) else { return nil }
        return (min(lo.row, hi.row)...max(lo.row, hi.row), min(lo.column, hi.column)...max(lo.column, hi.column))
    }

    public func setTableColumnAlignment(_ alignment: TextAlignment) {
        guard let a = activeTable() else { return }
        editing {
            guard case .table(var t) = a.box.currentBlock() else { return }
            let cols = structuralColumnRange() ?? selectedCellRanges(in: a.box)?.columns ?? (a.col...a.col)
            for r in t.rows.indices {
                for c in cols where t.rows[r].cells.indices.contains(c) {
                    t.rows[r].cells[c].horizontalAlignment = alignment
                }
            }
            replaceTable(at: a.index, with: t, caretRow: a.row, caretCol: a.col)
        }
    }

    func setTableCellBackground(_ color: RGBAColor?) {
        guard let active = activeTable() else { return }
        editing {
            guard case .table(let table) = active.box.currentBlock() else { return }
            let ranges: (rows: ClosedRange<Int>, columns: ClosedRange<Int>)
            if let rows = structuralRowRange() {
                ranges = (rows, 0...max(table.columnCount - 1, 0))
            } else if let columns = structuralColumnRange() {
                ranges = (0...max(table.rowCount - 1, 0), columns)
            } else {
                ranges = selectedCellRanges(in: active.box) ?? (active.row...active.row, active.col...active.col)
            }
            let updated = table.settingCellBackground(color, rows: ranges.rows, columns: ranges.columns)
            replaceTable(at: active.index, with: updated, caretRow: active.row, caretCol: active.col)
        }
    }

    public func insertTable(rows: Int, columns: Int) {
        guard !boxes.isEmpty, !isInsideTable(head),
              let resolved = resolveBox(at: head), resolved.box is BlockBox else { return }
        editing {
            if selFrom != selTo { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
            guard let pos = resolveBox(at: head), pos.box is BlockBox else { return }
            var table = TableBlock.empty(rows: rows, columns: columns)
            table.compact = true
            let tableBox = TableBlockBox(table: table, mapper: mapper, width: effectiveWidth)
            insertBox(tableBox, in: root, at: pos.index, offset: pos.local)
            if let caret = tableBox.cellTextStart(row: 0, column: 0) { anchor = caret; head = caret }
        }
    }
}

@available(macOS 12, *)
extension TableBlock {
    func settingCellBackground(_ color: RGBAColor?, rows: ClosedRange<Int>, columns: ClosedRange<Int>) -> TableBlock {
        var t = self
        for r in rows where t.rows.indices.contains(r) {
            for c in columns where t.rows[r].cells.indices.contains(c) {
                t.rows[r].cells[c].background = color
            }
        }
        return t
    }
}
