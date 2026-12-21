import XCTest
import AppKit
import LoomCore
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTableCommandTests: AppKitTestCase {
    private func canvas(compact: Bool = false, bordered: Bool = true, extraRow: Bool = false) -> DocumentCanvasSession {
        var rows = [
            Row(id: BlockID("r0"), isHeader: true, cells: [cell("a", "Name"), cell("b", "Role")]),
            Row(id: BlockID("r1"), cells: [cell("c", "Ada"), cell("d", "Eng")]),
        ]
        if extraRow { rows.append(Row(id: BlockID("r2"), cells: [cell("e", "Lin"), cell("f", "Ops")])) }
        return makeCanvas([
            para("top", "Top"),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                              rows: rows, compact: compact, bordered: bordered)),
            para("bot", "Bot"),
        ], width: 320, height: 700)
    }

    private func table(_ v: DocumentCanvasSession) -> TableBlockBox { v.boxes.first { $0 is TableBlockBox } as! TableBlockBox }
    private func caret(_ v: DocumentCanvasSession, row: Int, col: Int) {
        let pos = table(v).cellTextStart(row: row, column: col)!
        v.selectedGlobalRange = (pos, pos)
    }
    private func assertSpans(_ v: DocumentCanvasSession) {
        XCTAssertEqual(v.documentSizeValue, DocumentTree.documentSize(Document(blocks: v.currentBlocks())))
    }
    private func tableCount(_ v: DocumentCanvasSession) -> Int {
        v.currentBlocks().filter { if case .table = $0 { return true } else { return false } }.count
    }
    private func tableModel(_ v: DocumentCanvasSession) -> TableBlock? {
        v.currentBlocks().compactMap { if case .table(let t) = $0 { return t }; return nil }.first
    }

    func test_rowAndColumnCommandsAndUndo() {
        let v = canvas()
        let um = withUndo(v) { caret(v, row: 1, col: 0); v.insertTableRowBelow() }
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(v).rowCount, 3)
        XCTAssertFalse(table(v).isHeaderRow(2))
        XCTAssertEqual(v.head, table(v).cellTextStart(row: 2, column: 0))
        assertSpans(v)
        um.undo(); v.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(v).rowCount, 2)

        caret(v, row: 0, col: 0); v.insertTableRowAbove(); v.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(v).rowCount, 3)
        XCTAssertTrue(table(v).isHeaderRow(0))
        XCTAssertFalse(table(v).isHeaderRow(1))

        let vDel = canvas()
        caret(vDel, row: 1, col: 0); vDel.deleteTableRow(); vDel.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vDel).rowCount, 1); XCTAssertTrue(table(vDel).isHeaderRow(0)); assertSpans(vDel)

        let vHdr = canvas()
        caret(vHdr, row: 0, col: 0); vHdr.deleteTableRow(); vHdr.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vHdr).rowCount, 1); XCTAssertTrue(table(vHdr).isHeaderRow(0)); assertSpans(vHdr)

        let vCol = canvas()
        caret(vCol, row: 1, col: 0); vCol.insertTableColumnRight(); vCol.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vCol).columnCount, 3)
        XCTAssertEqual(vCol.head, table(vCol).cellTextStart(row: 1, column: 1)); assertSpans(vCol)

        let vColL = canvas()
        caret(vColL, row: 1, col: 1); vColL.insertTableColumnLeft(); vColL.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vColL).columnCount, 3)
        XCTAssertEqual(vColL.head, table(vColL).cellTextStart(row: 1, column: 1))

        let vColD = canvas()
        caret(vColD, row: 1, col: 0); vColD.deleteTableColumn(); vColD.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vColD).columnCount, 1); assertSpans(vColD)
        caret(vColD, row: 1, col: 0); vColD.deleteTableColumn(); vColD.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vColD).columnCount, 1)
    }

    func test_fragmentsFlagsAndStructuralSelection() {
        let vf = canvas(compact: true, bordered: false, extraRow: true)
        caret(vf, row: 1, col: 0); vf.deleteTableRow(); vf.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vf).rowCount, 2)
        XCTAssertEqual(tableModel(vf)?.compact, true); XCTAssertEqual(tableModel(vf)?.bordered, false)

        vf.selectTable(.rows(1...1), in: table(vf), extending: false)
        guard case .table(let rowSub)? = vf.selectedFragment().first else { return XCTFail() }
        XCTAssertTrue((rowSub.rowCount, rowSub.columnCount, rowSub.compact, rowSub.bordered) == (1, 2, true, false))

        vf.selectTable(.columns(0...0), in: table(vf), extending: false)
        guard case .table(let colSub)? = vf.selectedFragment().first else { return XCTFail() }
        XCTAssertTrue((colSub.rowCount, colSub.columnCount, colSub.compact, colSub.bordered) == (2, 1, true, false))

        let rowFrag: [Block] = [.table(TableBlock(id: BlockID("f"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                                                  rows: [Row(id: BlockID("fr"), cells: [cell("fa", "P"), cell("fb", "Q")])]))]
        caret(vf, row: 1, col: 0); vf.insertFragment(rowFrag); vf.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(vf).rowCount, 3); XCTAssertEqual(tableCount(vf), 1)
        XCTAssertEqual(tableModel(vf)?.compact, true); XCTAssertEqual(tableModel(vf)?.bordered, false)

        let v = canvas()
        let colFrag: [Block] = [.table(TableBlock(id: BlockID("f"), columns: [ColumnSpec(width: 120)],
                                                  rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("ca", "H")]),
                                                         Row(id: BlockID("r1"), cells: [cell("cb", "B")])]))]
        caret(v, row: 0, col: 0); v.insertFragment(colFrag); v.layoutSubtreeIfNeeded()
        XCTAssertEqual(table(v).columnCount, 3); XCTAssertEqual(tableCount(v), 1)

        let vPaste = canvas()
        let frag: [Block] = [.table(TableBlock(id: BlockID("f"), columns: [ColumnSpec(width: 120)],
                                               rows: [Row(id: BlockID("fr"), isHeader: true, cells: [cell("fc", "X")])],
                                               compact: true, bordered: false))]
        let top = region(vPaste, .paragraph(BlockID("top")))!
        vPaste.setCaret(global: top.globalStart + top.length); vPaste.insertFragment(frag); vPaste.layoutSubtreeIfNeeded()
        XCTAssertEqual(tableCount(vPaste), 2)
        let pasted = vPaste.currentBlocks().compactMap { block -> TableBlock? in
            if case .table(let t) = block, t.id != BlockID("t") { return t }; return nil
        }.first
        XCTAssertEqual(pasted?.compact, true); XCTAssertEqual(pasted?.bordered, false)

        let vs = canvas(); let t = table(vs)
        vs.selectTable(.rows(0...0), in: t, extending: false)
        vs.selectTable(.rows(1...1), in: t, extending: true)
        XCTAssertEqual(vs.tableSelection?.kind, .rows(0...1))
        vs.selectTable(.rows(1...1), in: t, extending: false)
        XCTAssertEqual(vs.tableSelection?.kind, .rows(1...1))
        vs.selectTable(.columns(1...1), in: t, extending: false)
        vs.selectTable(.columns(0...0), in: t, extending: true)
        XCTAssertEqual(vs.tableSelection?.kind, .columns(0...1))

        for (dropOneCol, sel) in [(false, TableStructuralSelection.columns(0...1)), (false, .rows(0...1)), (true, .columns(0...0))] {
            let vd = canvas()
            if dropOneCol { caret(vd, row: 1, col: 0); vd.deleteTableColumn(); vd.layoutSubtreeIfNeeded() }
            caret(vd, row: 0, col: 0); vd.selectTable(sel); vd.performDeleteBackward(); vd.layoutSubtreeIfNeeded()
            XCTAssertFalse(hasTable(vd))
        }
    }

    func test_alignmentHighlightsFlagsContextClickAndOutsideNoOps() {
        let v = canvas()
        let top = region(v, .paragraph(BlockID("top")))!
        v.selectedGlobalRange = (top.globalStart, top.globalStart)
        let red = RGBAColor(red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertNil(v.activeTable())
        v.insertTableRowBelow(); v.deleteTableRow(); v.setTableCellBackground(red); v.toggleTableBordered(); v.toggleTableCompact()
        XCTAssertEqual(table(v).rowCount, 2)
        XCTAssertNil(tableModel(v)?.rows[1].cells[1].background)
        XCTAssertEqual(tableModel(v)?.bordered, true); XCTAssertEqual(tableModel(v)?.compact, false)

        let rect = table(v).cellRect(row: 1, column: 1)!
        v.selectedGlobalRange = (top.globalStart, top.globalStart + 1)
        v.placeCaretForContextClick(at: CGPoint(x: rect.midX, y: rect.midY))
        XCTAssertNil(v.activeTable())
        v.selectedGlobalRange = (top.globalStart, top.globalStart)
        v.placeCaretForContextClick(at: CGPoint(x: rect.midX, y: rect.midY))
        XCTAssertEqual(v.activeTable()?.row, 1); XCTAssertEqual(v.activeTable()?.col, 1)

        let umAlign = withUndo(v) { v.setTableColumnAlignment(.right) }
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(tableModel(v)?.rows[0].cells[1].horizontalAlignment, .right)
        XCTAssertEqual(tableModel(v)?.rows[0].cells[0].horizontalAlignment, .center)
        umAlign.undo(); v.layoutSubtreeIfNeeded()
        XCTAssertEqual(tableModel(v)?.rows[0].cells[1].horizontalAlignment, .center)

        v.selectedGlobalRange = (table(v).cellTextStart(row: 1, column: 0)!, table(v).cellTextStart(row: 1, column: 1)!)
        v.setTableColumnAlignment(.right); v.layoutSubtreeIfNeeded()
        XCTAssertEqual(tableModel(v)?.rows[0].cells.map(\.horizontalAlignment), [.right, .right])

        let umBg = withUndo(v) { caret(v, row: 1, col: 1); v.setTableCellBackground(red) }
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(tableModel(v)?.rows[1].cells[1].background, red)
        XCTAssertNil(tableModel(v)?.rows[1].cells[0].background)
        XCTAssertNil(tableModel(v)?.rows[0].cells[1].background)
        umBg.undo(); v.layoutSubtreeIfNeeded()
        XCTAssertNil(tableModel(v)?.rows[1].cells[1].background)

        caret(v, row: 1, col: 1); v.setTableCellBackground(red); v.setTableCellBackground(nil)
        XCTAssertNil(tableModel(v)?.rows[1].cells[1].background)

        v.selectedGlobalRange = (table(v).cellTextStart(row: 0, column: 0)!, table(v).cellTextStart(row: 1, column: 1)!)
        v.setTableCellBackground(red)
        for r in 0...1 { for c in 0...1 { XCTAssertEqual(tableModel(v)?.rows[r].cells[c].background, red) } }

        let vr = canvas(); caret(vr, row: 1, col: 0); vr.selectTable(.rows(1...1)); vr.setTableCellBackground(red)
        XCTAssertEqual(tableModel(vr)?.rows[1].cells.map(\.background), [red, red])
        XCTAssertNil(tableModel(vr)?.rows[0].cells[0].background)

        let vc = canvas(); caret(vc, row: 0, col: 1); vc.selectTable(.columns(1...1)); vc.setTableCellBackground(red)
        XCTAssertEqual(tableModel(vc)?.rows.map { $0.cells[1].background }, [red, red])
        XCTAssertNil(tableModel(vc)?.rows[0].cells[0].background)

        let vb = canvas(); let origHeight = table(vb).height
        let umB = withUndo(vb) { caret(vb, row: 1, col: 0); vb.toggleTableBordered() }
        vb.layoutSubtreeIfNeeded()
        XCTAssertEqual(tableModel(vb)?.bordered, false); assertSpans(vb)
        XCTAssertLessThan(table(vb).height, origHeight)
        umB.undo(); XCTAssertEqual(tableModel(vb)?.bordered, true)
        umB.redo(); XCTAssertEqual(tableModel(vb)?.bordered, false)

        let vComp = canvas(compact: true, bordered: false)
        caret(vComp, row: 1, col: 0); vComp.toggleTableCompact()
        XCTAssertTrue((tableModel(vComp)?.compact, tableModel(vComp)?.bordered) == (false, false))
        vComp.toggleTableCompact(); XCTAssertEqual(tableModel(vComp)?.compact, true); assertSpans(vComp)
    }

    func test_insertTablePositionsUndoAndGuards() throws {
        let v = makeCanvas([para("p", "Hello")], width: 320, height: 400)
        v.setCaret(global: v.boxes[0].textStart + 5)
        let um = withUndo(v) { v.insertTable(rows: 2, columns: 2) }
        XCTAssertEqual(tableCount(v), 1)
        XCTAssertTrue((tableModel(v)?.rowCount, tableModel(v)?.columnCount, tableModel(v)?.compact, tableModel(v)?.bordered) == (2, 2, true, true))
        XCTAssertTrue(tableModel(v)?.rows[0].isHeader == true)
        XCTAssertTrue(v.isInsideTable(v.head))
        assertSpans(v)
        um.undo(); XCTAssertEqual(tableCount(v), 0)

        for (lo, hi, expectedParas, tableFirst) in [
            (0, 0, ["Hello"], true),
            (2, 2, ["He", "llo"], false),
            (2, 5, ["He"], false),
        ] {
            let vi = makeCanvas([para("p", "Hello")], width: 320)
            vi.selectedGlobalRange = (vi.boxes[0].textStart + lo, vi.boxes[0].textStart + hi)
            vi.insertTable(rows: 2, columns: 2)
            XCTAssertEqual(tableCount(vi), 1)
            let paras = vi.currentBlocks().compactMap { if case .paragraph(let p) = $0 { return p.text }; return nil }
            for exp in expectedParas { XCTAssertTrue(paras.contains(exp)) }
            if tableFirst { if case .table = vi.currentBlocks().first {} else { XCTFail() } }
        }

        let vCell = canvas()
        let umNoop = UndoManager(); umNoop.groupsByEvent = false; vCell.undoManagerOverride = umNoop
        caret(vCell, row: 0, col: 0); vCell.insertTable(rows: 2, columns: 2)
        XCTAssertEqual(tableCount(vCell), 1); XCTAssertFalse(umNoop.canUndo)

        let vMedia = DocumentCanvasSession()
        vMedia.setModelBlocks([.core(para("p", "Hi")), .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x"))], width: 320)
        vMedia.frame = CGRect(x: 0, y: 0, width: 320, height: 600); vMedia.layoutSubtreeIfNeeded()
        let img = try XCTUnwrap(vMedia.boxes.first { $0 is MediaBlockBox })
        vMedia.setCaret(global: img.nodeStart)
        let before = vMedia.currentModelBlocks().count
        vMedia.insertTable(rows: 2, columns: 2)
        XCTAssertEqual(vMedia.currentModelBlocks().count, before)
    }

    func test_structuralMenuFactsContextPresentationAndActions() throws {
        func menuCanvas(_ sel: TableStructuralSelection) throws -> DocumentCanvasSession {
            let c = makeCanvas([.table(.empty(rows: 4, columns: 4))], width: 500)
            let t = try XCTUnwrap(c.boxes.first as? TableBlockBox)
            c.setCaret(global: try XCTUnwrap(t.cellTextStart(row: 0, column: 0)))
            c.selectTable(sel)
            return c
        }
        let cf = try menuCanvas(.columns(1...2))
        XCTAssertEqual(try XCTUnwrap(cf.tableMenuFacts()), .record([
            "kind": .string("table"), "column": .bool(true), "lower": .int(1), "upper": .int(2),
            "rows": .int(4), "columns": .int(4), "headers": .list([.int(0)]),
            "bordered": .bool(true), "compact": .bool(false),
        ]))

        let cp = try menuCanvas(.rows(0...0))
        var requests: [RichTextEditorMenuRequest] = []
        cp.menuPresenter = { requests.append($0) }
        let ev = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [.control], timestamp: 0,
                                                  windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        cp.presentContextMenu(for: ev)
        let req = try XCTUnwrap(requests.first)
        XCTAssertEqual(req.facts, cp.tableMenuFacts())
        req.pick("compact")
        XCTAssertNil(cp.tableSelection)
        XCTAssertEqual(cp.activeTable()?.box.compact, true)

        for (sel, id) in [
            (TableStructuralSelection.columns(1...2), "alignRight"),
            (.rows(1...2), "deleteRows"),
            (.columns(1...1), "addColumnLeft"),
            (.rows(0...0), "borders"),
            (.rows(0...0), "compact"),
        ] {
            let c = try menuCanvas(sel)
            c.performTableMenuAction(id)
            XCTAssertNil(c.tableSelection)
            let t = try XCTUnwrap(c.activeTable()?.box)
            switch id {
            case "alignRight":
                guard case .table(let m) = t.currentBlock() else { return XCTFail() }
                for row in m.rows {
                    XCTAssertEqual(row.cells[1...2].map(\.horizontalAlignment), [.right, .right])
                    XCTAssertEqual(row.cells[0].horizontalAlignment, .center)
                }
            case "deleteRows": XCTAssertEqual(t.rowCount, 2)
            case "addColumnLeft": XCTAssertEqual(t.columnCount, 5)
            case "borders": XCTAssertFalse(t.bordered)
            case "compact": XCTAssertTrue(t.compact)
            default: XCTFail(id)
            }
        }
    }
}
