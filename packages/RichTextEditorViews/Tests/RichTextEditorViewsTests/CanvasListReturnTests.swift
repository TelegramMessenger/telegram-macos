import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasListReturnTests: AppKitTestCase {
    private func listBoxes(_ v: DocumentCanvasSession) -> [BlockBox] { v.boxes.compactMap { $0 as? BlockBox } }

    private func enterAfter(_ text: String, style: ParagraphStyleName = .body, marker: ListMarker? = nil,
                            level: Int = 0, shift: Bool = false) -> DocumentCanvasSession {
        let list = marker.map { ListMembership(marker: $0, level: level) }
        let (canvas, window) = host(blocks: [para("a", text, style: style, list: list)])
        canvas.setCaret(global: canvas.boxes[0].textStart + text.utf16.count)
        pressReturn(canvas, shift: shift, in: window)
        return canvas
    }

    func test_enterInListItem_addsNewListItem() {
        let v = enterAfter("One", marker: .ordered)
        let boxes = listBoxes(v)
        XCTAssertEqual(boxes.count, 2, "Enter splits the item into two list paragraphs")
        XCTAssertEqual(boxes[1].listMembership?.marker, .ordered, "the new paragraph continues the list")
        XCTAssertEqual(v.head, boxes[1].textStart, "caret lands in the new item")
    }

    func test_shiftEnterInListItem_startsFreshBodyParagraph() {
        let v = enterAfter("One", marker: .bullet, shift: true)
        let boxes = listBoxes(v)
        XCTAssertEqual(boxes.count, 2, "Shift+Enter splits off a new paragraph")
        XCTAssertEqual(boxes[0].listMembership?.marker, .bullet, "the original item stays a bullet")
        XCTAssertNil(boxes[1].listMembership, "the new paragraph breaks out of the list")
        XCTAssertEqual(boxes[1].style, .body, "the new paragraph is a plain body paragraph")
        XCTAssertEqual(v.head, boxes[1].textStart, "caret lands in the new paragraph")
        XCTAssertEqual(v.placeholderDraws().count, 1, "the new empty body paragraph shows 'Type something…'")
    }

    func test_shiftEnterInHeading_startsFreshBodyParagraph() {
        let v = enterAfter("Title", style: .heading1, shift: true)
        let boxes = listBoxes(v)
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes[0].style, .heading1, "the heading stays a heading")
        XCTAssertEqual(boxes[1].style, .body, "Shift+Enter breaks out of the heading into a body paragraph")
    }

    func test_enterOnEmptyTopLevelItem_leavesTheList() {
        let v = enterAfter("", marker: .ordered)
        XCTAssertEqual(listBoxes(v).count, 1, "no new item is created")
        XCTAssertNil(listBoxes(v)[0].listMembership, "Enter on an empty top-level item leaves the list")
    }

    func test_enterOnEmptyNestedItem_outdentsOneLevel() {
        let v = enterAfter("", marker: .bullet, level: 2)
        XCTAssertEqual(listBoxes(v).count, 1)
        XCTAssertEqual(listBoxes(v)[0].listMembership?.level, 1, "Enter on an empty nested item outdents one level")
    }

    func test_emptyListItemCaret_sitsAtTextIndent_notInMarkerGutter() {
        let list = ListMembership(marker: .ordered, level: 0)
        let (v, _) = host(blocks: [para("a", list: list)])
        v.setCaret(global: v.boxes[0].textStart)
        let region = region(v, .paragraph(BlockID("a")))!
        let indent = AttributedStringMapper().styleSheet.paragraphStyle(for: .body, attributes: .default, list: list).firstIndent
        let caret = v.caretRect(forGlobal: v.head)
        XCTAssertGreaterThan(indent, 1, "an ordered list item is indented")
        XCTAssertEqual(caret.minX, region.canvasOrigin.x + indent, accuracy: 0.5,
                       "an empty list item's caret sits at the text indent, after the marker — not at x = 0")
    }

    func test_emptyListItem_showsNoBodyPlaceholder() {
        let (v, _) = host(blocks: [para("a", list: ListMembership(marker: .bullet, level: 0))])
        XCTAssertTrue(v.placeholderDraws().isEmpty, "an empty list item shows its marker, not the 'Type something…' placeholder")
    }

    func test_emptyBodyParagraph_keepsPlaceholder() {
        let (v, _) = host(blocks: [para("a")])
        v.setCaret(global: v.boxes[0].textStart)
        XCTAssertEqual(v.placeholderDraws().count, 1, "the caret's empty plain paragraph shows its placeholder")
    }

    func test_enterInList_newEmptyItemHasNoPlaceholderOverMarker() {
        let v = enterAfter("qwef", marker: .bullet)
        XCTAssertEqual(listBoxes(v).count, 2)
        XCTAssertTrue(v.placeholderDraws().isEmpty, "the new empty bullet shows no placeholder overlapping its marker")
    }

    func test_enterInPlainParagraph_staysSoftBreak() {
        let v = enterAfter("One")
        XCTAssertEqual(listBoxes(v).count, 1, "Enter in a plain paragraph stays in the block (soft break, unchanged)")
    }

    private func hostQuote(_ children: [Block]) -> DocumentCanvasSession {
        host(blocks: [.blockQuote(BlockQuote(id: BlockID("q"), children: children))]).0
    }

    private func unwrapQuote(_ text: String) throws -> BlockBox {
        let v = hostQuote([para("qc", text)])
        let child = try XCTUnwrap((v.boxes[0] as? BlockQuoteBox)?.children.boxes.first)
        v.setCaret(global: child.textStart)
        v.performDeleteBackward()
        return try XCTUnwrap(v.boxes[0] as? BlockBox)
    }

    func test_backspaceInEmptyQuote_unquotesToBody() throws {
        XCTAssertEqual(try unwrapQuote("").currentParagraph().text, "")
    }

    func test_backspaceInEmptyListItem_leavesTheList() {
        let (v, _) = host([ParagraphBlock(id: BlockID("l"), list: ListMembership(marker: .bullet, level: 0), runs: [])])
        v.setCaret(global: v.boxes[0].textStart)
        v.performDeleteBackward()
        XCTAssertNil(listBoxes(v).first?.listMembership, "an empty top-level list item leaves the list")
    }

    func test_backspaceInEmptyNestedListItem_outdents() {
        let (v, _) = host([ParagraphBlock(id: BlockID("l"), list: ListMembership(marker: .bullet, level: 1), runs: [])])
        v.setCaret(global: v.boxes[0].textStart)
        v.performDeleteBackward()
        XCTAssertEqual(listBoxes(v).first?.listMembership?.level, 0, "an empty nested item outdents one level")
    }

    func test_quoteContainer_childrenEditInPlace() {
        let v = hostQuote([para("q1", "ab"), para("q2", "x")])
        guard let bq = v.boxes[0] as? BlockQuoteBox, bq.children.boxes.count == 2 else {
            return XCTFail("expected two quote children")
        }
        let second = bq.children.boxes[1]
        v.setCaret(global: second.textStart + 1)
        v.performDeleteBackward()
        guard let bq2 = v.boxes[0] as? BlockQuoteBox else { return XCTFail("quote survives an in-child delete") }
        XCTAssertEqual(bq2.children.boxes.count, 2)
        XCTAssertEqual(bq2.children.boxes[1].textLength, 0, "the child's char was deleted in place")
    }

    func test_backspaceAtStartOfNonEmptyLoneQuoteChild_unwrapsKeepingText() throws {
        XCTAssertEqual(try unwrapQuote("hi").currentParagraph().text, "hi", "the content survives the unwrap")
    }
}
