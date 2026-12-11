#if canImport(AppKit)
import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class BlockStackTests: XCTestCase {
    func test_recompute_assignsNodeStartsAndReturnsTokenSize() {
        let mapper = AttributedStringMapper()
        let stack = BlockStack(boxes: [
            BlockBox(paragraph: ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "One")]), mapper: mapper, width: 300),
            BlockBox(paragraph: ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Two")]), mapper: mapper, width: 300),
        ])
        let size = stack.recompute(baseOffset: 0)
        // "One"(3)+2 + "Two"(3)+2 = 10; globalStarts 1 and 6
        XCTAssertEqual(size, 10)
        XCTAssertEqual(stack.boxes[0].nodeStart, 1)
        XCTAssertEqual(stack.boxes[1].nodeStart, 6)
    }

    func test_recompute_withBaseOffset_shiftsGlobalStarts() {
        let mapper = AttributedStringMapper()
        let stack = BlockStack(boxes: [
            BlockBox(paragraph: ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "One")]), mapper: mapper, width: 300),
        ])
        _ = stack.recompute(baseOffset: 100)
        XCTAssertEqual(stack.boxes[0].nodeStart, 101)     // baseOffset + 1
        XCTAssertEqual(stack.boxes[0].leafRegions()[0].globalStart, 101)
    }

    func test_layout_stacksVerticallyAndReturnsHeight() {
        let mapper = AttributedStringMapper()
        let stack = BlockStack(boxes: [
            BlockBox(paragraph: ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "One")]), mapper: mapper, width: 300),
            BlockBox(paragraph: ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Two")]), mapper: mapper, width: 300),
        ])
        let h = stack.layout(origin: CGPoint(x: 10, y: 20), width: 300)
        XCTAssertEqual(stack.boxes[0].frame.minX, 10, accuracy: 0.5)
        XCTAssertEqual(stack.boxes[0].frame.minY, 20, accuracy: 0.5)
        XCTAssertEqual(stack.boxes[1].frame.minY, stack.boxes[0].frame.maxY, accuracy: 0.5)
        XCTAssertGreaterThan(h, 0)
    }

    /// The intra-paragraph advance between two adjacent lines of a single body paragraph — the target
    /// spacing for consecutive list items.
    private func intraParagraphLineAdvance() -> CGFloat {
        let ref = BlockBox(paragraph: ParagraphBlock(id: BlockID("ref"), runs: [TextRun(text: "AAAA\nBBBB")]),
                           mapper: AttributedStringMapper(), width: 300)
        ref.setWidth(300)
        return ref.layout.caretRect(atOffset: 5).minY - ref.layout.caretRect(atOffset: 0).minY
    }

    private func listBox(_ id: String) -> BlockBox {
        BlockBox(paragraph: ParagraphBlock(id: BlockID(id), list: ListMembership(marker: .bullet),
                                           runs: [TextRun(text: "Item")]),
                 mapper: AttributedStringMapper(), width: 300)
    }

    func test_consecutiveListItems_spacedLikeIntraParagraphLines() {
        let stack = BlockStack(boxes: [listBox("a"), listBox("b")])
        stack.layout(origin: .zero, width: 300)
        let advance = (stack.boxes[1] as! BlockBox).textOrigin.y - (stack.boxes[0] as! BlockBox).textOrigin.y
        XCTAssertEqual(advance, intraParagraphLineAdvance(), accuracy: 1.0)
        // Frames stay contiguous (no overlap) — the existing stacking invariant holds.
        XCTAssertEqual(stack.boxes[1].frame.minY, stack.boxes[0].frame.maxY, accuracy: 0.5)
    }

    func test_consecutiveBodyBlocks_haveReducedGap() {
        let mapper = AttributedStringMapper()
        let stack = BlockStack(boxes: [
            BlockBox(paragraph: ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "One")]), mapper: mapper, width: 300),
            BlockBox(paragraph: ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Two")]), mapper: mapper, width: 300),
        ])
        stack.layout(origin: .zero, width: 300)
        let a = stack.boxes[0] as! BlockBox, b = stack.boxes[1] as! BlockBox
        // The whitespace between the bottom of A's text and the top of B's text.
        let gap = b.textOrigin.y - (a.textOrigin.y + a.layout.boundingHeight)
        XCTAssertEqual(gap, 8, accuracy: 0.5)   // reduced from the previous 16 (two full 8pt insets)
    }

    func test_consecutiveHeadingBlocks_haveEightPointGap() {
        let mapper = AttributedStringMapper()
        let stack = BlockStack(boxes: [
            BlockBox(paragraph: ParagraphBlock(id: BlockID("h1"), style: .heading1,
                                                runs: [TextRun(text: "Heading 1")]), mapper: mapper, width: 300),
            BlockBox(paragraph: ParagraphBlock(id: BlockID("h2"), style: .heading2,
                                                runs: [TextRun(text: "Heading 2")]), mapper: mapper, width: 300),
        ])
        stack.layout(origin: .zero, width: 300)
        let first = stack.boxes[0] as! BlockBox
        let second = stack.boxes[1] as! BlockBox
        let gap = second.textOrigin.y - (first.textOrigin.y + first.layout.boundingHeight)
        XCTAssertEqual(gap, 8, accuracy: 0.5)
    }

    func test_quoteNeighbors_reserveExtraExternalMargin() {
        let mapper = AttributedStringMapper()
        func body(_ id: String) -> BlockBox {
            BlockBox(paragraph: ParagraphBlock(id: BlockID(id), runs: [TextRun(text: "x")]), mapper: mapper, width: 300)
        }
        let q = BlockQuoteBox(blockQuote: BlockQuote(id: BlockID("q"),
                                                     children: [.paragraph(ParagraphBlock(id: BlockID("qc"), runs: [TextRun(text: "q")]))]),
                              mapper: mapper, width: 300)
        let a = body("a"), c = body("c")
        BlockStack(boxes: [a, q, c]).layout(origin: .zero, width: 300)
        // The neighbors reserve extra margin on the quote-facing side (the quote's filled background
        // needs breathing room) — that external margin lives on the neighbor, not inside the quote.
        XCTAssertGreaterThan(a.bottomInset, BlockBox.defaultVerticalInset)   // block above the quote
        XCTAssertGreaterThan(c.topInset, BlockBox.defaultVerticalInset)      // block below the quote
        // A's far side (away from the quote) is unaffected.
        XCTAssertEqual(a.topInset, BlockBox.defaultVerticalInset, accuracy: 0.5)
    }

    func test_tableNeighbors_reserveExtraExternalMargin() {
        let mapper = AttributedStringMapper()
        func body(_ id: String) -> BlockBox {
            BlockBox(paragraph: ParagraphBlock(id: BlockID(id), runs: [TextRun(text: "x")]), mapper: mapper, width: 300)
        }
        let table = TableBlockBox(table: TableBlock(id: BlockID("t"),
            columns: [ColumnSpec(width: 100), ColumnSpec(width: 100)],
            rows: [Row(id: BlockID("r0"), isHeader: true, cells: [
                Cell(id: BlockID("a"), blocks: [.paragraph(ParagraphBlock(id: BlockID("ap")))]),
                Cell(id: BlockID("b"), blocks: [.paragraph(ParagraphBlock(id: BlockID("bp")))])])]),
            mapper: mapper, width: 300)
        let above = body("above"), below = body("below")
        BlockStack(boxes: [above, table, below]).layout(origin: .zero, width: 300)
        // The blocks bordering the table reserve extra margin on the table-facing side (the table's
        // bounded grid needs breathing room), like quote neighbors.
        XCTAssertGreaterThan(above.bottomInset, BlockBox.defaultVerticalInset)   // block above the table
        XCTAssertGreaterThan(below.topInset, BlockBox.defaultVerticalInset)      // block below the table
        XCTAssertEqual(above.topInset, BlockBox.defaultVerticalInset, accuracy: 0.5)  // far side unaffected
    }

    func test_listItemToParagraphBoundary_keepsParagraphSpacing() {
        let mapper = AttributedStringMapper()
        let stack = BlockStack(boxes: [
            listBox("a"),
            BlockBox(paragraph: ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "Plain")]), mapper: mapper, width: 300),
        ])
        stack.layout(origin: .zero, width: 300)
        let advance = (stack.boxes[1] as! BlockBox).textOrigin.y - (stack.boxes[0] as! BlockBox).textOrigin.y
        // The list-item→paragraph boundary is NOT collapsed: well above one line's advance.
        XCTAssertGreaterThan(advance, intraParagraphLineAdvance() + 10)
    }
}
#endif
