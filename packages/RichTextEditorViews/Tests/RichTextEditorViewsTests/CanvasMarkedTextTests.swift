import Colors
import Foundation
import PlatformServices
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasMarkedTextTests: AppKitTestCase {
    private let unspecifiedRange = NSRange(location: NSNotFound, length: 0)

    private func canvas(_ text: String = "") -> DocumentCanvasSession {
        let view = makeCanvas([para("body", text)], width: 400, height: 200)
        view.moveCaretToEnd()
        return view
    }

    private func selected(_ text: String, from anchor: Int, to head: Int) -> (DocumentCanvasSession, Int) {
        let view = canvas(text), start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + anchor, start + head)
        return (view, start)
    }

    private func text(_ view: DocumentCanvasSession) -> String {
        view.text(inGlobalRange: 0, view.documentSizeValue)
    }

    private func mark(_ string: String, in view: DocumentCanvasSession, selection: NSRange? = nil, replacement: NSRange? = nil) {
        view.view.setMarkedText(string, selectedRange: selection ?? NSRange(location: (string as NSString).length, length: 0), replacementRange: replacement ?? unspecifiedRange)
    }

    private func assertSettled(_ view: DocumentCanvasSession, _ expected: String, line: UInt = #line) {
        XCTAssertEqual(text(view), expected, line: line)
        XCTAssertFalse(view.hasMarkedText(), line: line)
    }

    private func commit(_ string: Any, in view: DocumentCanvasSession, gives expected: String, line: UInt = #line) {
        view.view.insertText(string, replacementRange: unspecifiedRange)
        assertSettled(view, expected, line: line)
    }

    func testDeadKeyCommitReplacesAccent() {
        for (accent, letter) in [("˜", "ñ"), ("¨", "ö"), ("´", "é"), ("ˆ", "ê"), ("`", "è")] {
            let view = canvas()
            let start = view.head
            mark(accent, in: view)
            XCTAssertEqual(text(view), accent)
            XCTAssertTrue(view.hasMarkedText())
            XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 1))
            commit(letter, in: view, gives: letter)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 0))
            XCTAssertFalse(view.hasMarkedText())
            XCTAssertEqual(view.view.markedRange(), unspecifiedRange)
        }
    }

    func testMarkedUpdatesReplaceTheWholeComposition() {
        let view = canvas("before after")
        let start = view.firstRenderableGlobal() + 7
        view.setCaret(global: start)
        mark("n", in: view)
        mark("ni", in: view, selection: NSRange(location: 1, length: 1))
        XCTAssertEqual(text(view), "before niafter")
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 1))
        mark("你", in: view)
        XCTAssertEqual(text(view), "before 你after")
        commit("你好", in: view, gives: "before 你好after")
    }

    func testRepeatedDraftAppearanceKeepsLiveCompositionAndSelection() {
        let view = canvas("ab")
        view.editorAppearance = EditorAppearance { $0.linkColor = .purple; $0.codeAccent = .blue }
        let start = view.firstRenderableGlobal() + 1
        view.setCaret(global: start)
        mark("ni", in: view, selection: NSRange(location: 1, length: 1))
        let block = view.boxes[0]

        view.editorAppearance = EditorAppearance { $0.linkColor = .purple; $0.codeAccent = .blue }

        XCTAssertTrue(view.boxes[0] === block)
        XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 2))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 1))
        commit("你", in: view, gives: "a你b")
        XCTAssertEqual(view.head, start + 1)
    }

    func testChangedAppearanceRecolorsTheDraftWithoutMovingTheSelection() {
        let (view, start) = selected("ab", from: 2, to: 0)
        view.editorAppearance = EditorAppearance { $0.defaultForeground = .purple }
        let text = view.boxes[0].textLayout.attributedString
        XCTAssertEqual(PlatformColor.attribute(text.attribute(.foregroundColor, at: 0, effectiveRange: nil)), .purple)
        XCTAssertEqual(view.anchor, start + 2)
        XCTAssertEqual(view.head, start)
    }

    func testAppearanceChangeKeepsCompositionAndRecolorsCommittedText() {
        let view = canvas("ab")
        let start = view.firstRenderableGlobal() + 1
        view.setCaret(global: start)
        view.toggleBold()
        mark("ni", in: view, selection: NSRange(location: 1, length: 1))

        view.editorAppearance = EditorAppearance { $0.defaultForeground = .purple }

        XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 2))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 1))
        mark("你", in: view)
        commit("你好", in: view, gives: "a你好b")
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 2, length: 0))
        XCTAssertFalse(view.hasMarkedText())
        let paragraph = view.boxes[0] as! BlockBox
        XCTAssertEqual(PlatformColor.attribute(paragraph.textLayout.attributedString.attribute(.foregroundColor, at: 1, effectiveRange: nil)), .purple)
        XCTAssertEqual(paragraph.currentParagraph().runs.first { $0.text == "你好" }?.attributes.bold, true)
    }

    func testCancellingAfterAppearanceChangeRestoresOriginalSelection() {
        let (view, start) = selected("before", from: 4, to: 1)
        mark("ka", in: view)
        view.editorAppearance = EditorAppearance { $0.defaultForeground = .purple }
        view.cancelMarkedText()

        XCTAssertEqual(text(view), "before")
        XCTAssertEqual(view.anchor, start + 4)
        XCTAssertEqual(view.head, start + 1)
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertEqual(PlatformColor.attribute(view.boxes[0].textLayout.attributedString.attribute(.foregroundColor, at: 1, effectiveRange: nil)), .purple)
    }

    func testDeleteCommandEndsComposition() {
        let view = canvas("prefix")
        let window = hostInWindow(view)
        defer { window.orderOut(nil) }
        mark("˜", in: view)
        let delete = keyEvent("\u{7f}", code: 51, in: window)
        view.view.keyDown(with: delete)
        assertSettled(view, "prefix")
    }

    func testCompositionReplacesSelectedTextAndPreservesSuffix() {
        let (view, start) = selected("hello world", from: 4, to: 1)
        mark("¨", in: view)
        XCTAssertEqual(text(view), "h¨o world")
        commit("ö", in: view, gives: "höo world")
        XCTAssertEqual(view.head, start + 2)
    }

    func testEscapeRestoresTheOriginalSelectionAfterMultipleMarkedUpdates() {
        let (view, start) = selected("hello world", from: 4, to: 1)
        let originalBlocks = view.currentModelBlocks()

        mark("n", in: view)
        mark("ni", in: view)
        XCTAssertEqual(text(view), "hnio world")
        XCTAssertTrue(view.performCommand("cancelOperation:"))

        XCTAssertEqual(view.currentModelBlocks(), originalBlocks)
        XCTAssertEqual(text(view), "hello world")
        XCTAssertEqual(view.anchor, start + 4)
        XCTAssertEqual(view.head, start + 1)
        XCTAssertFalse(view.hasMarkedText())
    }

    func testExplicitReplacementRangeTakesPriority() {
        let view = canvas("teh word")
        let start = view.firstRenderableGlobal()
        view.view.insertText("the", replacementRange: NSRange(location: start, length: 3))
        XCTAssertEqual(text(view), "the word")
        view.moveCaretToEnd()
        mark("¨", in: view, replacement: NSRange(location: start + 5, length: 1))
        XCTAssertEqual(text(view), "the w¨rd")
        view.view.insertText("ö", replacementRange: view.view.markedRange())
        XCTAssertEqual(text(view), "the wörd")
    }

    func testEmptyMarkedTextCancelsWithoutDeletingNeighbors() {
        let view = canvas("ab")
        let start = view.firstRenderableGlobal() + 1
        view.setCaret(global: start)
        mark("˜", in: view)
        mark("", in: view)
        XCTAssertEqual(text(view), "ab")
        XCTAssertEqual(view.head, start)
        XCTAssertFalse(view.hasMarkedText())
        commit("x", in: view, gives: "axb")
    }

    func testInputMethodCancellationRestoresReplacedText() {
        let (view, start) = selected("hello world", from: 1, to: 4)

        mark("ni", in: view)
        XCTAssertEqual(text(view), "hnio world")
        mark("", in: view)

        XCTAssertEqual(text(view), "hello world")
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 3))
        XCTAssertFalse(view.hasMarkedText())
    }

    func testEmptyCommitRemovesMarkedText() {
        let view = canvas("prefix")
        mark("¨", in: view)
        commit("", in: view, gives: "prefix")
    }

    func testUnmarkKeepsTextAndEndsReplacement() {
        let view = canvas()
        mark("˜", in: view)
        view.view.unmarkText()
        assertSettled(view, "˜")
        commit("n", in: view, gives: "˜n")
    }

    func testUTF16MarkedRangeAndRelativeSelection() {
        let view = canvas("😀")
        let start = view.head
        view.view.setMarkedText(NSAttributedString(string: "😀ab"), selectedRange: NSRange(location: 2, length: 1), replacementRange: unspecifiedRange)
        XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 4))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 2, length: 1))
        commit(NSAttributedString(string: "ö"), in: view, gives: "😀ö")
        XCTAssertEqual(view.head, start + 1)
    }

    func testMarkedSelectionIsClampedToComposition() {
        let view = canvas()
        mark("ni", in: view, selection: NSRange(location: 20, length: Int.max))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: NSMaxRange(view.view.markedRange()), length: 0))
        mark("ni", in: view, selection: NSRange(location: 0, length: Int.max))
        XCTAssertEqual(view.view.selectedRange(), view.view.markedRange())
    }

    func testUndoRedoDoesNotRestoreIntermediateAccents() {
        let view = canvas("prefix ")
        let manager = undoManager(view)
        edit(manager) { mark("˜", in: view) }
        mark("n", in: view)
        commit("ñ", in: view, gives: "prefix ñ")
        manager.undo()
        assertSettled(view, "prefix ")
        XCTAssertFalse(manager.canUndo)
        manager.redo()
        assertSettled(view, "prefix ñ")
    }

    func testUndoDuringCompositionClearsMarkedState() {
        let view = canvas()
        let manager = undoManager(view)
        edit(manager) { mark("¨", in: view) }
        manager.undo()
        assertSettled(view, "")
        edit(manager) { view.view.insertText("a", replacementRange: unspecifiedRange) }
        XCTAssertEqual(text(view), "a")
    }

    func testUndoCompositionRestoresDirectionOfReplacedSelection() {
        let (view, start) = selected("abcdef", from: 5, to: 1)
        let manager = undoManager(view)
        edit(manager) { mark("n", in: view) }
        mark("ni", in: view)
        commit("你", in: view, gives: "a你f")
        manager.undo()
        XCTAssertEqual(text(view), "abcdef")
        XCTAssertEqual(view.anchor, start + 5)
        XCTAssertEqual(view.head, start + 1)
        XCTAssertFalse(manager.canUndo)
        manager.redo()
        XCTAssertEqual(text(view), "a你f")
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 2, length: 0))
    }

    func testUndoDirectReplacementRestoresOriginalCaretAndSelection() {
        for reversedSelection in [false, true] {
            let view = canvas("teh word")
            let start = view.firstRenderableGlobal()
            let end = view.head
            if reversedSelection {
                view.selectedGlobalRange = (end, start + 4)
            }
            let manager = undoManager(view)
            edit(manager) { view.view.insertText("the", replacementRange: NSRange(location: start, length: 3)) }
            XCTAssertEqual(text(view), "the word")
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 3, length: 0))
            manager.undo()
            XCTAssertEqual(text(view), "teh word")
            XCTAssertEqual(view.anchor, end)
            XCTAssertEqual(view.head, reversedSelection ? start + 4 : end)
            manager.redo()
            XCTAssertEqual(text(view), "the word")
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 3, length: 0))
        }
    }

    func testUndoMarkedReplacementRestoresCaretOutsideReplacement() {
        let view = canvas("a word")
        let end = view.head
        let manager = undoManager(view)
        edit(manager) { mark("a", in: view, replacement: NSRange(location: view.firstRenderableGlobal(), length: 1)) }
        commit("á", in: view, gives: "á word")
        manager.undo()
        XCTAssertEqual(text(view), "a word")
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0))
        XCTAssertFalse(view.hasMarkedText())
    }

    func testCaretMoveAndDocumentReplacementEndComposition() {
        let view = canvas("ab")
        mark("˜", in: view)
        view.setCaret(global: view.firstRenderableGlobal())
        XCTAssertFalse(view.hasMarkedText())
        commit("x", in: view, gives: "xab˜")
        mark("¨", in: view)
        view.setParagraphs([ParagraphBlock(id: BlockID("replacement"), runs: [TextRun(text: "new")])], width: 400)
        view.moveCaretToEnd()
        XCTAssertFalse(view.hasMarkedText())
        commit("!", in: view, gives: "new!")
    }

    func testLosingFocusEndsComposition() {
        let view = canvas()
        let window = hostInWindow(view)
        defer { window.orderOut(nil) }
        mark("¨", in: view)
        XCTAssertTrue(window.makeFirstResponder(nil))
        assertSettled(view, "¨")
    }

    func testCompositionPreservesPendingFormatting() {
        let view = canvas()
        view.toggleBold()
        mark("˜", in: view)
        mark("n", in: view)
        view.view.insertText("ñ", replacementRange: unspecifiedRange)
        let paragraph = (view.boxes[0] as! BlockBox).currentParagraph()
        XCTAssertEqual(paragraph.runs.map(\.text).joined(), "ñ")
        XCTAssertTrue(paragraph.runs.allSatisfy { $0.attributes.bold })
    }

    func testCompositionAfterFormattedTextKeepsAttributes() {
        let view = canvas()
        view.setParagraphs([ParagraphBlock(id: BlockID("bold"), runs: [TextRun(text: "bold ", attributes: CharacterAttributes(bold: true))])], width: 400)
        view.moveCaretToEnd()
        mark("¨", in: view)
        view.view.insertText("ö", replacementRange: unspecifiedRange)
        let paragraph = (view.boxes[0] as! BlockBox).currentParagraph()
        XCTAssertEqual(paragraph.runs.map(\.text).joined(), "bold ö")
        XCTAssertTrue(paragraph.runs.allSatisfy { $0.attributes.bold })
    }

    func testCompositionInsertsAtMediaGap() {
        let view = canvas()
        view.insertMediaBlock(kind: .image, mediaID: "image")
        let image = view.boxes.first { $0 is MediaBlockBox }!
        view.setCaret(global: image.nodeStart)
        mark("˜", in: view)
        let range = view.view.markedRange()
        XCTAssertEqual(view.text(inGlobalRange: range.location, NSMaxRange(range)), "˜")
        commit("ñ", in: view, gives: "ñ")
        XCTAssertNotNil(view.boxes.first { $0 is MediaBlockBox })
    }

    func testCompositionInsideTableCellKeepsOtherCell() {
        let view = canvas()
        view.setBlocks([.table(TableBlock(id: BlockID("table"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)], rows: [Row(id: BlockID("row"), cells: [
            Cell(id: BlockID("left"), blocks: [para("left-text", "ab")]),
            Cell(id: BlockID("right"), blocks: [para("right-text", "keep")])
        ])]))], width: 400)
        let region = view.allLeafRegions().first { $0.ref == .paragraph(BlockID("left-text")) }!
        view.setCaret(global: region.globalStart + 1)
        mark("¨", in: view)
        view.view.insertText("ö", replacementRange: unspecifiedRange)
        XCTAssertEqual(view.allLeafRegions().first { $0.ref == .paragraph(BlockID("left-text")) }?.layout.attributedString.string, "aöb")
        XCTAssertEqual(view.allLeafRegions().first { $0.ref == .paragraph(BlockID("right-text")) }?.layout.attributedString.string, "keep")
    }
}
