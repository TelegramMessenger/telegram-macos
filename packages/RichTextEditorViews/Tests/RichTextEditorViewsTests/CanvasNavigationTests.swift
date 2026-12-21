import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasNavigationTests: XCTestCase {
    private func canvas() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs([
            ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Alpha")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Beta")]),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 200); v.layoutSubtreeIfNeeded()
        return v
    }

    func testHorizontalMovementAcrossGraphemesAndQuoteAuthor() throws {
        let view = DocumentCanvasSession()
        view.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "a😀")])),
            .pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "b")], author: [TextRun(text: "👩‍💻c")])),
            .paragraph(ParagraphBlock(id: BlockID("end"), runs: [TextRun(text: "d")]))
        ], width: 320)
        let regions = view.allLeafRegions()
        XCTAssertEqual(regions.count, 4)
        let positions = regions.flatMap { region -> [Int] in
            var result = [region.globalStart]
            var offset = region.globalStart
            for character in region.layout.attributedString.string {
                offset += String(character).utf16.count
                result.append(offset)
            }
            return result
        }
        view.setCaret(global: try XCTUnwrap(positions.first))
        for position in positions.dropFirst() {
            view.moveRight(nil)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
        }
        for position in positions.reversed().dropFirst() {
            view.moveLeft(nil)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
        }
    }

    func test_rightAtBlockEnd_jumpsToNextBlockStart() {
        let v = canvas()
        let endOfA = v.boxes[0].textStart + v.boxes[0].textLength
        let next = v.nextTextPosition(after: endOfA)
        XCTAssertEqual(next, v.boxes[1].textStart)
    }

    func test_leftAtBlockStart_jumpsToPrevBlockEnd() {
        let v = canvas()
        let prev = v.prevTextPosition(before: v.boxes[1].textStart)
        XCTAssertEqual(prev, v.boxes[0].textStart + v.boxes[0].textLength)
    }

    func testHorizontalArrowsCollapseSelectionToItsEdgesInEitherDirection() {
        let view = canvas()
        let start = view.boxes[0].textStart + 1
        for end in [start + 2, view.boxes[1].textStart + 2] {
            for (anchor, head) in [(start, end), (end, start)] {
                view.setCaret(global: anchor)
                view.setSelectionHead(global: head)
                view.moveLeft(nil)
                XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: 0))
                view.setCaret(global: anchor)
                view.setSelectionHead(global: head)
                view.moveRight(nil)
                XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0))
            }
        }
    }

    func testCharacterMovementAndSelectionSkipWholeGraphemes() {
        for character in ["😀", "👩🏽‍🚀", "🇦🇪", "e\u{301}", "1️⃣"] {
            let view = canvas()
            view.setCaret(global: view.boxes[0].textStart + 1)
            let start = view.head
            view.commitText(character)
            let end = start + character.utf16.count
            view.moveLeft(nil)
            XCTAssertEqual(view.head, start, character)
            view.setCaret(global: start)
            view.moveRight(nil)
            XCTAssertEqual(view.head, end, character)
            view.setCaret(global: end)
            view.moveLeftAndModifySelection(nil)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: end - start), character)
            view.moveRightAndModifySelection(nil)
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0), character)
        }
    }

    func testBackspaceRemovesOneGraphemeAndUndoRestoresTheCaret() {
        for character in ["😀", "👩🏽‍🚀", "🇦🇪", "e\u{301}", "1️⃣"] {
            let view = canvas()
            let start = view.boxes[0].textStart + 1
            view.setCaret(global: start)
            view.commitText(character)
            let manager = UndoManager()
            manager.groupsByEvent = false
            view.undoManagerOverride = manager
            manager.beginUndoGrouping()
            view.deleteBackward(nil)
            manager.endUndoGrouping()
            XCTAssertEqual(view.boxes[0].textLayout.attributedString.string, "Alpha")
            XCTAssertEqual(view.head, start)
            manager.undo()
            XCTAssertEqual(view.boxes[0].textLayout.attributedString.string, "A\(character)lpha")
            XCTAssertEqual(view.head, start + character.utf16.count)
        }
    }

    func test_downFromFirstBlock_landsInSecondBlock() {
        let v = canvas()
        let down = v.verticalPosition(from: v.boxes[0].textStart + 1, down: true)
        XCTAssertNotNil(v.box(containingGlobal: down))
        XCTAssertEqual(v.box(containingGlobal: down)!.box.id, BlockID("b"))
    }

    func test_toggleBold_overSelectionInABlock() {
        let v = canvas()
        v.anchor = v.boxes[0].textStart; v.head = v.boxes[0].textStart + 5
        v.toggleBold()
        XCTAssertTrue((v.boxes[0] as! BlockBox).currentParagraph().runs.allSatisfy { $0.attributes.bold })
    }

    private func leadingQuoteDoc() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs([
            ParagraphBlock(id: BlockID("q"), style: .heading2, runs: [TextRun(text: "quote line")]),
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "body")]),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 200); v.layoutSubtreeIfNeeded()
        return v
    }

    func test_upAtTopOfLeadingQuote_insertsBodyParagraphAbove() {
        let v = leadingQuoteDoc()
        v.setCaret(global: v.boxes[0].textStart)
        v.moveUp(nil)
        XCTAssertEqual(v.boxes.count, 3, "a new paragraph was inserted above the quote")
        let top = v.boxes[0] as? BlockBox
        XCTAssertEqual(top?.style, .body, "the new top block is a plain body paragraph")
        XCTAssertEqual(top?.textLength, 0, "it's empty, ready to type")
        XCTAssertEqual(v.boxes[1].id, BlockID("q"), "the quote moved down to second")
        XCTAssertEqual(v.head, v.boxes[0].textStart, "caret landed in the new top paragraph")
    }

    func test_upAgainAfterEscape_doesNotStackMoreEmptyLines() {
        let v = leadingQuoteDoc()
        v.setCaret(global: v.boxes[0].textStart)
        v.moveUp(nil)
        XCTAssertEqual(v.boxes.count, 3)
        v.moveUp(nil)
        XCTAssertEqual(v.boxes.count, 3, "a second Up does not insert another empty line")
    }

    func test_upAtTopOfLeadingHeading_insertsBodyParagraphAbove() {
        let v = DocumentCanvasSession()
        v.setParagraphs([
            ParagraphBlock(id: BlockID("h"), style: .heading1, runs: [TextRun(text: "Title")]),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 200); v.layoutSubtreeIfNeeded()
        v.setCaret(global: v.boxes[0].textStart)
        v.moveUp(nil)
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[0] as? BlockBox)?.style, .body)
        XCTAssertEqual(v.head, v.boxes[0].textStart, "caret in the new top paragraph")
    }

    func test_upAtTopOfBodyParagraph_doesNotInsert() {
        let v = canvas()
        v.setCaret(global: v.boxes[0].textStart)
        let count = v.boxes.count
        v.moveUp(nil)
        XCTAssertEqual(v.boxes.count, count, "no paragraph is inserted above a plain body first block")
    }

    func test_upFromSecondBlock_navigatesIntoQuote_doesNotInsert() {
        let v = leadingQuoteDoc()
        v.setCaret(global: v.boxes[1].textStart + 1)
        let count = v.boxes.count
        v.moveUp(nil)
        XCTAssertEqual(v.boxes.count, count, "Up from a lower block navigates up, it doesn't insert")
        XCTAssertNotNil(v.box(containingGlobal: v.head))
        XCTAssertEqual(v.box(containingGlobal: v.head)!.box.id, BlockID("q"), "caret moved into the quote")
    }

    private func trailingQuoteDoc() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setParagraphs([
            ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "body")]),
            ParagraphBlock(id: BlockID("q"), style: .heading2, runs: [TextRun(text: "quote line")]),
        ], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 200); v.layoutSubtreeIfNeeded()
        return v
    }

    func test_downAtBottomOfTrailingQuote_appendsBodyParagraphBelow() {
        let v = trailingQuoteDoc()
        v.setCaret(global: v.boxes[1].textStart + v.boxes[1].textLength)
        v.moveDown(nil)
        XCTAssertEqual(v.boxes.count, 3, "a new paragraph was appended below the quote")
        let bottom = v.boxes[2] as? BlockBox
        XCTAssertEqual(bottom?.style, .body, "the new bottom block is a plain body paragraph")
        XCTAssertEqual(bottom?.textLength, 0, "it's empty, ready to type")
        XCTAssertEqual(v.boxes[1].id, BlockID("q"), "the quote stays second")
        XCTAssertEqual(v.head, v.boxes[2].textStart, "caret landed in the new bottom paragraph")
    }

    func test_downAgainAfterEscapeBelow_doesNotStackMoreEmptyLines() {
        let v = trailingQuoteDoc()
        v.setCaret(global: v.boxes[1].textStart + v.boxes[1].textLength)
        v.moveDown(nil)
        XCTAssertEqual(v.boxes.count, 3)
        v.moveDown(nil)
        XCTAssertEqual(v.boxes.count, 3, "a second Down does not append another empty line")
    }

    func test_downAtBottomOfBodyParagraph_doesNotInsert() {
        let v = canvas()
        v.setCaret(global: v.boxes[1].textStart + v.boxes[1].textLength)
        let count = v.boxes.count
        v.moveDown(nil)
        XCTAssertEqual(v.boxes.count, count, "no paragraph is appended below a plain body last block")
    }
}
