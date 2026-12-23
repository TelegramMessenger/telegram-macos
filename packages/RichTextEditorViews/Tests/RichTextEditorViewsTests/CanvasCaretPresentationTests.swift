import AppKit
import Colors
import LoomAppKit
import RichTextEditorCore
@testable import RichTextEditorViews
import XCTest

@available(macOS 12, *)
final class CanvasCaretPresentationTests: AppKitTestCase {
    func testCaretDrawsInTheCanvasWithoutOwningHitTestingOrAccessibility() throws {
        let canvas = DocumentCanvasSession()
        let paragraph = ParagraphBlock(id: BlockID("caret"), runs: [TextRun(text: "Hello 🪡 world")])
        canvas.editorAppearance = EditorAppearance { $0.caretColor = PlatformColor(red: 1, green: 0, blue: 0) }
        canvas.setParagraphs([paragraph], width: 600)
        let window = hostInWindow(canvas)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let start = canvas.firstRenderableGlobal()
        canvas.setCaret(global: start)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.view.subviews.isEmpty)
        XCTAssertTrue(hasInk(canvas))
        XCTAssertTrue(window.firstResponder === canvas.view)
        let caret = canvas.currentCaretRect()
        XCTAssertTrue(canvas.view.hitTest(CGPoint(x: caret.midX, y: caret.midY)) === canvas.view)
        XCTAssertEqual(canvas.view.accessibilityRole(), .textArea)

        let overlay = canvas.emojiOverlay
        canvas.needsLayout = true
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(overlay.superview === canvas.view)

        canvas.selectedGlobalRange = (start, canvas.lastRenderableGlobal())
        XCTAssertFalse(hasInk(canvas))
        canvas.view.setMarkedText("漢", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.hasMarkedText())
        XCTAssertTrue(hasInk(canvas))
        canvas.cancelMarkedText()
        canvas.layoutSubtreeIfNeeded()
        XCTAssertFalse(hasInk(canvas))
        XCTAssertEqual(canvas.view.accessibilitySelectedText(), "Hello 🪡 world")

        canvas.setCaret(global: start)
        XCTAssertTrue(hasInk(canvas))
        let deadline = Date().addingTimeInterval(0.8)
        while hasInk(canvas), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(hasInk(canvas))
        canvas.setCaret(global: start)
        XCTAssertTrue(hasInk(canvas))
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(hasInk(canvas))
    }

    private func hasInk(_ canvas: DocumentCanvasSession) -> Bool { snapshot(canvas).shows(.red, in: canvas.currentCaretRect()) }
}
