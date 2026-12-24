import XCTest
import AppKit
@testable import InputView
@testable import ChatInputText

final class InputRightToLeftSelectionTests: XCTestCase {
    func testMixedDirectionHitTestingStaysInsideTheText() {
        for text in ["hi و 2026", "  iPhone سلام است 0912-345 ", "iPhone\t ؟ 2026 2026 ", "v2ساعت ساعت ... 0912-345"] {
            for width in [90.0, 160, 320] {
                let input = composer(containing: text, width: width)
                let editor = input.loomEditor.editor
                let height = editor.layoutManager.usedRect(for: editor.textContainer).height
                for y in stride(from: 7, to: height, by: 15) {
                    for x in stride(from: 0, through: width, by: 8) {
                        XCTAssertTrue((0...text.utf16.count).contains(editor.index(at: CGPoint(x: x, y: y))))
                    }
                }
                withExtendedLifetime(input) {}
            }
        }
    }

    func testMouseDragAcrossMixedDirectionTextInComposer() throws {
        let text = "hi و 2026"
        let input = composer(containing: text, width: 320)
        let editor = input.loomEditor.editor
        let window = NSWindow(contentRect: input.scrollView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.addSubview(input.scrollView)
        XCTAssertTrue(window.makeFirstResponder(input.editorResponder))
        let layout = editor.layoutManager
        let container = editor.textContainer
        let line = layout.usedRect(for: container)
        let origin = input.textView.textContainerOrigin

        func send(_ type: NSEvent.EventType, x: CGFloat) throws {
            let point = CGPoint(x: origin.x + x, y: origin.y + line.midY)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: input.loomEditor.view.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
            XCTAssertTrue(editor.handlePointer(event, at: point))
        }

        let arabic = (text as NSString).range(of: "و")
        let glyph = layout.glyphIndexForCharacter(at: arabic.location)
        let leftEdge = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX + layout.location(forGlyphAt: glyph).x
        let startX = line.minX + container.lineFragmentPadding
        let endX = line.maxX
        for (start, end, length) in [
            (startX, endX, text.utf16.count),
            (endX, startX, text.utf16.count),
            (startX, leftEdge + 0.5, NSMaxRange(arabic))
        ] {
            editor.select(NSRange(location: 0, length: 0))
            try send(.leftMouseDown, x: start)
            try send(.leftMouseDragged, x: end)
            try send(.leftMouseUp, x: end)
            XCTAssertEqual(editor.selection, NSRange(location: 0, length: length))
        }
    }

    private func composer(containing text: String, width: CGFloat) -> ChatInputTextView {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, width, 80))
        let editor = input.loomEditor.editor
        editor.textStorage.setAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        editor.textContainer.size = NSMakeSize(width, 1000)
        editor.layoutManager.ensureLayout(for: editor.textContainer)
        return input
    }
}
