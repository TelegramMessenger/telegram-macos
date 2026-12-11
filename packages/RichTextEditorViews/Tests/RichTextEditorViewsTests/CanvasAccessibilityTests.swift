#if canImport(AppKit)
import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasAccessibilityTests: XCTestCase {
    private func canvas(_ texts: [String]) -> DocumentCanvasView {
        let v = DocumentCanvasView()
        v.setBlocks(texts.enumerated().map { index, text in
            .paragraph(ParagraphBlock(id: BlockID("p\(index)"), runs: [TextRun(text: text)]))
        }, width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        v.layoutSubtreeIfNeeded()
        return v
    }

    func testCanvasIsATextAreaWithTheDocumentText() {
        let v = canvas(["Hello", "World"])
        XCTAssertTrue(v.isAccessibilityElement())
        XCTAssertEqual(v.accessibilityRole(), .textArea)
        XCTAssertEqual(v.accessibilityValue() as? String, "Hello\nWorld")
        XCTAssertEqual(v.accessibilityNumberOfCharacters(), 11)
        XCTAssertEqual(v.accessibilityLabel(), "Text Editor")
        v.setAccessibilityLabel("Article")
        XCTAssertEqual(v.accessibilityLabel(), "Article")
    }

    func testSelectionMapsBetweenFlatTextAndDocumentPositions() {
        let v = canvas(["Hello", "World"])
        v.setAccessibilitySelectedTextRange(NSRange(location: 6, length: 5))
        XCTAssertEqual(v.accessibilitySelectedText(), "World")
        XCTAssertEqual(v.accessibilitySelectedTextRange(), NSRange(location: 6, length: 5))
        XCTAssertEqual(v.accessibilityInsertionPointLineNumber(), 1)
        v.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 0))
        XCTAssertEqual(v.accessibilitySelectedTextRange(), NSRange(location: 2, length: 0))
        XCTAssertEqual(v.accessibilityInsertionPointLineNumber(), 0)
    }

    func testLinesFollowParagraphs() {
        let v = canvas(["One", "Two words", "Three"])
        XCTAssertEqual(v.accessibilityLine(for: 0), 0)
        XCTAssertEqual(v.accessibilityLine(for: 4), 1)
        XCTAssertEqual(v.accessibilityLine(for: 14), 2)
        XCTAssertEqual(v.accessibilityRange(forLine: 1), NSRange(location: 4, length: 9))
        XCTAssertEqual(v.accessibilityString(for: NSRange(location: 4, length: 3)), "Two")
    }

    func testTypingUpdatesTheValue() {
        let v = canvas(["Hi"])
        v.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 0))
        v.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(v.accessibilityValue() as? String, "Hi!")
        XCTAssertEqual(v.accessibilitySelectedTextRange(), NSRange(location: 3, length: 0))
    }

    func testCanvasHasNoParentOutsideAWindow() {
        let editor = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        XCTAssertNil(editor.canvas.accessibilityParent())
    }
}
#endif
