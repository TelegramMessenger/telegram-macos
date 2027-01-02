import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasCrossCellEditTests: XCTestCase {
    private func acrossCells(_ v: DocumentCanvasSession) -> (Int, Int) {
        (region(v, .paragraph(BlockID("ap")))!.globalStart + 2, region(v, .paragraph(BlockID("bp")))!.globalStart + 2)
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
        XCTAssertEqual(v.documentSize, DocumentTree.documentSize(Document(blocks: v.currentBlocks())))
        assertUndo(um, in: v, (0...1).map { cellInfo(v, 0, $0)?.firstText }, from: ["Alpha", "Beta"], to: ["Al", "ta"])

        for action in ["type", "replace", "enter"] {
            let view = canvasWithTable(), range = acrossCells(view)
            if action == "replace" {
                view.replace(globalRange: range, withText: "Z")
            } else {
                view.selectedGlobalRange = range
                if action == "type" { view.commitText("Z") } else { view.insertNewline() }
            }
            XCTAssertTrue(hasTable(view), action)
            XCTAssertEqual(cellInfo(view, 0, 0)?.blocks, action == "enter" ? 2 : 1, action)
            XCTAssertEqual(cellInfo(view, 0, 0)?.firstText, action == "enter" ? "Al" : "AlZ", action)
            XCTAssertEqual(cellInfo(view, 0, 1)?.firstText, "ta", action)
        }
    }
}
