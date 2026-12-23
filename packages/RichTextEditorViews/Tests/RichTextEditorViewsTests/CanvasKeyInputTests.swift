import AppKit
import LoomUI
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasKeyInputTests: AppKitTestCase {
    private func keyEvent(_ characters: String, code: UInt16, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func test_keyDown_insertsTypedCharacter() throws {
        let (canvas, win) = host(blocks: [para("p")])
        defer { win.orderOut(nil) }
        canvas.setCaret(global: canvas.firstRenderableGlobal())
        let event = try keyEvent("A", code: 0, in: win)
        let input: any LoomDocumentTextInput = canvas
        XCTAssertFalse(input.handleKey(event))
        canvas.view.keyDown(with: event)
        XCTAssertEqual(canvas.text(inGlobalRange: 0, canvas.documentSizeValue), "A")
    }

    func test_documentInputConsumesReturnAndKeypadEnter() throws {
        for (code, characters) in [(UInt16(36), "\r"), (76, "\u{3}")] {
            let (canvas, win) = host(blocks: [para("p", "One")])
            defer { win.orderOut(nil) }
            canvas.moveCaretToEnd()
            let input: any LoomDocumentTextInput = canvas
            XCTAssertTrue(canvas.view.documentTextInput === input)
            let event = try keyEvent(characters, code: code, in: win)
            XCTAssertTrue(input.handleKey(event))
            XCTAssertEqual(canvas.text(inGlobalRange: 0, canvas.documentSizeValue), "One\n")
        }
    }

    func test_returnAndKeypadEnterSplitListItemOnce() {
        for code: UInt16 in [36, 76] {
            for shift in [false, true] {
                let (canvas, win) = host(blocks: [para("p", "A😀", list: ListMembership(marker: .bullet))])
                defer { win.orderOut(nil) }
                canvas.moveCaretToEnd()
                canvas.onReturnKey = { XCTFail("Handled keys must not reach insertNewline"); return true }
                pressReturn(canvas, keyCode: code, shift: shift, window: win.windowNumber)
                XCTAssertEqual(canvas.currentParagraphs().map(\.list?.marker), [.bullet, shift ? nil : .bullet])
                XCTAssertEqual(canvas.head, canvas.boxes.last?.textStart)
            }
        }
    }
}
