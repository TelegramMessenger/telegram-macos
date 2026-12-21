import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasCrossCellEditTests: XCTestCase {
    private func canvas(rows: [Row] = [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])],
                        surrounding: Bool = true) -> DocumentCanvasSession {
        var blocks: [Block] = [.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)], rows: rows))]
        if surrounding { blocks = [para("top", "Top")] + blocks + [para("bot", "Bot")] }
        return makeCanvas(blocks, width: 320, height: 600)
    }

    private func emptyCell(_ id: String) -> Cell {
        Cell(id: BlockID(id), blocks: [para(id + "p")])
    }

    private func cellInfo(_ v: DocumentCanvasSession, _ row: Int, _ col: Int) -> (blocks: Int, firstText: String)? {
        guard let t = v.boxes.first(where: { $0 is TableBlockBox }) as? TableBlockBox,
              case .table(let model) = t.currentBlock() else { return nil }
        let c = model.rows[row].cells[col]
        let texts = c.blocks.compactMap { if case .paragraph(let p) = $0 { return p.text }; return nil }
        return (c.blocks.count, texts.first ?? "")
    }

    func test_inCellTypingUndoEmojiBackspaceEnterSplitAndMerge() {
        let v = canvas(surrounding: false)
        let rA = region(v, .paragraph(BlockID("ap")))!
        let um = withUndo(v) { v.setCaret(global: rA.globalStart + 5); v.commitText("!") }
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Alpha!")
        XCTAssertEqual(cellInfo(v, 0, 1)?.firstText, "Beta")
        um.undo()
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Alpha")

        v.setCaret(global: rA.globalStart)
        v.commitText("🤝🏽")
        v.deleteBackward(nil)
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Alpha")
        XCTAssertEqual(v.head, rA.globalStart)

        v.setCaret(global: rA.globalStart + 2)
        v.insertNewline(nil)
        XCTAssertEqual(cellInfo(v, 0, 0)?.blocks, 2)
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Al")
        XCTAssertEqual(cellInfo(v, 0, 1)?.blocks, 1)
        XCTAssertEqual(v.documentSizeValue, DocumentTree.documentSize(Document(blocks: v.currentBlocks())))
        v.performDeleteBackward()
        XCTAssertEqual(cellInfo(v, 0, 0)?.blocks, 1)
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Alpha")

        v.setCaret(global: rA.globalStart + 2); v.insertNewline(nil)
        let regions = v.allLeafRegions()
        let i = regions.firstIndex { $0.ref == .paragraph(BlockID("ap")) }!
        v.selectedGlobalRange = (regions[i].globalStart + 1, regions[i + 1].globalStart + 1)
        v.performDeleteBackward()
        XCTAssertEqual(cellInfo(v, 0, 0)?.blocks, 1)
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Aha")
        XCTAssertTrue(hasTable(v))

        let vs = canvas(surrounding: false)
        let sA = region(vs, .paragraph(BlockID("ap")))!
        vs.selectedGlobalRange = (sA.globalStart + 1, sA.globalStart + 4)
        vs.performDeleteBackward()
        XCTAssertEqual(cellInfo(vs, 0, 0)?.firstText, "Aa")
    }

    func test_crossCellDeleteTypeReplaceEnterTextAndUndoRedo() {
        let v = canvas()
        let rA = region(v, .paragraph(BlockID("ap")))!, rB = region(v, .paragraph(BlockID("bp")))!
        XCTAssertEqual(v.text(inGlobalRange: rA.globalStart + 2, rB.globalStart + 2), "phaBe")
        let um = withUndo(v) {
            v.selectedGlobalRange = (rA.globalStart + 2, rB.globalStart + 2)
            v.performDeleteBackward()
        }
        XCTAssertTrue(hasTable(v))
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Al")
        XCTAssertEqual(cellInfo(v, 0, 1)?.firstText, "ta")
        XCTAssertEqual(v.head, rA.globalStart + 2)
        XCTAssertEqual(v.anchor, v.head)
        XCTAssertEqual(v.documentSizeValue, DocumentTree.documentSize(Document(blocks: v.currentBlocks())))
        um.undo()
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Alpha")
        XCTAssertEqual(cellInfo(v, 0, 1)?.firstText, "Beta")
        um.redo()
        XCTAssertEqual(cellInfo(v, 0, 0)?.firstText, "Al")
        XCTAssertEqual(cellInfo(v, 0, 1)?.firstText, "ta")

        let vt = canvas()
        let tA = region(vt, .paragraph(BlockID("ap")))!, tB = region(vt, .paragraph(BlockID("bp")))!
        vt.selectedGlobalRange = (tA.globalStart + 2, tB.globalStart + 2)
        vt.commitText("Z")
        XCTAssertEqual(cellInfo(vt, 0, 0)?.firstText, "AlZ")
        XCTAssertEqual(cellInfo(vt, 0, 1)?.firstText, "ta")

        let vr = canvas()
        let rrA = region(vr, .paragraph(BlockID("ap")))!, rrB = region(vr, .paragraph(BlockID("bp")))!
        vr.replace(globalRange: (rrA.globalStart + 2, rrB.globalStart + 2), withText: "Z")
        XCTAssertTrue(hasTable(vr))
        XCTAssertEqual(cellInfo(vr, 0, 0)?.firstText, "AlZ")
        XCTAssertEqual(cellInfo(vr, 0, 1)?.firstText, "ta")

        let ve = canvas()
        let eA = region(ve, .paragraph(BlockID("ap")))!, eB = region(ve, .paragraph(BlockID("bp")))!
        ve.selectedGlobalRange = (eA.globalStart + 2, eB.globalStart + 2)
        ve.insertNewline(nil)
        XCTAssertTrue(hasTable(ve))
        XCTAssertEqual(cellInfo(ve, 0, 0)?.blocks, 2)
        XCTAssertEqual(cellInfo(ve, 0, 0)?.firstText, "Al")
        XCTAssertEqual(cellInfo(ve, 0, 1)?.firstText, "ta")
    }

    func test_cellToBodyEmptyCellsAndMultiRowCrossCellEdits() {
        func cellToBody(swap: Bool) -> (Int, String, String, Bool) {
            let v = canvas()
            let cB = region(v, .paragraph(BlockID("bp")))!, bot = region(v, .paragraph(BlockID("bot")))!
            let p = cB.globalStart + 2, q = bot.globalStart + 1
            v.selectedGlobalRange = swap ? (q, p) : (p, q)
            v.performDeleteBackward()
            let botText = v.currentBlocks().compactMap { b -> String? in
                if case .paragraph(let x) = b { return x.id == BlockID("bot") ? x.text : nil }; return nil
            }.first ?? ""
            return (v.head, cellInfo(v, 0, 1)?.firstText ?? "", botText, hasTable(v))
        }
        let fwd = cellToBody(swap: false), bwd = cellToBody(swap: true)
        XCTAssertEqual(fwd.0, bwd.0); XCTAssertEqual(fwd.1, "Be"); XCTAssertEqual(fwd.1, bwd.1)
        XCTAssertEqual(fwd.2, "ot"); XCTAssertEqual(fwd.2, bwd.2); XCTAssertTrue(fwd.3 && bwd.3)

        let ve1 = canvas(rows: [Row(id: BlockID("r0"), cells: [emptyCell("a"), emptyCell("b")])], surrounding: false)
        ve1.selectedGlobalRange = (region(ve1, .paragraph(BlockID("ap")))!.globalStart, region(ve1, .paragraph(BlockID("bp")))!.globalStart)
        ve1.commitText("X")
        XCTAssertEqual(cellInfo(ve1, 0, 0)?.firstText, "X")
        XCTAssertEqual(cellInfo(ve1, 0, 1)?.firstText, "")
        XCTAssertEqual(ve1.anchor, ve1.head)

        let ve2 = canvas(rows: [Row(id: BlockID("r0"), cells: [emptyCell("a"), emptyCell("b")])], surrounding: false)
        ve2.selectedGlobalRange = (region(ve2, .paragraph(BlockID("ap")))!.globalStart, region(ve2, .paragraph(BlockID("bp")))!.globalStart)
        ve2.performDeleteBackward()
        XCTAssertEqual(ve2.anchor, ve2.head)
        XCTAssertEqual(cellInfo(ve2, 0, 0)?.blocks, 1)

        let ve3 = canvas(rows: [Row(id: BlockID("r0"), cells: [emptyCell("a"), cell("b", "Beta")])], surrounding: false)
        ve3.selectedGlobalRange = (region(ve3, .paragraph(BlockID("ap")))!.globalStart, region(ve3, .paragraph(BlockID("bp")))!.globalStart + 2)
        ve3.commitText("X")
        XCTAssertEqual(cellInfo(ve3, 0, 0)?.firstText, "X")
        XCTAssertEqual(cellInfo(ve3, 0, 1)?.firstText, "ta")

        let v2x2 = canvas(rows: [
            Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")]),
            Row(id: BlockID("r1"), cells: [cell("c", "Gamma"), cell("d", "Delta")]),
        ], surrounding: false)
        v2x2.selectedGlobalRange = (region(v2x2, .paragraph(BlockID("ap")))!.globalStart + 2, region(v2x2, .paragraph(BlockID("dp")))!.globalStart + 2)
        v2x2.performDeleteBackward()
        XCTAssertTrue(hasTable(v2x2))
        XCTAssertEqual(cellInfo(v2x2, 0, 0)?.firstText, "Al")
        XCTAssertEqual(cellInfo(v2x2, 0, 1)?.firstText, "")
        XCTAssertEqual(cellInfo(v2x2, 1, 0)?.firstText, "")
        XCTAssertEqual(cellInfo(v2x2, 1, 1)?.firstText, "lta")
        XCTAssertEqual(v2x2.documentSizeValue, DocumentTree.documentSize(Document(blocks: v2x2.currentBlocks())))
    }
}
