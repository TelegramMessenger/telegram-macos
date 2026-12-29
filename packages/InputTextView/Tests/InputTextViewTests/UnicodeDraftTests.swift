import Foundation
import InputView
import LoomCore
import XCTest
@testable import InputTextView

class InputEditorTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }
}

final class UnicodeDraftTests: InputEditorTestCase {
    func testReplacingEquivalentTextMovesTheCaretToTheCorrectUTF16Offset() {
        let editor = InputEditingSession(size: CGSize(width: 300, height: 80))
        for text in ["éZ", "e\u{301}Z", "éZ"] {
            let end = text.utf16.count
            editor.set(ChatTextInputState(inputText: text, selectionRange: end ..< end, attributes: []))
            XCTAssertEqual(Array(editor.string().utf16), Array(text.utf16))
            XCTAssertEqual(editor.selectedRange, NSRange(location: end, length: 0))
            XCTAssertEqual(editor.inputTextState.selectionRange, editor.interactions.presentation.selectionRange)
        }
    }

    func testRichControlReceivesAndPublishesExactText() throws {
        func field(_ text: String) throws -> Element {
            let props = [Prop(.text, .constant(.string(text))), Prop(.rich, .constant(.record([:])))]
            return try XCTUnwrap(LoomRustSession(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        }

        let composed = "éZ"
        let decomposed = "e\u{301}Z"
        let initial = try field(composed)
        var updates: [Value] = []
        let control = LoomRichInputControl(initial, changed: { updates.append($0) })
        control.view.frame = CGRect(x: 0, y: 0, width: 300, height: 80)
        control.update(initial, theme: .light, animated: false)
        let view = try XCTUnwrap(control.focusTarget.flatMap(ChatInputTextView.owner(of:))?.textView)
        view.history.undo()
        XCTAssertEqual(Array(view.string.utf16), Array(composed.utf16))
        control.update(try field(decomposed), theme: .light, animated: false)
        XCTAssertEqual(Array(view.string.utf16), Array(decomposed.utf16))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertTrue(updates.isEmpty)
        view.insertText(composed, replacementRange: NSRange(location: 0, length: view.string.utf16.count))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
        XCTAssertEqual(updates.count, 1)
        guard case let .record(record)? = updates.last else { return XCTFail() }
        XCTAssertEqual(Array(try XCTUnwrap(record["text"]?.asString).utf16), Array(composed.utf16))
        while view.history.canUndo { view.history.undo() }
        XCTAssertEqual(Array(view.string.utf16), Array(composed.utf16))
    }
}
