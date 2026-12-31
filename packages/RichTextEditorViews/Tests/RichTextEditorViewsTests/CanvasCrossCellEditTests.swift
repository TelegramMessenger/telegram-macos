import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasCrossCellEditTests: XCTestCase {
    private func acrossCells(_ v: DocumentCanvasSession, from start: Int = 2, to end: Int = 2) -> (Int, Int) {
        (region(v, .paragraph(BlockID("ap")))!.globalStart + start, region(v, .paragraph(BlockID("bp")))!.globalStart + end)
    }

    func test_inCellTypingUndoEmojiBackspaceEnterSplitAndMerge() {
        let v = makeCanvas([sampleTable()])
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

        let vs = makeCanvas([sampleTable()])
        let sA = region(vs, .paragraph(BlockID("ap")))!
        vs.selectedGlobalRange = (sA.globalStart + 1, sA.globalStart + 4)
        vs.performDeleteBackward()
        XCTAssertEqual(cellInfo(vs, 0, 0)?.firstText, "Aa")
    }

    func test_crossCellDeleteTypeReplaceEnterTextAndUndoRedo() {
        let v = canvasWithTable()
        let (start, end) = acrossCells(v)
        XCTAssertEqual(v.text(inGlobalRange: start, end), "phaBe")
        let um = withUndo(v) {
            v.selectedGlobalRange = (start, end)
            v.performDeleteBackward()
        }
        XCTAssertTrue(hasTable(v))
        XCTAssertEqual(v.head, start)
        XCTAssertEqual(v.anchor, v.head)
        XCTAssertEqual(v.documentSizeValue, DocumentTree.documentSize(Document(blocks: v.currentBlocks())))
        assertUndo(um, in: v, (0...1).map { cellInfo(v, 0, $0)?.firstText }, from: ["Alpha", "Beta"], to: ["Al", "ta"])

        for action in ["type", "replace", "enter"] {
            let view = canvasWithTable(), range = acrossCells(view)
            if action == "replace" {
                view.replace(globalRange: range, withText: "Z")
            } else {
                view.selectedGlobalRange = range
                if action == "type" { view.commitText("Z") } else { view.insertNewline(nil) }
            }
            XCTAssertTrue(hasTable(view), action)
            XCTAssertEqual(cellInfo(view, 0, 0)?.blocks, action == "enter" ? 2 : 1, action)
            XCTAssertEqual(cellInfo(view, 0, 0)?.firstText, action == "enter" ? "Al" : "AlZ", action)
            XCTAssertEqual(cellInfo(view, 0, 1)?.firstText, "ta", action)
        }
    }

    func test_cellToBodyEmptyCellsAndMultiRowCrossCellEdits() {
        func cellToBody(swap: Bool) -> (Int, String, String, Bool) {
            let v = canvasWithTable()
            let cB = region(v, .paragraph(BlockID("bp")))!, bot = region(v, .paragraph(BlockID("bot")))!
            let p = cB.globalStart + 2, q = bot.globalStart + 1
            v.selectedGlobalRange = swap ? (q, p) : (p, q)
            v.performDeleteBackward()
            let botText = v.currentParagraphs().first { $0.id == BlockID("bot") }?.text ?? ""
            return (v.head, cellInfo(v, 0, 1)?.firstText ?? "", botText, hasTable(v))
        }
        let fwd = cellToBody(swap: false), bwd = cellToBody(swap: true)
        XCTAssertEqual(fwd.0, bwd.0); XCTAssertEqual(fwd.1, "Be"); XCTAssertEqual(fwd.1, bwd.1)
        XCTAssertEqual(fwd.2, "ot"); XCTAssertEqual(fwd.2, bwd.2); XCTAssertTrue(fwd.3 && bwd.3)

        let empty = Cell(id: BlockID("b"), blocks: [para("bp")])
        for (second, offset, text) in [(empty, 0, "X"), (empty, 0, ""), (cell("b", "Beta"), 2, "X")] {
            let first = Cell(id: BlockID("a"), blocks: [para("ap")])
            let view = makeCanvas([tableBlock([first, second])])
            view.selectedGlobalRange = acrossCells(view, from: 0, to: offset)
            if text.isEmpty { view.performDeleteBackward() } else { view.commitText(text) }
            XCTAssertEqual(view.anchor, view.head)
            XCTAssertEqual(cellInfo(view, 0, 0)?.blocks, 1)
            XCTAssertEqual(cellInfo(view, 0, 0)?.firstText, text)
            XCTAssertEqual(cellInfo(view, 0, 1)?.firstText, offset == 0 ? "" : "ta")
        }

        let v2x2 = makeCanvas([sampleTable(twoRows: true)])
        v2x2.selectedGlobalRange = (region(v2x2, .paragraph(BlockID("ap")))!.globalStart + 2, region(v2x2, .paragraph(BlockID("dp")))!.globalStart + 2)
        v2x2.performDeleteBackward()
        XCTAssertTrue(hasTable(v2x2))
        let texts = (0...1).map { row in (0...1).map { cellInfo(v2x2, row, $0)?.firstText } }
        XCTAssertEqual(texts, [["Al", ""], ["", "lta"]])
        XCTAssertEqual(v2x2.documentSizeValue, DocumentTree.documentSize(Document(blocks: v2x2.currentBlocks())))
    }
}
