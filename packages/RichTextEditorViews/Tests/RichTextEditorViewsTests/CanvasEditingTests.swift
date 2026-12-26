import XCTest
import Foundation
@testable import RichTextEditorViews
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasEditingTests: AppKitTestCase {
    private func canvas(_ texts: [String]) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs(texts.enumerated().map {
            ParagraphBlock(id: BlockID("p\($0.offset)"), runs: [TextRun(text: $0.element)])
        }, width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 300); v.layoutSubtreeIfNeeded()
        return v
    }

    func testTypingAtParagraphEdgesBetweenButtonRowsKeepsFormattingAndUndo() throws {
        for offset in [0, 1, 3] {
            let view = DocumentCanvasSession()
            view.setBlocks([
                .buttonRow(ButtonRowBlock(id: BlockID("before"))),
                .paragraph(ParagraphBlock(id: BlockID("body"), runs: [TextRun(text: "A😀")])),
                .buttonRow(ButtonRowBlock(id: BlockID("after")))
            ], width: 300)
            let manager = UndoManager()
            manager.groupsByEvent = false
            view.undoManagerOverride = manager
            let original = view.currentModelBlocks()
            let start = view.boxes[1].textStart + offset
            view.setCaret(global: start)
            view.toggleBold()
            manager.beginUndoGrouping()
            view.view.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
            manager.endUndoGrouping()

            let paragraph = try XCTUnwrap(view.boxes[1] as? BlockBox).currentParagraph()
            XCTAssertEqual(paragraph.text, ("A😀" as NSString).replacingCharacters(in: NSRange(location: offset, length: 0), with: "é"))
            XCTAssertEqual(paragraph.runs.first { $0.text == "é" }?.attributes.bold, true)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 0))
            XCTAssertEqual(view.currentModelBlocks().first, original.first)
            XCTAssertEqual(view.currentModelBlocks().last, original.last)
            manager.undo()
            XCTAssertEqual(view.currentModelBlocks(), original)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: 0))
        }
    }

    func testTypingAndDeletingRunsUndoToTheirOwnTextAndCaret() {
        let view = canvas(["Alpha", "Beta"])
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager
        view.moveCaretToEnd()
        let start = view.head
        let original = view.currentModelBlocks()

        manager.beginUndoGrouping()
        view.commitText("a")
        manager.endUndoGrouping()
        view.commitText("b")
        view.commitText("c")
        let typed = view.currentModelBlocks()
        XCTAssertEqual(view.head, start + 3)
        manager.beginUndoGrouping()
        view.performDeleteBackward()
        manager.endUndoGrouping()
        view.performDeleteBackward()
        let deleted = view.currentModelBlocks()
        XCTAssertEqual(view.head, start + 1)

        manager.undo()
        XCTAssertEqual(view.currentModelBlocks(), typed)
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 3, length: 0))
        manager.undo()
        XCTAssertEqual(view.currentModelBlocks(), original)
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: 0))
        XCTAssertFalse(manager.canUndo)
        manager.redo()
        XCTAssertEqual(view.currentModelBlocks(), typed)
        manager.redo()
        XCTAssertEqual(view.currentModelBlocks(), deleted)
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 0))
    }

    func test_undoRedo_ofTyping_onCanvas() {
        let v = canvas(["Alpha", "Beta"])
        caret(v, v.boxes[0].textStart + 5)
        let um = withUndo(v) { v.commitText("!") }
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha!")
        um.undo()
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha")
        XCTAssertEqual(v.head, v.boxes[0].textStart + 5)
        um.redo()
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Alpha!")
        XCTAssertEqual(v.head, v.boxes[0].textStart + 6)
    }

    func test_crossBlockSelectionEdits_mergeEndpoints() {
        for (texts, last, typed, expected) in [(["Alpha", "Beta", "Gamma"], 1, "", ["Alta", "Gamma"]), (["Alpha", "Beta", "Gamma"], 2, "", ["Almma"]),
                                               (["Alpha", "Beta"], 1, "X", ["AlXta"])] {
            let v = canvas(texts)
            v.anchor = v.boxes[0].textStart + 2
            v.head = v.boxes[last].textStart + 2
            if typed.isEmpty { v.performDeleteBackward() } else { v.commitText(typed) }
            XCTAssertEqual(v.boxes.map { ($0 as! BlockBox).currentParagraph().text }, expected)
            XCTAssertEqual(v.boxes[0].id, BlockID("p0"))
            XCTAssertEqual(v.head, v.boxes[0].textStart + 2 + typed.count)
        }
    }

    func test_undo_ofCrossBlockDelete_restoresAllBlocks() {
        let v = canvas(["Alpha", "Beta"])
        v.anchor = v.boxes[0].textStart + 2; v.head = v.boxes[1].textStart + 2
        let um = withUndo(v) { v.performDeleteBackward() }
        XCTAssertEqual(v.boxes.count, 1)
        um.undo()
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual(v.boxes.map { ($0 as! BlockBox).currentParagraph().text }, ["Alpha", "Beta"])
        XCTAssertEqual(v.boxes.map { $0.id }, [BlockID("p0"), BlockID("p1")])
        XCTAssertEqual(v.anchor, v.boxes[0].textStart + 2)
        XCTAssertEqual(v.head, v.boxes[1].textStart + 2)
    }

    func test_deleteSelectionToEndOfDocument_viaSnapping() {
        let v = canvas(["Alpha", "Beta"])
        v.anchor = v.boxes[0].textStart + 2
        v.head = v.documentSize
        v.performDeleteBackward()
        XCTAssertEqual(v.boxes.count, 1)
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().text, "Al")
    }
    func test_typingOrPastingOverAWholeQuoteKeepsTheText() {
        let v = makeCanvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [para("p", "Hello")]))])
        v.selectAllText(); v.commitText("apple")
        XCTAssertEqual(v.text(inGlobalRange: 0, v.documentSize), "apple")
        v.selectAllText(); v.insertFragment([para("x", "pear")])
        XCTAssertEqual(v.text(inGlobalRange: 0, v.documentSize), "pear")
    }
}
