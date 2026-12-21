import AppKit
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class FacadeFocusTests: AppKitTestCase {
    func test_focusingFacade_makesCanvasFirstResponder() {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.document = Document(blocks: [.paragraph(ParagraphBlock(id: BlockID.generate()))])
        let win = hostInWindow(editor.view)
        editor.makeEditorFirstResponder()
        XCTAssertTrue(win.firstResponder === editor.canvas.view,
                      "the canvas must be first responder so keyDown reaches the editor")
    }

    private func hostedEditor(_ text: String) -> (RichTextEditorView, NSWindow) {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.document = Document(blocks: [.paragraph(ParagraphBlock(id: BlockID.generate(), runs: [TextRun(text: text)]))])
        let win = hostInWindow(editor.view)
        editor.makeEditorFirstResponder()
        editor.canvas.moveCaretToEnd()
        return (editor, win)
    }

    private func keyEvent(_ characters: String, keyCode: UInt16, window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    func test_keyOutsideCompositionIsLeftToTheHost() throws {
        let (editor, win) = hostedEditor("prefix")
        defer { win.orderOut(nil) }
        let escape = try keyEvent("\u{1b}", keyCode: 53, window: win)
        XCTAssertFalse(editor.handleKeyDuringComposition(escape),
                       "without marked text Escape belongs to the host, which closes the modal")
        XCTAssertEqual(editor.canvas.text(inGlobalRange: 0, editor.canvas.documentSizeValue), "prefix")
    }

    func test_keyDuringCompositionReachesTheInputContext() throws {
        let (editor, win) = hostedEditor("prefix")
        defer { win.orderOut(nil) }
        editor.canvas.view.setMarkedText("˜", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let delete = try keyEvent("\u{7f}", keyCode: 51, window: win)
        XCTAssertTrue(editor.handleKeyDuringComposition(delete),
                      "while composing, the key must be consumed by the editor instead of the host")
        XCTAssertEqual(editor.canvas.text(inGlobalRange: 0, editor.canvas.documentSizeValue), "prefix")
        XCTAssertFalse(editor.canvas.hasMarkedText())
    }

    func test_escapeLeftUnhandledByTheInputMethodCancelsTheComposition() throws {
        let (editor, win) = hostedEditor("prefix")
        defer { win.orderOut(nil) }
        editor.canvas.view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let escape = try keyEvent("\u{1b}", keyCode: 53, window: win)
        XCTAssertTrue(editor.handleKeyDuringComposition(escape),
                      "while composing, Escape must be consumed by the editor instead of the host")
        XCTAssertFalse(editor.canvas.hasMarkedText(),
                       "an input method that leaves Escape to the client must not keep the composition open")
        XCTAssertEqual(editor.canvas.view.markedRange().location, NSNotFound)
        XCTAssertEqual(editor.canvas.text(inGlobalRange: 0, editor.canvas.documentSizeValue), "prefix")
    }

    func test_canvasDoesNotInheritATableAccessibilityParent() {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))

        XCTAssertNil(editor.canvas.view.accessibilityParent(),
                     "the focused canvas must not ask AppKit to synthesize a table-cell accessibility parent")
    }

    func test_nonScrollingModeHostsCanvasDirectly() {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))

        editor.isScrollEnabled = false
        editor.layoutSubtreeIfNeeded()

        XCTAssertTrue(editor.canvas.view.superview === editor.view,
                      "a non-scrolling editor must not retain an NSScrollView between its canvas and host")
        XCTAssertFalse(editor.view.subviews.contains { $0 is NSScrollView },
                       "the internal scroll view must be detached from a table-backed editor")
        XCTAssertTrue(editor.inputResponder === editor.canvas.view,
                      "hosts must receive the actual text-input responder rather than the façade")
    }

    func test_modalViewportKeepsFractionalGeometryAndRestoresClipping() {
        let editor = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: 381.5, height: 120))
        editor.isScrollEnabled = false
        editor.view.layer?.masksToBounds = false
        editor.setHostedTopClip(21.25)
        editor.layoutSubtreeIfNeeded()

        XCTAssertEqual(editor.canvas.frame, CGRect(x: 0, y: -21.25, width: 381.5, height: 141.25))
        XCTAssertTrue(editor.view.layer?.masksToBounds == true)

        editor.setHostedTopClip(0)
        editor.setFrameSize(CGSize(width: 247.25, height: 88))
        editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.canvas.frame, CGRect(x: 0, y: 0, width: 247.25, height: 88))
        XCTAssertTrue(editor.view.layer?.masksToBounds == false)
    }

    func test_reenablingScrollingReparentsTheExistingCanvas() {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let canvas = editor.canvas
        editor.isScrollEnabled = false

        editor.isScrollEnabled = true
        editor.layoutSubtreeIfNeeded()

        XCTAssertTrue(editor.canvas === canvas)
        XCTAssertTrue(editor.inputResponder === canvas.view)
        XCTAssertTrue(editor.canvas.view.superview is NSClipView,
                      "re-enabling scrolling must restore the canvas as the scroll view document")
        XCTAssertTrue(editor.view.subviews.contains { $0 is NSScrollView })
    }
}
