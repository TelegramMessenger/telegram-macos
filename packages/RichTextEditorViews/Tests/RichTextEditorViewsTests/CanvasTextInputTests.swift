import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTextInputTests: XCTestCase {
    func test_insertText_editsCaretBlock_andShiftsLaterSpans() {
        let v = twoParagraphCanvas()
        let bStartBefore = v.boxes[1].textStart
        v.selectedGlobalRange = (v.boxes[0].textStart + 5, v.boxes[0].textStart + 5)
        v.commitText("!")
        XCTAssertEqual((v.boxes[0] as! BlockBox).currentParagraph().runs.map(\.text).joined(), "Alpha!")
        XCTAssertEqual(v.boxes[1].textStart, bStartBefore + 1)
    }

    func test_textInRange_concatenatesAcrossBlocks() {
        let v = twoParagraphCanvas()
        let lo = v.boxes[0].textStart + 4
        let hi = v.boxes[1].textStart + 1
        XCTAssertEqual(v.text(inGlobalRange: lo, hi), "aB")
    }

    func test_caretRectInSecondBlock_isBelowFirst() {
        let v = twoParagraphCanvas()
        let r0 = v.caretRect(forGlobal: v.boxes[0].textStart)
        let r1 = v.caretRect(forGlobal: v.boxes[1].textStart)
        XCTAssertGreaterThan(r1.minY, r0.minY)
    }
}
