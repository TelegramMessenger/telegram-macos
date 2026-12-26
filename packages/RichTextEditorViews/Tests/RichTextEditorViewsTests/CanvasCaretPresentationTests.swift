import Foundation
import LoomUI
import PlatformServices
import RichTextEditorCore
@testable import RichTextEditorViews
import XCTest

@available(macOS 12, *)
final class CanvasCaretPresentationTests: DrawnEditorTestCase {
    func testCaretDrawsInTheCanvasWithoutOwningHitTestingOrAccessibility() throws {
        let canvas = DocumentCanvasSession()
        let paragraph = ParagraphBlock(id: BlockID("caret"), runs: [TextRun(text: "Hello 🪡 world")])
        canvas.editorAppearance = EditorAppearance { $0.caretColor = PlatformColor(red: 1, green: 0, blue: 0) }
        canvas.setParagraphs([paragraph], width: 600)
        let window = hostInWindow(canvas)
        defer { window.close() }

        let start = canvas.firstRenderableGlobal()
        canvas.setCaret(global: start)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.view.subviews.isEmpty)
        XCTAssertTrue(hasInk(canvas))
        XCTAssertTrue(canvas.window?.focusTarget === canvas.view)
        let caret = canvas.currentCaretRect()
        XCTAssertTrue(canvas.view.hitTest(CGPoint(x: caret.midX, y: caret.midY)) === canvas.view)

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
        let deadline = Date().addingTimeInterval(5)
        var blinked = false
        while !blinked, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            blinked = !hasInk(canvas)
        }
        XCTAssertTrue(blinked)
        canvas.setCaret(global: start)
        XCTAssertTrue(hasInk(canvas))
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(hasInk(canvas))
    }

    private func hasInk(_ canvas: DocumentCanvasSession) -> Bool { snapshot(canvas).shows(canvas.editorAppearance.caretColor, in: canvas.currentCaretRect()) }
}
