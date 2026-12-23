import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasStructuralTests: XCTestCase {
    func makeCanvas(_ paragraphs: [ParagraphBlock]) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs(paragraphs, width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 300); v.layoutSubtreeIfNeeded()
        return v
    }

    func test_backspaceAtBlockStart_mergesIntoPrevious() {
        let v = makeCanvas([
            ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Beta")]),
        ])
        caret(v, v.boxes[1].textStart)
        v.performDeleteBackward()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "AlphaBeta")
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
        XCTAssertEqual(v.head, v.boxes[0].textStart + 5)
    }

    func test_backspaceAtVeryStart_isNoOp() {
        let v = makeCanvas([ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")])])
        caret(v, v.boxes[0].textStart)
        v.performDeleteBackward()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha")
    }

    func test_backspaceMerge_undoRestoresTwoBlocks() {
        let v = makeCanvas([
            ParagraphBlock(id: BlockID("a"), style: .heading1, runs: [TextRun(text: "Alpha")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Beta")]),
        ])
        let um = UndoManager(); um.groupsByEvent = false
        v.undoManagerOverride = um
        caret(v, v.boxes[1].textStart)
        um.beginUndoGrouping(); v.performDeleteBackward(); um.endUndoGrouping()
        XCTAssertEqual(v.boxes.count, 1)
        um.undo()
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[0] as! BlockBox).style, .heading1)
        XCTAssertEqual(v.boxes.map { $0.id }, [BlockID("a"), BlockID("b")])
    }

    func test_enterSplitsParagraph_intoTwoBlocks() {
        let v = makeCanvas([
            ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Beta")]),
        ])
        caret(v, v.boxes[0].textStart + 2)
        v.insertNewline(nil)
        XCTAssertEqual(v.boxes.count, 3)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Al")
        XCTAssertEqual((v.boxes[1] as! BlockBox).currentParagraph().text, "pha")
        XCTAssertEqual((v.boxes[2] as! BlockBox).currentParagraph().text, "Beta")
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
        XCTAssertNotEqual(v.boxes[1].id, BlockID("a"))
        XCTAssertEqual(v.head, v.boxes[1].textStart)
    }

    func test_enterAtEnd_appendsEmptyParagraph_inheritingList() {
        let v = makeCanvas([
            ParagraphBlock(id: BlockID("a"), list: ListMembership(marker: .bullet),
                           runs: [TextRun(text: "Item")]),
        ])
        caret(v, v.boxes[0].textStart + 4)
        v.insertNewline(nil)
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[1] as! BlockBox).currentParagraph().text, "")
        XCTAssertEqual((v.boxes[1] as! BlockBox).listMembership?.marker, .bullet)
    }

    func test_enterSplit_undoRestoresSingleBlockWithOriginalID() {
        let v = makeCanvas([ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")])])
        let um = UndoManager(); um.groupsByEvent = false
        v.undoManagerOverride = um
        caret(v, v.boxes[0].textStart + 2)
        um.beginUndoGrouping(); v.insertNewline(nil); um.endUndoGrouping()
        XCTAssertEqual(v.boxes.count, 2)
        um.undo()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha")
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
    }

    func test_enterAtBlockStart_insertsEmptyParagraphAbove() {
        let v = makeCanvas([ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")])])
        caret(v, v.boxes[0].textStart)
        v.insertNewline(nil)
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "")
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
        XCTAssertEqual((v.boxes[1] as! BlockBox).currentParagraph().text, "Alpha")
        XCTAssertEqual(v.head, v.boxes[1].textStart)
    }
}
