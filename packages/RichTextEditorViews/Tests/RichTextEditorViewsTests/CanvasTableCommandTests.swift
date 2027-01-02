import XCTest
import Foundation
@testable import RichTextEditorViews
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTableCommandTests: AppKitTestCase {
    private func canvas(compact: Bool = false, bordered: Bool = true) -> DocumentCanvasSession {
        let header = [cell("a", "Name"), cell("b", "Role")], first = [cell("c", "Ada"), cell("d", "Eng")]
        let table = tableBlock(header, first, header: true, compact: compact, bordered: bordered)
        return canvasWithTable(table, height: 700)
    }

    private func table(_ v: DocumentCanvasSession) -> TableBlockBox { v.boxes.first { $0 is TableBlockBox } as! TableBlockBox }
    private func caret(_ v: DocumentCanvasSession, row: Int, col: Int) {
        let pos = table(v).cellTextStart(row: row, column: col)!
        v.selectedGlobalRange = (pos, pos)
    }
    private func assertSpans(_ v: DocumentCanvasSession) {
        XCTAssertEqual(v.documentSize, DocumentTree.documentSize(Document(blocks: v.currentBlocks())))
    }
    private func tableModel(_ v: DocumentCanvasSession) -> TableBlock? { tables(v).first }

    func test_extendingAndReplacingStructuralSelection() {
        let vs = canvas(); let t = table(vs)
        vs.selectTable(.rows(0...0), in: t, extending: false)
        vs.selectTable(.rows(1...1), in: t, extending: true)
        XCTAssertEqual(vs.tableSelection?.kind, .rows(0...1))
        vs.selectTable(.rows(1...1), in: t, extending: false)
        XCTAssertEqual(vs.tableSelection?.kind, .rows(1...1))
        vs.selectTable(.columns(1...1), in: t, extending: false)
        vs.selectTable(.columns(0...0), in: t, extending: true)
        XCTAssertEqual(vs.tableSelection?.kind, .columns(0...1))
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

        for (selection, row, column) in [(TableStructuralSelection.rows(1...1), 1, 0), (.columns(1...1), 0, 1)] {
            let view = canvas()
            caret(view, row: row, col: column)
            view.selectTable(selection)
            view.setTableCellBackground(red)
            let rows = tableModel(view)?.rows
            XCTAssertEqual(column == 1 ? rows?.map { $0.cells[1].background } : rows?[1].cells.map(\.background), [red, red])
            XCTAssertNil(rows?[0].cells[0].background)
        }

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
        let ev = pointerEvent(.mouseDown, in: nil)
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
