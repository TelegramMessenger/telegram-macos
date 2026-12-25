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
        let proposed = NSRange((v.boxes[0].textStart + 4)..<(v.boxes[1].textStart + 1))
        var actual = NSRange()
        let s = v.view.attributedSubstring(forProposedRange: proposed, actualRange: &actual)
        XCTAssertEqual(s?.string, "aB")
        XCTAssertEqual(actual, proposed)
    }

    func test_attributedSubstring_clampsOutOfRange() {
        let v = twoParagraphCanvas()
        let proposed = NSRange(location: -5, length: 10_000)
        XCTAssertNotNil(v.view.attributedSubstring(forProposedRange: proposed, actualRange: nil))
    }

}
