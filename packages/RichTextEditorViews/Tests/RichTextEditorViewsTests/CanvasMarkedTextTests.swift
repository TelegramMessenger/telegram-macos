import Colors
#if os(macOS)
import AppKit
#else
import Foundation
private typealias UndoManager = RichTextEditorViews.UndoManager
#endif
import PlatformServices
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasMarkedTextTests: AppKitTestCase {
    private let unspecifiedRange = NSRange(location: NSNotFound, length: 0)
    private let purple = PlatformColor(red: 0.5, green: 0, blue: 0.5)
    private let blue = PlatformColor(red: 0, green: 0, blue: 1)

    private func canvas(_ text: String = "") -> DocumentCanvasSession {
        let view = makeCanvas([para("body", text)], width: 400, height: 200)
        view.moveCaretToEnd()
        return view
    }

    private func text(_ view: DocumentCanvasSession) -> String {
        view.text(inGlobalRange: 0, view.documentSizeValue)
    }

    private func mark(_ string: String, in view: DocumentCanvasSession, selection: NSRange? = nil, replacement: NSRange? = nil) {
        view.view.setMarkedText(string, selectedRange: selection ?? NSRange(location: (string as NSString).length, length: 0), replacementRange: replacement ?? unspecifiedRange)
    }

    func testDeadKeyCommitReplacesAccent() {
        for (accent, letter) in [("˜", "ñ"), ("¨", "ö"), ("´", "é"), ("ˆ", "ê"), ("`", "è")] {
            let view = canvas()
            let start = view.head
            mark(accent, in: view)
            XCTAssertEqual(text(view), accent)
            XCTAssertTrue(view.hasMarkedText())
            XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 1))
            view.view.insertText(letter, replacementRange: unspecifiedRange)
            XCTAssertEqual(text(view), letter)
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
        view.view.insertText("你好", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "before 你好after")
        XCTAssertFalse(view.hasMarkedText())
    }

    func testRepeatedDraftAppearanceKeepsLiveCompositionAndSelection() {
        let view = canvas("ab")
        view.editorAppearance = EditorAppearance { $0.linkColor = purple; $0.codeAccent = blue }
        let start = view.firstRenderableGlobal() + 1
        view.setCaret(global: start)
        mark("ni", in: view, selection: NSRange(location: 1, length: 1))
        let block = view.boxes[0]

        view.editorAppearance = EditorAppearance { $0.linkColor = purple; $0.codeAccent = blue }

        XCTAssertTrue(view.boxes[0] === block)
        XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 2))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 1))
        view.view.insertText("你", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "a你b")
        XCTAssertEqual(view.head, start + 1)
    }

    func testChangedAppearanceRecolorsTheDraftWithoutMovingTheSelection() {
        let view = canvas("ab")
        let start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + 2, start)
        view.editorAppearance = EditorAppearance { $0.defaultForeground = purple }
        let text = view.boxes[0].textLayout.attributedString
        XCTAssertEqual(PlatformColor.attribute(text.attribute(.foregroundColor, at: 0, effectiveRange: nil)), purple)
        XCTAssertEqual(view.anchor, start + 2)
        XCTAssertEqual(view.head, start)
    }

    func testAppearanceChangeKeepsCompositionAndRecolorsCommittedText() {
        let view = canvas("ab")
        let start = view.firstRenderableGlobal() + 1
        view.setCaret(global: start)
        view.toggleBold()
        mark("ni", in: view, selection: NSRange(location: 1, length: 1))

        view.editorAppearance = EditorAppearance { $0.defaultForeground = purple }

        XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 2))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 1, length: 1))
        mark("你", in: view)
        view.view.insertText("你好", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "a你好b")
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 2, length: 0))
        XCTAssertFalse(view.hasMarkedText())
        let paragraph = view.boxes[0] as! BlockBox
        XCTAssertEqual(PlatformColor.attribute(paragraph.textLayout.attributedString.attribute(.foregroundColor, at: 1, effectiveRange: nil)), purple)
        XCTAssertEqual(paragraph.currentParagraph().runs.first { $0.text == "你好" }?.attributes.bold, true)
    }

    func testCancellingAfterAppearanceChangeRestoresOriginalSelection() {
        let view = canvas("before")
        let start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + 4, start + 1)
        mark("ka", in: view)
        view.editorAppearance = EditorAppearance { $0.defaultForeground = purple }
        view.cancelMarkedText()

        XCTAssertEqual(text(view), "before")
        XCTAssertEqual(view.anchor, start + 4)
        XCTAssertEqual(view.head, start + 1)
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertEqual(PlatformColor.attribute(view.boxes[0].textLayout.attributedString.attribute(.foregroundColor, at: 1, effectiveRange: nil)), purple)
    }

    #if os(macOS)
    func testDeleteCommandEndsComposition() throws {
        let view = canvas("prefix")
        let window = hostInWindow(view)
        defer { window.orderOut(nil) }
        mark("˜", in: view)
        let delete = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51))
        view.view.keyDown(with: delete)
        XCTAssertEqual(text(view), "prefix")
        XCTAssertFalse(view.hasMarkedText())
    }
    #endif

    func testCompositionReplacesSelectedTextAndPreservesSuffix() {
        let view = canvas("hello world")
        let start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + 4, start + 1)
        mark("¨", in: view)
        XCTAssertEqual(text(view), "h¨o world")
        view.view.insertText("ö", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "höo world")
        XCTAssertEqual(view.head, start + 2)
    }

    func testEscapeRestoresTheOriginalSelectionAfterMultipleMarkedUpdates() {
        let view = canvas("hello world")
        let start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + 4, start + 1)
        let originalBlocks = view.currentModelBlocks()

        mark("n", in: view)
        mark("ni", in: view)
        XCTAssertEqual(text(view), "hnio world")
        #if os(macOS)
        view.view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #else
        view.cancelMarkedText()
        #endif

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
        view.view.insertText("x", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "axb")
    }

    func testInputMethodCancellationRestoresReplacedText() {
        let view = canvas("hello world")
        let start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + 1, start + 4)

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
        view.view.insertText("", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "prefix")
        XCTAssertFalse(view.hasMarkedText())
    }

    func testUnmarkKeepsTextAndEndsReplacement() {
        let view = canvas()
        mark("˜", in: view)
        view.view.unmarkText()
        XCTAssertEqual(text(view), "˜")
        XCTAssertFalse(view.hasMarkedText())
        view.view.insertText("n", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "˜n")
    }

    func testUTF16MarkedRangeAndRelativeSelection() {
        let view = canvas("😀")
        let start = view.head
        view.view.setMarkedText(NSAttributedString(string: "😀ab"), selectedRange: NSRange(location: 2, length: 1), replacementRange: unspecifiedRange)
        XCTAssertEqual(view.view.markedRange(), NSRange(location: start, length: 4))
        XCTAssertEqual(view.view.selectedRange(), NSRange(location: start + 2, length: 1))
        view.view.insertText(NSAttributedString(string: "ö"), replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "😀ö")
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
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager
        manager.beginUndoGrouping()
        mark("˜", in: view)
        manager.endUndoGrouping()
        mark("n", in: view)
        view.view.insertText("ñ", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "prefix ñ")
        manager.undo()
        XCTAssertEqual(text(view), "prefix ")
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertFalse(manager.canUndo)
        manager.redo()
        XCTAssertEqual(text(view), "prefix ñ")
        XCTAssertFalse(view.hasMarkedText())
    }

    func testUndoDuringCompositionClearsMarkedState() {
        let view = canvas()
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager
        manager.beginUndoGrouping()
        mark("¨", in: view)
        manager.endUndoGrouping()
        manager.undo()
        XCTAssertEqual(text(view), "")
        XCTAssertFalse(view.hasMarkedText())
        manager.beginUndoGrouping()
        view.view.insertText("a", replacementRange: unspecifiedRange)
        manager.endUndoGrouping()
        XCTAssertEqual(text(view), "a")
    }

    func testUndoCompositionRestoresDirectionOfReplacedSelection() {
        let view = canvas("abcdef")
        let start = view.firstRenderableGlobal()
        view.selectedGlobalRange = (start + 5, start + 1)
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager
        manager.beginUndoGrouping()
        mark("n", in: view)
        manager.endUndoGrouping()
        mark("ni", in: view)
        view.view.insertText("你", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "a你f")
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
            let manager = UndoManager()
            manager.groupsByEvent = false
            view.undoManagerOverride = manager
            manager.beginUndoGrouping()
            view.view.insertText("the", replacementRange: NSRange(location: start, length: 3))
            manager.endUndoGrouping()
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
        let manager = UndoManager()
        manager.groupsByEvent = false
        view.undoManagerOverride = manager
        manager.beginUndoGrouping()
        mark("a", in: view, replacement: NSRange(location: view.firstRenderableGlobal(), length: 1))
        manager.endUndoGrouping()
        view.view.insertText("á", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "á word")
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
        view.view.insertText("x", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "xab˜")
        mark("¨", in: view)
        view.setParagraphs([ParagraphBlock(id: BlockID("replacement"), runs: [TextRun(text: "new")])], width: 400)
        view.moveCaretToEnd()
        XCTAssertFalse(view.hasMarkedText())
        view.view.insertText("!", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "new!")
    }

    #if os(macOS)
    func testLosingFocusEndsComposition() {
        let view = canvas()
        let window = hostInWindow(view)
        defer { window.orderOut(nil) }
        mark("¨", in: view)
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertEqual(text(view), "¨")
    }
    #endif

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
        view.view.insertText("ñ", replacementRange: unspecifiedRange)
        XCTAssertEqual(text(view), "ñ")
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
