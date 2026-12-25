import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText
import FoundationUtils
import LoomCore
import PlatformServices

final class InputRightToLeftSelectionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        prepareEditors()
    }

    func testMixedDirectionHitTestingStaysInsideTheText() {
        for text in ["hi و 2026", "  iPhone سلام است 0912-345 ", "iPhone\t ؟ 2026 2026 ", "v2ساعت ساعت ... 0912-345"] {
            for width in [90.0, 160, 320] {
                let input = composer(containing: text, width: width)
                let height = input.textView.layout.usedRect.height
                for y in stride(from: 7, to: height, by: 15) {
                    for x in stride(from: 0, through: width, by: 8) {
                        XCTAssertTrue((0...text.utf16.count).contains(input.textView.layout.index(at: CGPoint(x: x, y: y))))
                    }
                }
                withExtendedLifetime(input) {}
            }
        }
    }

    func testMouseDragAcrossMixedDirectionTextInComposer() {
        let text = "hi و 2026"
        let input = composer(containing: text, width: 320)
        let editor = input.textView
        let window = EditorWindow(input.scrollView.frame.size)
        defer { window.close() }
        window.add(input.scrollView)
        XCTAssertTrue(window.focus(input.editorResponder))
        let line = editor.layout.usedRect
        let origin = editor.textContainerOrigin

        func send(_ kind: PlatformEventKind, x: CGFloat) {
            window.send(kind, to: editor, at: CGPoint(x: origin.x + x, y: origin.y + line.midY))
        }

        let arabic = (text as NSString).range(of: "و")
        let leftEdge = editor.layout.rect(of: arabic).minX
        let startX = line.minX + editor.layout.linePadding
        let endX = line.maxX
        for (start, end, length) in [
            (startX, endX, text.utf16.count),
            (endX, startX, text.utf16.count),
            (startX, leftEdge + 0.5, NSMaxRange(arabic))
        ] {
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            send(.mouseDown, x: start)
            send(.mouseDragged, x: end)
            send(.mouseUp, x: end)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: length))
        }
    }

    private func composer(containing text: String, width: CGFloat) -> ChatInputTextView {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, width, 80))
        let editor = input.textView
        editor.textStorage.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
        editor.layout.size = CGSize(width: width, height: 1000)
        editor.layout.complete()
        return input
    }
}
