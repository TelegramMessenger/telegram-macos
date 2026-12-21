import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTextInputClientTests: AppKitTestCase {
    private func canvas() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs([
            ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Beta")]),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 200); v.layoutSubtreeIfNeeded()
        return v
    }

    func test_selectedRange_tracksAnchorHead() {
        let v = canvas()
        let a = v.boxes[0].textStart + 1
        let b = v.boxes[1].textStart + 2
        v.selectedGlobalRange = (a, b)
        let r = v.view.selectedRange()
        XCTAssertEqual(r.location, min(a, b))
        XCTAssertEqual(r.length, abs(b - a))
    }

    func test_selectedRange_collapsedHasZeroLength() {
        let v = canvas()
        let p = v.boxes[0].textStart + 3
        v.selectedGlobalRange = (p, p)
        let r = v.view.selectedRange()
        XCTAssertEqual(r.location, p)
        XCTAssertEqual(r.length, 0)
    }

    func test_attributedSubstring_returnsTextForGlobalRange() {
        let v = canvas()
        let lo = v.boxes[0].textStart + 4
        let hi = v.boxes[1].textStart + 1
        var actual = NSRange(location: 0, length: 0)
        let s = v.view.attributedSubstring(forProposedRange: NSRange(location: lo, length: hi - lo),
                                      actualRange: &actual)
        XCTAssertEqual(s?.string, "aB")
        XCTAssertEqual(actual, NSRange(location: lo, length: hi - lo))
    }

    func test_attributedSubstring_clampsOutOfRange() {
        let v = canvas()
        let s = v.view.attributedSubstring(forProposedRange: NSRange(location: -5, length: 10_000),
                                      actualRange: nil)
        XCTAssertNotNil(s)
    }

    func test_characterIndex_roundTripsKnownCaret() {
        let v = canvas()
        let w = hostInWindow(v)
        defer { w.orderOut(nil) }
        v.frame = w.contentView!.bounds; v.layoutSubtreeIfNeeded()

        let pos = v.boxes[1].textStart + 2
        let caret = v.caretRect(forGlobal: pos)
        let viewPoint = NSPoint(x: caret.midX, y: caret.midY)
        let screenPoint = w.convertPoint(toScreen: v.view.convert(viewPoint, to: nil))
        let back = v.view.characterIndex(for: screenPoint)
        XCTAssertEqual(back, pos, accuracy: 1)
    }

    func test_firstRect_isInScreenCoordinates() {
        let v = canvas()
        let w = hostInWindow(v)
        defer { w.orderOut(nil) }
        v.frame = w.contentView!.bounds; v.layoutSubtreeIfNeeded()

        let pos = v.boxes[0].textStart + 2
        let screenRect = v.view.firstRect(forCharacterRange: NSRange(location: pos, length: 0), actualRange: nil)
        let viewRect = v.caretRect(forGlobal: pos)
        XCTAssertNotEqual(screenRect.origin, viewRect.origin)
        XCTAssertEqual(screenRect.size.height, viewRect.size.height, accuracy: 0.5)
    }
}
