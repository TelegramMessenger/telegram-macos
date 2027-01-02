import LoomCore; import XCTest
import Foundation
import LoomUI
@testable import InputView
@testable import ChatInputText

class InputUndoLimitTests: XCTestCase {
    func testUndoingTheFirstDraftRestoresThePlaceholderAndRedoHidesIt() throws {
        prepareEditors()
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 40))
        let container = input.containerView
        let original = Set(container.subviews.map(ObjectIdentifier.init))
        let draft = NSAttributedString(string: "hello")
        input.replaceContent(draft, selectedRange: NSMakeRange(draft.length, 0))
        input.placeholderString = LoomCoreTextBackend.Label(input: NSAttributedString(string: "Message", attributes: [.font: LoomFont.systemFont(ofSize: 14)]))
        XCTAssertEqual(Set(container.subviews.map(ObjectIdentifier.init)), original)

        input.textView.undo()

        XCTAssertEqual(input.attributedText.string, "")
        XCTAssertEqual(input.selectedRange, NSMakeRange(0, 0))
        let labels = container.subviews.filter { !original.contains(ObjectIdentifier($0)) }
        let label = try XCTUnwrap(labels.count == 1 ? labels.first as? any LoomPageView : nil)
        guard case let .record(first)? = label.runtime.value(of: "content")?.asList?.first else { return XCTFail() }
        XCTAssertEqual(first["text"]?.asString, "Message")
        XCTAssertGreaterThan(label.frame.width, 0)

        input.placeholderString = LoomCoreTextBackend.Label(input: NSAttributedString(string: ""))
        XCTAssertEqual(Set(container.subviews.map(ObjectIdentifier.init)), original)

        input.placeholderString = LoomCoreTextBackend.Label(input: NSAttributedString(string: "New message", attributes: [.font: LoomFont.systemFont(ofSize: 14)]))
        guard case let .record(updated)? = label.runtime.value(of: "content")?.asList?.first else { return XCTFail() }
        XCTAssertEqual(updated["text"]?.asString, "New message")
        XCTAssertIdentical(label.superview, container)
        input.textView.redo()

        XCTAssertEqual(input.attributedText.string, "hello")
        XCTAssertEqual(input.selectedRange, NSMakeRange(draft.length, 0))
        XCTAssertEqual(Set(container.subviews.map(ObjectIdentifier.init)), original)
    }

    func testABulletAndADashThatAppearWhileTypingAreStepsOfTheirOwn() {
        prepareEditors()
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 40)), steps = ["", "ok--", "ok—", "ok—\n- ", "ok—\n• ", "ok—\n• x"]
        for typed in ["o", "k", "-", "-", "\n", "-", " ", "x"] { input.textView.insertText(typed, replacementRange: input.selectedRange) }
        XCTAssertEqual(input.textView.string, steps.last)
        for step in steps.dropLast().reversed() {
            input.textView.undo()
            XCTAssertEqual(input.textView.string, step)
        }
        for step in steps.dropFirst() {
            input.textView.redo()
            XCTAssertEqual(input.textView.string, step)
            XCTAssertEqual(input.selectedRange, NSMakeRange(step.utf16.count, 0))
        }
    }

    func testTheCaretOfAnEmptyFieldStandsAtTheStartOfThePlaceholderWhereTheFirstLetterAppears() throws {
        prepareEditors()
        for rightToLeft in [false, true] {
            let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 40)), container = input.containerView, before = container.subviews
            func inField(_ rect: CGRect) -> CGRect { container.convert(rect, from: input.textView.surface as? any LoomPageView) }
            input.rightToLeftInterface = rightToLeft
            input.placeholderString = LoomCoreTextBackend.Label(input: NSAttributedString(string: "Message", attributes: [.font: LoomFont.systemFont(ofSize: 14)]))
            input.updateLayout(size: CGSize(width: 300, height: 40), textHeight: input.textHeightForWidth(300))
            let label = try XCTUnwrap(container.subviews.first { !before.contains($0) }).frame.insetBy(dx: 2, dy: 3)
            let caret = inField(input.textView.caretRect(at: 0))
            XCTAssertEqual(rightToLeft ? caret.maxX : caret.minX, rightToLeft ? label.maxX : label.minX)
            input.textView.insertText("M", replacementRange: input.selectedRange)
            XCTAssertEqual(input.textView.surface.frame.minX, 0)
            if !rightToLeft { XCTAssertEqual(inField(input.textView.layout.rect(of: NSRange(location: 0, length: 1))).minX, label.minX) }
            input.textView.insertText("", replacementRange: NSRange(location: 0, length: 1))
            XCTAssertEqual(inField(input.textView.caretRect(at: 0)), caret)
        }
    }

    #if os(macOS)
    func testInputUndoKeepsAtMostFiftyLevelsAndClears() {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 40))
        guard let undo = input.textView.undoManager else { return XCTFail("no undo manager") }
        XCTAssertEqual(undo.levelsOfUndo, 50)
        undo.groupsByEvent = false
        for i in 0 ..< 80 {
            undo.beginUndoGrouping()
            undo.registerUndo(withTarget: self) { _ in _ = i }
            undo.endUndoGrouping()
        }
        for _ in 0 ..< 50 { XCTAssertTrue(undo.canUndo); undo.undo() }
        XCTAssertFalse(undo.canUndo)
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { _ in }
        undo.endUndoGrouping()
        input.removeAllUndoActions()
        XCTAssertFalse(undo.canUndo)
    }
    #endif
}
