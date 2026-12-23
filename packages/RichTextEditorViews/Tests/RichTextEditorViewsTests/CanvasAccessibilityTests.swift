import Foundation
import XCTest
@testable import RichTextEditorViews

@available(macOS 12, *)
final class CanvasAccessibilityTests: XCTestCase {
    private func canvas(_ texts: [String]) -> DocumentCanvasSession {
        makeCanvas(texts.enumerated().map { index, text in para("p\(index)", text) }, height: 400)
    }

    func testCanvasIsATextAreaWithTheDocumentText() {
        let v = canvas(["Hello", "World"])
        XCTAssertTrue(v.view.isAccessibilityElement())
        XCTAssertEqual(v.view.accessibilityRole(), .textArea)
        XCTAssertEqual(v.view.accessibilityValue() as? String, "Hello\nWorld")
        XCTAssertEqual(v.view.accessibilityNumberOfCharacters(), 11)
        XCTAssertEqual(v.view.accessibilityLabel(), "Text Editor")
        v.view.setAccessibilityLabel("Article")
        XCTAssertEqual(v.view.accessibilityLabel(), "Article")
    }

    func testSelectionMapsBetweenFlatTextAndDocumentPositions() {
        let v = canvas(["Hello", "World"])
        v.view.setAccessibilitySelectedTextRange(NSRange(location: 6, length: 5))
        XCTAssertEqual(v.view.accessibilitySelectedText(), "World")
        XCTAssertEqual(v.view.accessibilitySelectedTextRange(), NSRange(location: 6, length: 5))
        XCTAssertEqual(v.view.accessibilityInsertionPointLineNumber(), 1)
        v.view.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 0))
        XCTAssertEqual(v.view.accessibilitySelectedTextRange(), NSRange(location: 2, length: 0))
        XCTAssertEqual(v.view.accessibilityInsertionPointLineNumber(), 0)
    }

    func testSelectionAfterEmojiUsesUTF16Offsets() {
        let first = "A😀", second = "B🚀"
        let v = canvas([first, second])
        let range = NSRange(location: first.utf16.count + 1, length: second.utf16.count)
        v.view.setAccessibilitySelectedTextRange(range)
        XCTAssertEqual(v.view.selectedRange(), NSRange(location: v.boxes[1].textStart, length: second.utf16.count))
        XCTAssertEqual(v.view.accessibilitySelectedTextRange(), range)
        XCTAssertEqual(v.view.accessibilitySelectedText(), second)
        XCTAssertEqual(v.view.accessibilityLine(for: range.location - 1), 0)
        XCTAssertEqual(v.view.accessibilityLine(for: range.location), 1)
        XCTAssertEqual(v.view.accessibilityRange(forLine: 1), range)
    }

    func testLinesFollowParagraphs() {
        let v = canvas(["One", "Two words", "Three"])
        XCTAssertEqual(v.view.accessibilityLine(for: 0), 0)
        XCTAssertEqual(v.view.accessibilityLine(for: 4), 1)
        XCTAssertEqual(v.view.accessibilityLine(for: 14), 2)
        XCTAssertEqual(v.view.accessibilityRange(forLine: 1), NSRange(location: 4, length: 9))
        XCTAssertEqual(v.view.accessibilityString(for: NSRange(location: 4, length: 3)), "Two")
    }

    func testTypingUpdatesTheValue() {
        let v = canvas(["Hi"])
        v.view.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 0))
        v.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(v.view.accessibilityValue() as? String, "Hi!")
        XCTAssertEqual(v.view.accessibilitySelectedTextRange(), NSRange(location: 3, length: 0))
    }

    func testCanvasHasNoParentOutsideAWindow() {
        let editor = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        XCTAssertNil(editor.canvas.view.accessibilityParent())
    }
}
