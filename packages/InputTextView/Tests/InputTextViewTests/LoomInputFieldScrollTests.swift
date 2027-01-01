import AppKit
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import InputTextView

final class LoomInputFieldScrollTests: XCTestCase {
    func testTheCaretStaysInViewWhileTypingAndSelectingPastTheEdges() throws {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for word in ["line", "שורה"] {
            let field = LoomPlainInputField(size: CGSize(width: 220, height: 66), maximumHeight: 66)
            field.apply(.init(font: LoomFont.normal(.text), alignment: .natural, background: .clear, isOpaque: false, text: .black, caret: .black))
            let outer = try XCTUnwrap(field.surface as? NSView), editor = try XCTUnwrap(field.editor.surface as? any LoomPageView)
            window.contentView?.addSubview(outer)
            func shown() -> CGRect { editor.convert(outer.bounds, from: outer).insetBy(dx: -4, dy: -1) }
            func drag(_ type: NSEvent.EventType, _ y: CGFloat) throws {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: outer.convert(CGPoint(x: 20, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                _ = (editor.documentTextInput as? LoomTextKitEditor)?.handlePointer(event, at: editor.convert(event.locationInWindow, from: nil))
                RunLoop.main.run(until: Date().addingTimeInterval(type == .leftMouseDragged ? 1.5 : 0))
            }
            field.write((1 ... 20).map { "\(word) \($0)" }.joined(separator: "\n"), movesCaretToEnd: false)
            XCTAssertTrue(window.makeFirstResponder(editor))
            field.selection = NSRange(location: field.text.utf16.count, length: 0)
            (editor as? LoomPageHostView)?.insertText("\nmore", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertTrue(shown().minY > 100 && shown().contains(field.editor.caretRect(at: field.text.utf16.count)))
            field.selection = NSRange()
            XCTAssertEqual(shown().minY, -1, accuracy: 1)
            try drag(.leftMouseDown, 10)
            try drag(.leftMouseDragged, 90)
            XCTAssertEqual(shown().maxY, editor.bounds.height + 1, accuracy: 2)
            try drag(.leftMouseDragged, -30)
            try drag(.leftMouseUp, -30)
            XCTAssertLessThan(shown().minY, editor.bounds.height - 100)
            outer.removeFromSuperview()
        }
    }
}
