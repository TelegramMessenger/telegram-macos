import XCTest
import Foundation
@testable import RichTextEditorViews
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasNavigationTests: AppKitTestCase {
    private func caretPositions(in region: LeafTextRegion) -> [Int] {
        var offset = region.globalStart
        var positions = [offset]
        for character in region.layout.attributedString.string {
            offset += String(character).utf16.count
            positions.append(offset)
        }
        return positions
    }

    func testLineCommandsUseTheWrappedLineAndKeepTheSelectionAnchor() throws {
        let view = makeCanvas([para("a", String(repeating: "Hello שלום 👩🏽‍🚀 world ", count: 8)), para("b")], width: 210)
        let box = view.boxes[0]
        let middle = box.textStart + box.textLength / 2 + 2
        let y = view.caretRect(forGlobal: middle).minY
        let positions = caretPositions(in: try XCTUnwrap(view.allLeafRegions().first))
        let line = positions.filter { abs(view.caretRect(forGlobal: $0).minY - y) < 0.5 }
        let start = try XCTUnwrap(line.first), end = try XCTUnwrap(line.last)
        XCTAssertGreaterThan(start, box.textStart)
        XCTAssertLessThan(end, box.textStart + box.textLength)
        for (name, target) in [("BeginningOfLine", start), ("EndOfLine", end), ("LeftEndOfLine", start), ("RightEndOfLine", end),
                               ("BeginningOfDocument", box.textStart), ("EndOfDocument", view.boxes[1].textStart)] {
            view.setCaret(global: middle)
            XCTAssertTrue(view.performCommand("moveTo\(name)AndModifySelection:"))
            XCTAssertEqual(view.anchor, middle, name)
            XCTAssertEqual(view.head, target, name)
            view.setCaret(global: middle)
            XCTAssertTrue(view.performCommand("moveTo\(name):"))
            XCTAssertEqual(view.anchor, target, name)
            XCTAssertEqual(view.head, target, name)
        }
    }

    func testHorizontalMovementAcrossGraphemesAndQuoteAuthor() throws {
        let view = DocumentCanvasSession()
        view.setBlocks([
            para("p", "a😀"),
            .pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "b")], author: [TextRun(text: "👩‍💻c")])),
            para("end", "d")
        ], width: 320)
        let regions = view.allLeafRegions()
        XCTAssertEqual(regions.count, 4)
        let positions = regions.flatMap(caretPositions)
        view.setCaret(global: try XCTUnwrap(positions.first))
        for position in positions.dropFirst() {
            XCTAssertTrue(view.performCommand("moveRight:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
        }
        for position in positions.reversed().dropFirst() {
            XCTAssertTrue(view.performCommand("moveLeft:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: position, length: 0))
        }
    }

    func test_rightAtBlockEnd_jumpsToNextBlockStart() {
        let v = twoParagraphCanvas()
        let endOfA = v.boxes[0].textStart + v.boxes[0].textLength
        let next = v.nextTextPosition(after: endOfA)
        XCTAssertEqual(next, v.boxes[1].textStart)
    }

    func test_leftAtBlockStart_jumpsToPrevBlockEnd() {
        let v = twoParagraphCanvas()
        let prev = v.prevTextPosition(before: v.boxes[1].textStart)
        XCTAssertEqual(prev, v.boxes[0].textStart + v.boxes[0].textLength)
    }

    func testHorizontalArrowsCollapseSelectionToItsEdgesInEitherDirection() {
        let view = twoParagraphCanvas()
        let start = view.boxes[0].textStart + 1
        for end in [start + 2, view.boxes[1].textStart + 2] {
            for (anchor, head) in [(start, end), (end, start)] {
                view.setCaret(global: anchor)
                view.setSelectionHead(global: head)
                XCTAssertTrue(view.performCommand("moveLeft:"))
                XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: 0))
                view.setCaret(global: anchor)
                view.setSelectionHead(global: head)
                XCTAssertTrue(view.performCommand("moveRight:"))
                XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0))
            }
        }
    }

    func testCharacterMovementAndSelectionSkipWholeGraphemes() {
        for character in ["😀", "👩🏽‍🚀", "🇦🇪", "e\u{301}", "1️⃣"] {
            let view = twoParagraphCanvas()
            view.setCaret(global: view.boxes[0].textStart + 1)
            let start = view.head
            view.commitText(character)
            let end = start + character.utf16.count
            XCTAssertTrue(view.performCommand("moveLeft:"))
            XCTAssertEqual(view.head, start, character)
            view.setCaret(global: start)
            XCTAssertTrue(view.performCommand("moveRight:"))
            XCTAssertEqual(view.head, end, character)
            view.setCaret(global: end)
            XCTAssertTrue(view.performCommand("moveLeftAndModifySelection:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: start, length: end - start), character)
            XCTAssertTrue(view.performCommand("moveRightAndModifySelection:"))
            XCTAssertEqual(view.view.selectedRange(), NSRange(location: end, length: 0), character)
        }
    }

    func testBackspaceRemovesOneGraphemeAndUndoRestoresTheCaret() {
        for character in ["😀", "👩🏽‍🚀", "🇦🇪", "e\u{301}", "1️⃣"] {
            let view = twoParagraphCanvas()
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
        let v = twoParagraphCanvas()
        let down = v.verticalPosition(from: v.boxes[0].textStart + 1, down: true)
        XCTAssertNotNil(v.box(containingGlobal: down))
        XCTAssertEqual(v.box(containingGlobal: down)!.box.id, BlockID("b"))
    }

    func test_toggleBold_overSelectionInABlock() {
        let v = twoParagraphCanvas()
        v.anchor = v.boxes[0].textStart; v.head = v.boxes[0].textStart + 5
        v.toggleBold()
        XCTAssertTrue((v.boxes[0] as! BlockBox).currentParagraph().runs.allSatisfy { $0.attributes.bold })
    }

    private func leadingQuoteDoc() -> DocumentCanvasSession {
        makeCanvas([para("q", "quote line", style: .heading2), para("b", "body")], width: 300, height: 200)
    }

    func test_upAtTopOfLeadingQuote_insertsBodyParagraphAbove() {
        let v = leadingQuoteDoc()
        v.setCaret(global: v.boxes[0].textStart)
        XCTAssertTrue(v.performCommand("moveUp:"))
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
        XCTAssertTrue(v.performCommand("moveUp:"))
        XCTAssertEqual(v.boxes.count, 3)
        XCTAssertTrue(v.performCommand("moveUp:"))
        XCTAssertEqual(v.boxes.count, 3, "a second Up does not insert another empty line")
    }

    func test_upAtTopOfLeadingHeading_insertsBodyParagraphAbove() {
        let v = makeCanvas([para("h", "Title", style: .heading1)], width: 300, height: 200)
        v.setCaret(global: v.boxes[0].textStart)
        XCTAssertTrue(v.performCommand("moveUp:"))
        XCTAssertEqual(v.boxes.count, 2)
        XCTAssertEqual((v.boxes[0] as? BlockBox)?.style, .body)
        XCTAssertEqual(v.head, v.boxes[0].textStart, "caret in the new top paragraph")
    }

    func test_upAtTopOfBodyParagraph_doesNotInsert() {
        let v = twoParagraphCanvas()
        v.setCaret(global: v.boxes[0].textStart)
        let count = v.boxes.count
        XCTAssertTrue(v.performCommand("moveUp:"))
        XCTAssertEqual(v.boxes.count, count, "no paragraph is inserted above a plain body first block")
    }

    func test_upFromSecondBlock_navigatesIntoQuote_doesNotInsert() {
        let v = leadingQuoteDoc()
        v.setCaret(global: v.boxes[1].textStart + 1)
        let count = v.boxes.count
        XCTAssertTrue(v.performCommand("moveUp:"))
        XCTAssertEqual(v.boxes.count, count, "Up from a lower block navigates up, it doesn't insert")
        XCTAssertNotNil(v.box(containingGlobal: v.head))
        XCTAssertEqual(v.box(containingGlobal: v.head)!.box.id, BlockID("q"), "caret moved into the quote")
    }

    private func trailingQuoteDoc() -> DocumentCanvasSession {
        makeCanvas([para("b", "body"), para("q", "quote line", style: .heading2)], width: 300, height: 200)
    }

    func test_downAtBottomOfTrailingQuote_appendsBodyParagraphBelow() {
        let v = trailingQuoteDoc()
        v.setCaret(global: v.boxes[1].textStart + v.boxes[1].textLength)
        XCTAssertTrue(v.performCommand("moveDown:"))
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
        XCTAssertTrue(v.performCommand("moveDown:"))
        XCTAssertEqual(v.boxes.count, 3)
        XCTAssertTrue(v.performCommand("moveDown:"))
        XCTAssertEqual(v.boxes.count, 3, "a second Down does not append another empty line")
    }

    func test_downAtBottomOfBodyParagraph_doesNotInsert() {
        let v = twoParagraphCanvas()
        v.setCaret(global: v.boxes[1].textStart + v.boxes[1].textLength)
        let count = v.boxes.count
        XCTAssertTrue(v.performCommand("moveDown:"))
        XCTAssertEqual(v.boxes.count, count, "no paragraph is appended below a plain body last block")
    }
}
