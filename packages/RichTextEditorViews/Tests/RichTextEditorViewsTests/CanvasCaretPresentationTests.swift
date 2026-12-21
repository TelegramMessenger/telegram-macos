import AppKit
import RichTextEditorCore
@testable import RichTextEditorViews
import XCTest

@available(macOS 12, *)
final class CanvasCaretPresentationTests: AppKitTestCase {
    func testCaretProjectionDoesNotOwnHitTestingOrAccessibility() throws {
        let canvas = DocumentCanvasSession()
        let paragraph = ParagraphBlock(id: BlockID("caret"), runs: [TextRun(text: "Hello 🪡 world")])
        canvas.setParagraphs([paragraph], width: 600)
        let window = hostInWindow(canvas)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let start = canvas.firstRenderableGlobal()
        canvas.setCaret(global: start)
        canvas.layoutSubtreeIfNeeded()
        let projection = try XCTUnwrap(canvas.view.layer?.sublayers?.first { $0.name == "RichTextEditor.caret" })
        XCTAssertTrue(canvas.view.subviews.isEmpty)
        XCTAssertTrue(hasInk(projection))
        XCTAssertTrue(window.firstResponder === canvas.view)
        let caret = canvas.currentCaretRect()
        XCTAssertTrue(canvas.view.hitTest(CGPoint(x: caret.midX, y: caret.midY)) === canvas.view)
        XCTAssertEqual(canvas.view.accessibilityRole(), .textArea)

        let overlay = canvas.emojiOverlay
        canvas.needsLayout = true
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.view.layer?.sublayers?.first === projection)
        XCTAssertTrue(overlay.superview === canvas.view)

        canvas.selectedGlobalRange = (start, canvas.lastRenderableGlobal())
        XCTAssertFalse(hasInk(projection))
        canvas.view.setMarkedText("漢", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        canvas.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.hasMarkedText())
        XCTAssertTrue(hasInk(projection))
        canvas.cancelMarkedText()
        canvas.layoutSubtreeIfNeeded()
        XCTAssertFalse(hasInk(projection))
        XCTAssertEqual(canvas.view.accessibilitySelectedText(), "Hello 🪡 world")

        canvas.setCaret(global: start)
        XCTAssertTrue(hasInk(projection))
        let deadline = Date().addingTimeInterval(0.8)
        while hasInk(projection), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(hasInk(projection))
        canvas.setCaret(global: start)
        XCTAssertTrue(hasInk(projection))
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(hasInk(projection))
    }

    private func hasInk(_ layer: CALayer) -> Bool {
        guard !layer.isHidden, layer.opacity > 0 else { return false }
        if let color = layer.backgroundColor, color.alpha > 0, !layer.bounds.isEmpty { return true }
        return layer.sublayers?.contains(where: hasInk) == true
    }
}
