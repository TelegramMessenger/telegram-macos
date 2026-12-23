import Foundation
import XCTest
@testable import RichTextEditorViews

@available(macOS 12, *)
final class CanvasTextInputClientTests: AppKitTestCase {
    func test_selectedRange_tracksAnchorHead() {
        let v = twoParagraphCanvas()
        let a = v.boxes[0].textStart + 1
        let b = v.boxes[1].textStart + 2
        v.selectedGlobalRange = (a, b)
        XCTAssertEqual(v.view.selectedRange(), NSRange(a..<b))
    }

    func test_selectedRange_collapsedHasZeroLength() {
        let v = twoParagraphCanvas()
        let p = v.boxes[0].textStart + 3
        v.selectedGlobalRange = (p, p)
        XCTAssertEqual(v.view.selectedRange(), NSRange(location: p, length: 0))
    }

    func test_attributedSubstring_returnsTextForGlobalRange() {
        let v = twoParagraphCanvas()
        let lo = v.boxes[0].textStart + 4
        let hi = v.boxes[1].textStart + 1
        let proposed = NSRange(lo..<hi)
        var actual = NSRange()
        let s = v.view.attributedSubstring(forProposedRange: proposed, actualRange: &actual)
        XCTAssertEqual(s?.string, "aB")
        XCTAssertEqual(actual, proposed)
    }

    func test_attributedSubstring_clampsOutOfRange() {
        let v = twoParagraphCanvas()
        let s = v.view.attributedSubstring(forProposedRange: NSRange(location: -5, length: 10_000),
                                      actualRange: nil)
        XCTAssertNotNil(s)
    }

    func test_characterIndex_roundTripsKnownCaret() {
        let v = twoParagraphCanvas()
        let w = hostInWindow(v)
        defer { w.orderOut(nil) }
        v.frame = w.contentView!.bounds; v.layoutSubtreeIfNeeded()

        let pos = v.boxes[1].textStart + 2
        let caret = v.caretRect(forGlobal: pos)
        let viewPoint = CGPoint(x: caret.midX, y: caret.midY)
        let screenPoint = w.convertPoint(toScreen: v.view.convert(viewPoint, to: nil))
        XCTAssertEqual(v.view.characterIndex(for: screenPoint), pos, accuracy: 1)
    }

    func test_firstRect_isInScreenCoordinates() {
        let v = twoParagraphCanvas()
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
