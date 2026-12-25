import Foundation
import LoomNavigation
import LoomUI
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasKeyInputTests: AppKitTestCase {
    func test_keyDown_insertsTypedCharacter() {
        let (canvas, win) = host(blocks: [para("p")])
        defer { win.orderOut(nil) }
        canvas.setCaret(global: canvas.firstRenderableGlobal())
        let event = keyEvent("A", code: 0, in: win)
        let input: any LoomDocumentTextInput = canvas
        XCTAssertFalse(input.handleKey(event))
        canvas.view.keyDown(with: event)
        XCTAssertEqual(canvas.text(inGlobalRange: 0, canvas.documentSizeValue), "A")
    }

    func test_documentInputConsumesReturnAndKeypadEnter() {
        for (code, characters) in [(UInt16(36), "\r"), (76, "\u{3}")] {
            let (canvas, win) = host(blocks: [para("p", "One")])
            defer { win.orderOut(nil) }
            canvas.moveCaretToEnd()
            let input: any LoomDocumentTextInput = canvas
            XCTAssertTrue(canvas.view.documentTextInput === input)
            let event = keyEvent(characters, code: code, in: win)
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
                pressReturn(canvas, keyCode: code, shift: shift, in: win)
                XCTAssertEqual(canvas.currentParagraphs().map(\.list?.marker), [.bullet, shift ? nil : .bullet])
                XCTAssertEqual(canvas.head, canvas.boxes.last?.textStart)
            }
        }
    }
}
