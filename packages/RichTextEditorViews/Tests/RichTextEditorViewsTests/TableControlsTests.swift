#if canImport(UIKit)
import XCTest
import UIKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class TableControlsTests: XCTestCase {
    func cell(_ id: String, _ t: String) -> Cell {
        Cell(id: BlockID(id), blocks: [.paragraph(ParagraphBlock(id: BlockID(id+"p"), runs: [TextRun(text: t)]))])
    }
    /// 3-col × 2-row table (row 0 header) preceded by a paragraph, laid out at 390pt.
    func canvasWithTable() -> DocumentCanvasView {
        let v = DocumentCanvasView()
        v.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("intro"), runs: [TextRun(text: "Intro")])),
            .table(TableBlock(id: BlockID("t"),
                columns: [ColumnSpec(width: 120), ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("a","Name"), cell("b","Mass"), cell("c","Dist")]),
                       Row(id: BlockID("r1"), cells: [cell("d","Sgr"), cell("e","4.3M"), cell("f","26kly")])])),
        ], width: 390)
        v.frame = CGRect(x: 0, y: 0, width: 390, height: 600); v.layoutIfNeeded()
        return v
    }
    func table(_ v: DocumentCanvasView) -> TableBlockBox { v.boxes[1] as! TableBlockBox }

    func test_handles_forCaretRowAndColumn() {
        let v = canvasWithTable()
        let t = table(v)
        v.anchor = t.cellTextStart(row: 1, column: 1)!; v.head = v.anchor
        let handles = v.tableHandles()
        XCTAssertEqual(handles.count, 2)
        let kinds = handles.map(\.kind)
        XCTAssertTrue(kinds.contains(.rows(1...1)))
        XCTAssertTrue(kinds.contains(.columns(1...1)))
        let rowH = handles.first { $0.kind == .rows(1...1) }!.rect
        XCTAssertLessThan(rowH.minX, CanvasMetrics.pageMargin)   // row handle anchored in the left gutter
    }

    func test_handles_emptyWhenCaretNotInTable() {
        let v = canvasWithTable()
        v.anchor = 0; v.head = 0
        XCTAssertTrue(v.tableHandles().isEmpty)
    }

    func test_columnHandle_staysWithinTableFrame_soTrailingTableHandleIsntClipped() {
        let v = canvasWithTable()   // [paragraph, table] — the table is the LAST block
        let t = table(v)
        v.anchor = t.cellTextStart(row: 1, column: 1)!; v.head = v.anchor
        let colHandle = v.tableHandles().first { if case .columns = $0.kind { return true }; return false }!.rect
        // The table reserves space below its grid, so the ••• column handle's dots fall inside the
        // table's own frame. For a trailing table the canvas height == the table's bottom, so if the
        // handle sat below that frame it would be clipped off-screen and untappable.
        XCTAssertLessThanOrEqual(colHandle.midY, t.frame.maxY)
    }

    func test_selectColumn_setsStateAndLandsCaret() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(2)
        XCTAssertEqual(v.tableSelection?.kind, .columns(2...2))
        XCTAssertEqual(v.tableSelection?.table, BlockID("t"))
        XCTAssertEqual(v.head, t.cellTextStart(row: 0, column: 2))
    }

    func test_selectRow_setsStateAndLandsCaret() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 2)!; v.anchor = v.head   // caret in the table
        v.selectTableRow(1)
        XCTAssertEqual(v.tableSelection?.kind, .rows(1...1))
        XCTAssertEqual(v.tableSelection?.table, BlockID("t"))
        XCTAssertEqual(v.head, t.cellTextStart(row: 1, column: 0))        // lands in (1, 0)
    }

    func test_selectColumn_thenDelete_removesThatColumn() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        v.deleteTableColumn()
        guard case .table(let tb) = v.boxes[1].currentBlock() else { return XCTFail() }
        XCTAssertEqual(tb.columnCount, 2)
        XCTAssertEqual(tb.rows[0].cells.map { ($0.blocks.first.flatMap { if case .paragraph(let p) = $0 { return p.runs.first?.text } else { return nil } }) ?? "" },
                       ["Name", "Dist"])
    }

    func test_clear_resetsSelection() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableRow(1)
        XCTAssertNotNil(v.tableSelection)
        v.clearTableSelection()
        XCTAssertNil(v.tableSelection)
    }

    func test_caretHidden_whileStructurallySelected() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head   // caret in the table
        v.selectTableColumn(0)
        XCTAssertEqual(v.caretRect(for: DocumentTextPosition(v.head)), .zero)   // no caret while selected
        v.clearTableSelection()
        XCTAssertNotEqual(v.caretRect(for: DocumentTextPosition(v.head)), .zero) // caret returns
    }

    // MARK: - structuralMenu tests (Task 3)

    func actionTitles(_ menu: UIMenu?) -> [String] {
        guard let menu else { return [] }
        return menu.children.flatMap { el -> [String] in
            if let a = el as? UIAction { return [a.title] }
            if let m = el as? UIMenu { return actionTitles(m) }
            return []
        }
    }

    func test_columnMenu_hasAddDeleteAlign() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        let titles = actionTitles(v.structuralMenu())
        XCTAssertEqual(titles.filter { $0.hasPrefix("Add Column") }.count, 2)
        XCTAssertTrue(titles.contains("Delete Column"))
        XCTAssertTrue(titles.contains("Left") && titles.contains("Center") && titles.contains("Right"))
    }

    func test_rowMenu_headerOmitsDeleteAndAddAbove() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableRow(0)                       // header row
        let titles = actionTitles(v.structuralMenu())
        XCTAssertFalse(titles.contains("Delete Row"))
        XCTAssertFalse(titles.contains("Add Row Above"))
        XCTAssertTrue(titles.contains("Add Row Below"))
    }

    func test_rowMenu_bodyHasAllRowActions() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableRow(1)
        let titles = actionTitles(v.structuralMenu())
        XCTAssertTrue(titles.contains("Add Row Above") && titles.contains("Add Row Below") && titles.contains("Delete Row"))
    }

    func test_columnMenu_singleColumnOmitsDelete() {
        let v = DocumentCanvasView()
        v.setBlocks([.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 200)],
            rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("a","Only")]),
                   Row(id: BlockID("r1"), cells: [cell("b","x")])]))], width: 390)
        v.frame = CGRect(x: 0, y: 0, width: 390, height: 400); v.layoutIfNeeded()
        let t = v.boxes[0] as! TableBlockBox
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(0)
        XCTAssertFalse(actionTitles(v.structuralMenu()).contains("Delete Column"))
    }

    // MARK: - Tap handle tests (Task 4)

    func test_tapColumnHandle_selectsColumn() {
        let v = canvasWithTable()
        let t = table(v)
        v.anchor = t.cellTextStart(row: 1, column: 2)!; v.head = v.anchor   // caret in (1,2) → handles for row1/col2
        let colHandle = v.tableHandles().first { $0.kind == .columns(2...2) }!.rect
        v.performSingleTap(at: CGPoint(x: colHandle.midX, y: colHandle.midY))
        XCTAssertEqual(v.tableSelection?.kind, .columns(2...2))
    }

    func test_tapRowHandle_selectsRow() {
        let v = canvasWithTable()
        let t = table(v)
        v.anchor = t.cellTextStart(row: 1, column: 0)!; v.head = v.anchor
        let rowHandle = v.tableHandles().first { $0.kind == .rows(1...1) }!.rect
        v.performSingleTap(at: CGPoint(x: rowHandle.midX, y: rowHandle.midY))
        XCTAssertEqual(v.tableSelection?.kind, .rows(1...1))
    }

    // MARK: - Draw helpers (Task 5)

    func test_selectionOutlineRect_wrapsColumn() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        let rect = v.tableSelectionOutlineRect()!
        let top = t.cellRect(row: 0, column: 1)!, bot = t.cellRect(row: 1, column: 1)!
        XCTAssertEqual(rect.minY, top.minY - TableBlockBox.border, accuracy: 0.5)   // flush with the table border
        XCTAssertEqual(rect.maxY, bot.maxY + TableBlockBox.border, accuracy: 0.5)
        XCTAssertEqual(rect.midX, top.midX, accuracy: 0.5)
    }

    func test_selectionOutlineRect_nilWhenNoSelection() {
        let v = canvasWithTable()
        XCTAssertNil(v.tableSelectionOutlineRect())
    }

    func test_tableControls_renderNonBlank() {
        let v = canvasWithTable()
        let t = table(v)
        v.anchor = t.cellTextStart(row: 1, column: 1)!; v.head = v.anchor
        v.selectTableColumn(1)
        let img = UIGraphicsImageRenderer(bounds: v.bounds).image { _ in v.drawHierarchy(in: v.bounds, afterScreenUpdates: true) }
        XCTAssertNotNil(img.cgImage)
    }

    func test_setCaret_clearsStructuralSelection() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        XCTAssertNotNil(v.tableSelection)
        v.setCaret(global: v.boxes[0].textStart)   // move the caret into the intro paragraph
        XCTAssertNil(v.tableSelection)
    }

    func test_insertText_clearsStructuralSelection() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        v.insertText("x")
        XCTAssertNil(v.tableSelection)
    }

    func test_tapOutsideTable_clearsStructuralSelection() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        XCTAssertNotNil(v.tableSelection)
        // tap in the intro paragraph (top of the canvas, well above the table)
        v.performSingleTap(at: CGPoint(x: 100, y: v.boxes[0].frame.midY))
        XCTAssertNil(v.tableSelection)
    }

    func test_arrowKeyCaretMove_clearsStructuralSelection() {
        let v = canvasWithTable()
        let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableColumn(1)
        XCTAssertNotNil(v.tableSelection)
        // simulate a system caret commit (e.g. arrow key) via the UITextInput selectedTextRange setter
        let pos = v.head + 1
        v.selectedTextRange = DocumentTextRange(DocumentTextPosition(pos), DocumentTextPosition(pos))
        XCTAssertNil(v.tableSelection)
        XCTAssertNotEqual(v.caretRect(for: DocumentTextPosition(v.head)), .zero)  // caret visible again
    }

    func test_tapSelectedHandle_opensMenu() {
        let v = canvasWithTable()
        let t = table(v)
        v.anchor = t.cellTextStart(row: 1, column: 1)!; v.head = v.anchor
        let h = v.tableHandles().first { $0.kind == .columns(1...1) }!.rect
        let p = CGPoint(x: h.midX, y: h.midY)
        XCTAssertEqual(v.tableHandleTap(at: p), .select(.columns(1...1)))   // not selected → first tap selects
        v.performSingleTap(at: p)
        XCTAssertEqual(v.tableSelection?.kind, .columns(1...1))
        XCTAssertEqual(v.tableHandleTap(at: p), .menu)                 // already selected → next tap opens the menu
    }

    // MARK: - point → row/column index (Task 3)

    func test_rowIndex_mapsYToRow() {
        let t = table(canvasWithTable())
        for r in 0..<t.rowCount {
            let mid = t.cellRect(row: r, column: 0)!.midY
            XCTAssertEqual(t.rowIndex(atY: mid), r)
        }
    }

    func test_columnIndex_mapsXToColumn() {
        let t = table(canvasWithTable())
        for c in 0..<t.columnCount {
            let mid = t.cellRect(row: 0, column: c)!.midX
            XCTAssertEqual(t.columnIndex(atX: mid), c)
        }
    }

    func test_rowIndex_clampsAboveAndBelow() {
        let t = table(canvasWithTable())
        XCTAssertEqual(t.rowIndex(atY: -9999), 0)
        XCTAssertEqual(t.rowIndex(atY: 9999), t.rowCount - 1)
    }

    func test_columnIndex_clampsLeftAndRight() {
        let t = table(canvasWithTable())
        XCTAssertEqual(t.columnIndex(atX: -9999), 0)
        XCTAssertEqual(t.columnIndex(atX: 9999), t.columnCount - 1)
    }

    func test_rowIndex_borderResolvesToRowAbove() {
        let t = table(canvasWithTable())
        let r0 = t.cellRect(row: 0, column: 0)!
        XCTAssertEqual(t.rowIndex(atY: r0.maxY), 0)                              // on the border → row above
        XCTAssertEqual(t.rowIndex(atY: r0.maxY + TableBlockBox.border / 2), 1)   // lower half → row below
    }

    // MARK: Selection-outline corners follow the table's outer corners (Task 6d follow-up)

    func test_outlineCorners_firstColumn_roundsTopLeftOnly() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumn(0)
        // column handle is at the bottom → bottom corners square; only the top-left table corner rounds
        let c = v.tableSelectionOutlineCorners()
        XCTAssertTrue(c.contains(.topLeft))
        XCTAssertFalse(c.contains(.bottomLeft) || c.contains(.topRight) || c.contains(.bottomRight))
    }
    func test_outlineCorners_middleColumn_square() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 1)!; v.anchor = v.head
        v.selectTableColumn(1)                                   // 3-column table → col 1 is interior
        XCTAssertTrue(v.tableSelectionOutlineCorners().isEmpty)
    }
    func test_outlineCorners_lastColumn_roundsTopRightOnly() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 2)!; v.anchor = v.head
        v.selectTableColumn(2)
        let c = v.tableSelectionOutlineCorners()
        XCTAssertTrue(c.contains(.topRight))
        XCTAssertFalse(c.contains(.bottomRight) || c.contains(.topLeft) || c.contains(.bottomLeft))
    }
    func test_outlineCorners_headerRow_roundsTopRightOnly() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableRow(0)                                      // header (first) row
        // row handle is at the left → left corners square; only the top-right table corner rounds
        let c = v.tableSelectionOutlineCorners()
        XCTAssertTrue(c.contains(.topRight))
        XCTAssertFalse(c.contains(.topLeft) || c.contains(.bottomLeft) || c.contains(.bottomRight))
    }
    func test_outlineCorners_lastRow_roundsBottomRightOnly() {
        let v = canvasWithTable(); let t = table(v)
        let last = t.rowCount - 1
        v.head = t.cellTextStart(row: last, column: 0)!; v.anchor = v.head
        v.selectTableRow(last)
        let c = v.tableSelectionOutlineCorners()
        XCTAssertTrue(c.contains(.bottomRight))
        XCTAssertFalse(c.contains(.bottomLeft) || c.contains(.topLeft) || c.contains(.topRight))
    }

    // MARK: - resize knobs (Task 4)

    func test_resizeKnobs_emptyWhenNoStructuralSelection() {
        XCTAssertTrue(canvasWithTable().tableResizeKnobs().isEmpty)
    }

    func test_resizeKnobs_columnSelection_atLeftAndRightEdges() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 1)!; v.anchor = v.head
        v.selectTableColumn(1)
        let knobs = v.tableResizeKnobs()
        XCTAssertEqual(knobs.count, 2)
        let outline = v.tableSelectionOutlineRect()!
        let lower = knobs.first { $0.end == .lower }!.rect
        let upper = knobs.first { $0.end == .upper }!.rect
        XCTAssertEqual(lower.midX, outline.minX, accuracy: 0.5)   // left edge
        XCTAssertEqual(upper.midX, outline.maxX, accuracy: 0.5)   // right edge
        XCTAssertEqual(lower.midY, outline.midY, accuracy: 0.5)
    }

    func test_resizeKnobs_rowSelection_atTopAndBottomEdges() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 1, column: 0)!; v.anchor = v.head
        v.selectTableRow(1)
        let knobs = v.tableResizeKnobs()
        let outline = v.tableSelectionOutlineRect()!
        XCTAssertEqual(knobs.first { $0.end == .lower }!.rect.midY, outline.minY, accuracy: 0.5)   // top
        XCTAssertEqual(knobs.first { $0.end == .upper }!.rect.midY, outline.maxY, accuracy: 0.5)   // bottom
    }

    func test_resizeKnobs_multiColumnRange_spansRangeEnds() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumns(0...1)
        let knobs = v.tableResizeKnobs()
        let outline = v.tableSelectionOutlineRect()!
        let lower = knobs.first { $0.end == .lower }!.rect
        let upper = knobs.first { $0.end == .upper }!.rect
        // lower knob at the left edge of col 0; upper at the right edge of col 1 (range ends, not one cell)
        XCTAssertEqual(lower.midX, t.cellRect(row: 0, column: 0)!.minX - TableBlockBox.border, accuracy: 0.5)
        XCTAssertEqual(upper.midX, t.cellRect(row: 0, column: 1)!.maxX + TableBlockBox.border, accuracy: 0.5)
        XCTAssertEqual(lower.midX, outline.minX, accuracy: 0.5)
        XCTAssertEqual(upper.midX, outline.maxX, accuracy: 0.5)
    }

    func test_resizeKnobAt_hitsTheKnob() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 1)!; v.anchor = v.head
        v.selectTableColumn(1)
        let upper = v.tableResizeKnobs().first { $0.end == .upper }!.rect
        XCTAssertEqual(v.tableResizeKnob(at: CGPoint(x: upper.midX, y: upper.midY)), .upper)
        XCTAssertNil(v.tableResizeKnob(at: CGPoint(x: upper.midX + 500, y: upper.midY)))
    }

    // MARK: - range commands + menu (Task 6)

    private func rowTexts(_ tb: TableBlock, _ r: Int) -> [String] {
        tb.rows[r].cells.map { ($0.blocks.first.flatMap { if case .paragraph(let p) = $0 { return p.runs.first?.text } else { return nil } }) ?? "" }
    }

    func test_deleteColumns_range_removesAllSelected() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumns(0...1)                       // a 2-column range of the 3-column table
        v.deleteTableColumn()
        guard case .table(let tb) = v.boxes[1].currentBlock() else { return XCTFail() }
        XCTAssertEqual(tb.columnCount, 1)
        XCTAssertEqual(rowTexts(tb, 0), ["Dist"])          // only the un-selected column survives
    }

    func test_deleteRows_range_skipsHeader() {
        // 3-row table: header + 2 body rows; select rows 0...2 (incl header) and delete.
        let v = DocumentCanvasView()
        v.setBlocks([.table(TableBlock(id: BlockID("t"),
            columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
            rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("a","H0"), cell("b","H1")]),
                   Row(id: BlockID("r1"), cells: [cell("c","A0"), cell("d","A1")]),
                   Row(id: BlockID("r2"), cells: [cell("e","B0"), cell("f","B1")])]))], width: 390)
        v.frame = CGRect(x: 0, y: 0, width: 390, height: 600); v.layoutIfNeeded()
        let t = v.boxes[0] as! TableBlockBox
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableRows(0...2)
        v.deleteTableRow()
        guard case .table(let tb) = v.boxes[0].currentBlock() else { return XCTFail() }
        XCTAssertEqual(tb.rowCount, 1)
        XCTAssertTrue(tb.rows[0].isHeader)
        XCTAssertEqual(rowTexts(tb, 0), ["H0", "H1"], "header survives; both body rows removed")
    }

    func test_addColumnRight_range_insertsAfterUpperBound() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumns(0...1)
        v.insertTableColumnRight()
        guard case .table(let tb) = v.boxes[1].currentBlock() else { return XCTFail() }
        XCTAssertEqual(tb.columnCount, 4)
        XCTAssertEqual(rowTexts(tb, 0), ["Name", "Mass", "", "Dist"], "new empty column inserted at index 2")
    }

    func test_alignRight_range_setsEverySelectedColumn() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumns(0...1)
        v.setTableColumnAlignment(.right)
        guard case .table(let tb) = v.boxes[1].currentBlock() else { return XCTFail() }
        XCTAssertEqual(tb.rows[0].cells[0].horizontalAlignment, .right)
        XCTAssertEqual(tb.rows[0].cells[1].horizontalAlignment, .right)
        XCTAssertEqual(tb.rows[0].cells[2].horizontalAlignment, .left, "the un-selected column is untouched")
    }

    func test_menu_pluralizes_andHidesDeleteWhenAllColumns() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumns(0...1)                                   // multi → plural
        XCTAssertTrue(actionTitles(v.structuralMenu()).contains("Delete Columns"))
        v.selectTableColumns(0...2)                                   // all 3 columns → no delete
        XCTAssertFalse(actionTitles(v.structuralMenu()).contains("Delete Column"))
        XCTAssertFalse(actionTitles(v.structuralMenu()).contains("Delete Columns"))
    }

    func test_menu_rowRangeIncludingHeader_hidesAddAbove_keepsDeleteRows() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableRows(0...1)                                       // header + body row
        let titles = actionTitles(v.structuralMenu())
        XCTAssertFalse(titles.contains("Add Row Above"))              // range includes the header
        XCTAssertTrue(titles.contains("Delete Rows"))                // body row(s) deletable → shown, plural
    }

    // MARK: - drag to extend (Task 5)

    func test_extendColumns_growsRightThenClampsAtLastColumn() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableColumn(0)
        // drag the upper (right) knob toward column 1, then far right
        v.extendTableSelection(end: .upper, toward: CGPoint(x: t.cellRect(row: 0, column: 1)!.midX, y: 0))
        XCTAssertEqual(v.tableSelection?.kind, .columns(0...1))
        v.extendTableSelection(end: .upper, toward: CGPoint(x: 9999, y: 0))
        XCTAssertEqual(v.tableSelection?.kind, .columns(0...2))   // clamped to the last column
    }

    func test_extendColumns_upperKnobCannotCrossLowerBound() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 1)!; v.anchor = v.head
        v.selectTableColumn(1)
        // drag the upper knob far LEFT — it must not pass the fixed lower bound (col 1); min width 1
        v.extendTableSelection(end: .upper, toward: CGPoint(x: -9999, y: 0))
        XCTAssertEqual(v.tableSelection?.kind, .columns(1...1))
    }

    func test_extendColumns_lowerKnobMovesLeft() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 2)!; v.anchor = v.head
        v.selectTableColumn(2)
        v.extendTableSelection(end: .lower, toward: CGPoint(x: t.cellRect(row: 0, column: 0)!.midX, y: 0))
        XCTAssertEqual(v.tableSelection?.kind, .columns(0...2))
    }

    func test_extendRows_growsDown() {
        let v = canvasWithTable(); let t = table(v)
        v.head = t.cellTextStart(row: 0, column: 0)!; v.anchor = v.head
        v.selectTableRow(0)
        v.extendTableSelection(end: .upper, toward: CGPoint(x: 0, y: t.cellRect(row: 1, column: 0)!.midY))
        XCTAssertEqual(v.tableSelection?.kind, .rows(0...1))
    }
}
#endif
