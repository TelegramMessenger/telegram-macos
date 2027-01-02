import XCTest
import Foundation
@testable import RichTextEditorViews
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasEditingTests: AppKitTestCase {
    func testTypingAtParagraphEdgesBetweenButtonRowsKeepsFormattingAndUndo() throws {
        for offset in [0, 1, 3] {
            let view = makeCanvas([
                .buttonRow(ButtonRowBlock(id: BlockID("before"))),
                .paragraph(ParagraphBlock(id: BlockID("body"), runs: [TextRun(text: "A😀")])),
                .buttonRow(ButtonRowBlock(id: BlockID("after")))
            ], width: 300)
            let manager = undoManager(view)
            let original = view.currentModelBlocks()
            let start = view.boxes[1].textStart + offset
            view.setCaret(global: start)
            view.toggleBold()
            edit(manager) { view.view.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0)) }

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
        let manager = undoManager(view)
        view.moveCaretToEnd()
        let start = view.head
        let original = view.currentModelBlocks()

        edit(manager) { view.commitText("a") }
        view.commitText("b")
        view.commitText("c")
        let typed = view.currentModelBlocks()
        XCTAssertEqual(view.head, start + 3)
        edit(manager) { view.performDeleteBackward() }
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
}
