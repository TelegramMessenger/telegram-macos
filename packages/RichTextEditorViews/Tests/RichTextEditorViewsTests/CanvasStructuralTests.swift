import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasStructuralTests: AppKitTestCase {
    private func paragraphs(_ blocks: Block..., at index: Int = 0, offset: Int = 0) -> DocumentCanvasSession {
        let view = makeCanvas(blocks, width: 300, height: 300)
        caret(view, view.boxes[index].textStart + offset)
        return view
    }

    func test_backspaceAtBlockStart_mergesIntoPrevious() {
        let v = paragraphs(para("a", "Alpha"), para("b", "Beta"), at: 1)
        v.performDeleteBackward()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "AlphaBeta")
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
        XCTAssertEqual(v.head, v.boxes[0].textStart + 5)
    }

    func test_backspaceAtVeryStart_isNoOp() {
        let v = paragraphs(para("a", "Alpha"))
        v.performDeleteBackward()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha")
    }

    func test_backspaceMerge_undoRestoresTwoBlocks() {
        let v = paragraphs(para("a", "Alpha", style: .heading1), para("b", "Beta"), at: 1)
        let um = withUndo(v) { v.performDeleteBackward() }
        XCTAssertEqual(v.boxes.count, 1)
        um.undo()
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[0] as! BlockBox).style, .heading1)
        XCTAssertEqual(v.boxes.map { $0.id }, [BlockID("a"), BlockID("b")])
    }

    func test_enterSplitsParagraph_intoTwoBlocks() {
        let v = paragraphs(para("a", "Alpha"), para("b", "Beta"), offset: 2)
        v.insertNewline(nil)
        XCTAssertEqual(v.boxes.count, 3)
        XCTAssertEqual(v.currentParagraphs().map(\.text), ["Al", "pha", "Beta"])
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
        XCTAssertNotEqual(v.boxes[1].id, BlockID("a"))
        XCTAssertEqual(v.head, v.boxes[1].textStart)
    }

    func test_enterAtEnd_appendsEmptyParagraph_inheritingList() {
        let v = paragraphs(para("a", "Item", list: ListMembership(marker: .bullet)), offset: 4)
        v.insertNewline(nil)
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[1] as! BlockBox).currentParagraph().text, "")
        XCTAssertEqual((v.boxes[1] as! BlockBox).listMembership?.marker, .bullet)
    }

    func test_enterSplit_undoRestoresSingleBlockWithOriginalID() {
        let v = paragraphs(para("a", "Alpha"), offset: 2)
        let um = withUndo(v) { v.insertNewline(nil) }
        XCTAssertEqual(v.boxes.count, 2)
        um.undo()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha")
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
    }

    func test_enterAtBlockStart_insertsEmptyParagraphAbove() {
        let v = paragraphs(para("a", "Alpha"))
        v.insertNewline(nil)
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual(v.currentParagraphs().map(\.text), ["", "Alpha"])
        XCTAssertEqual(v.boxes[0].id, BlockID("a"))
        XCTAssertEqual(v.head, v.boxes[1].textStart)
    }
}
