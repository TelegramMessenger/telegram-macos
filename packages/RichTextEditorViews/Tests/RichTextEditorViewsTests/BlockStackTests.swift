import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class BlockStackTests: AppKitTestCase {
    private func box(_ id: String, _ text: String = "One", style: ParagraphStyleName = .body, list: ListMembership? = nil, mapper: AttributedStringMapper = AttributedStringMapper()) -> BlockBox {
        BlockBox(paragraph: ParagraphBlock(id: BlockID(id), style: style, list: list, runs: text.isEmpty ? [] : [TextRun(text: text)]), mapper: mapper, width: 300)
    }

    func test_recomputeLayoutSpacingAndNeighborMargins() {
        let m = AttributedStringMapper()
        let stack = BlockStack(boxes: [box("a", "One", mapper: m), box("b", "Two", mapper: m)])
        XCTAssertEqual(stack.recompute(baseOffset: 0), 10)
        XCTAssertTrue((stack.boxes[0].nodeStart, stack.boxes[1].nodeStart) == (1, 6))
        let h = stack.layout(origin: CGPoint(x: 10, y: 20), width: 300)
        XCTAssertEqual(stack.boxes[0].frame.minX, 10, accuracy: 0.5)
        XCTAssertEqual(stack.boxes[0].frame.minY, 20, accuracy: 0.5)
        XCTAssertEqual(stack.boxes[1].frame.minY, stack.boxes[0].frame.maxY, accuracy: 0.5)
        XCTAssertGreaterThan(h, 0)

        let off = BlockStack(boxes: [box("a", "One", mapper: m)])
        _ = off.recompute(baseOffset: 100)
        XCTAssertTrue((off.boxes[0].nodeStart, off.boxes[0].leafRegions()[0].globalStart) == (101, 101))

        let ref = box("ref", "AAAA\nBBBB", mapper: m); ref.setWidth(300)
        let lineAdvance = ref.layout.caretRect(atOffset: 5).minY - ref.layout.caretRect(atOffset: 0).minY
        let listStack = BlockStack(boxes: [box("a", "Item", list: ListMembership(marker: .bullet), mapper: m),
                                           box("b", "Item", list: ListMembership(marker: .bullet), mapper: m)])
        listStack.layout(origin: .zero, width: 300)
        XCTAssertEqual((listStack.boxes[1] as! BlockBox).textOrigin.y - (listStack.boxes[0] as! BlockBox).textOrigin.y, lineAdvance, accuracy: 1.0)

        let boundary = BlockStack(boxes: [box("a", "Item", list: ListMembership(marker: .bullet), mapper: m), box("b", "Plain", mapper: m)])
        boundary.layout(origin: .zero, width: 300)
        XCTAssertGreaterThan((boundary.boxes[1] as! BlockBox).textOrigin.y - (boundary.boxes[0] as! BlockBox).textOrigin.y, lineAdvance + 10)

        for (s1, s2) in [(ParagraphStyleName.body, ParagraphStyleName.body), (.heading1, .heading2)] {
            let s = BlockStack(boxes: [box("a", "One", style: s1, mapper: m), box("b", "Two", style: s2, mapper: m)])
            s.layout(origin: .zero, width: 300)
            let a = s.boxes[0] as! BlockBox, b = s.boxes[1] as! BlockBox
            XCTAssertEqual(b.textOrigin.y - (a.textOrigin.y + a.layout.boundingHeight), 8, accuracy: 0.5)
        }

        let quote = BlockQuoteBox(blockQuote: BlockQuote(id: BlockID("q"), children: [para("qc", "q")]), mapper: m, width: 300)
        let table = TableBlockBox(table: TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 100), ColumnSpec(width: 100)],
            rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("a", ""), cell("b", "")])]), mapper: m, width: 300)
        for middle in [quote as CanvasBlock, table as CanvasBlock] {
            let above = box("above", "x", mapper: m), below = box("below", "x", mapper: m)
            BlockStack(boxes: [above, middle, below]).layout(origin: .zero, width: 300)
            XCTAssertGreaterThan(above.bottomInset, BlockBox.defaultVerticalInset)
            XCTAssertGreaterThan(below.topInset, BlockBox.defaultVerticalInset)
            XCTAssertEqual(above.topInset, BlockBox.defaultVerticalInset, accuracy: 0.5)
        }
    }

    func test_fullBleedMarginsContentHeightAndPlaceholders() throws {
        let v = DocumentCanvasSession()
        v.setModelBlocks([
            .core(para("a", "Hi")),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", caption: [TextRun(text: "Cap")])),
            .core(.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 100), ColumnSpec(width: 100)],
                rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("a", "Name"), cell("b", "Role")]),
                       Row(id: BlockID("r1"), cells: [cell("c", "Ada"), cell("d", "Eng")])]))),
        ], width: 390)
        v.frame = CGRect(x: 0, y: 0, width: 390, height: 600); v.layoutSubtreeIfNeeded()
        XCTAssertEqual((v.boxes[0] as! BlockBox).textOrigin.x, CanvasMetrics.pageMargin, accuracy: 0.5)
        let img = try XCTUnwrap(v.boxes[1] as? MediaBlockBox)
        XCTAssertTrue(img.mediaBleeds)
        XCTAssertEqual(img.mediaAreaFrame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(img.mediaAreaFrame.width, 390, accuracy: 0.5)
        XCTAssertEqual(img.textOrigin.x, CanvasMetrics.pageMargin, accuracy: 0.5)
        let t = v.boxes[2] as! TableBlockBox
        let r0c0 = t.cellRect(row: 0, column: 0)!
        XCTAssertGreaterThanOrEqual(r0c0.minX, CanvasMetrics.pageMargin)
        XCTAssertLessThanOrEqual((t.cells[0][0].boxes[0] as! BlockBox).textOrigin.x - r0c0.minX, TableBlockBox.cellPadding + 2)

        let vh = makeCanvas([para("a", "First", list: ListMembership(marker: .bullet, level: 0))], width: 400, host: true)
        var reported: CGFloat = -1
        vh.onContentSizeChange = { reported = vh.documentHeight }
        vh.setCaret(global: vh.boxes[0].textStart + 5)
        pressReturn(vh, shift: false, in: try XCTUnwrap(vh.window))
        vh.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(reported, 0)
        XCTAssertEqual(reported, vh.documentHeight, accuracy: 0.5)

        let emptyB = makeCanvas([para("a", "First", list: ListMembership(marker: .bullet, level: 0)), para("b", "", list: ListMembership(marker: .bullet, level: 0))], width: 400, host: true)
        let typedB = makeCanvas([para("a", "First", list: ListMembership(marker: .bullet, level: 0)), para("b", "x", list: ListMembership(marker: .bullet, level: 0))], width: 400, host: true)
        XCTAssertEqual(emptyB.documentHeight, typedB.documentHeight, accuracy: 0.5)

        let vGap = makeCanvas([
            .table(TableBlock(id: BlockID.generate(), columns: [ColumnSpec(width: 100)], rows: [Row(id: BlockID.generate(), isHeader: true, cells: [cell("c", "Cell")])])),
            codeBlock("cd", language: nil, "let x = 1"),
        ], width: 400)
        let laidOut = vGap.root.layout(origin: .zero, width: 400)
        XCTAssertGreaterThan(laidOut, vGap.boxes.reduce(0) { $0 + $1.height })
        XCTAssertEqual(vGap.documentHeight, laidOut, accuracy: 0.5)

        let vPh = DocumentCanvasSession()
        vPh.setModelBlocks([
            .media(MediaBlock(id: BlockID("image"), kind: .image, mediaID: "fixture")),
            .core(para("h", "", style: .heading1)),
            .core(para("blank", "")),
            .core(para("tail", "Mock text")),
        ], width: 390)
        vPh.frame = CGRect(x: 0, y: 0, width: 390, height: 600); vPh.layoutSubtreeIfNeeded()
        vPh.setCaret(global: vPh.boxes[1].textStart)
        XCTAssertEqual(vPh.placeholderDraws().map(\.text), ["Add caption…"])
        vPh.setCaret(global: vPh.boxes[2].textStart)
        let visible = vPh.placeholderDraws()
        XCTAssertEqual(visible.map(\.text), ["Add caption…", "Type something…"])
        XCTAssertEqual(visible.map(\.origin), [vPh.boxes[0].textOrigin, vPh.boxes[2].textOrigin])
        XCTAssertEqual(vPh.view.accessibilityPlaceholderValue(), "Add caption…")
        let bodyClip = vPh.boxes[2].frame.insetBy(dx: 1, dy: 1)
        XCTAssertEqual(vPh.placeholderDraws(in: bodyClip).map(\.text), ["Type something…"])
        let origHead = vPh.head
        vPh.setSelectionHead(global: vPh.boxes[3].textStart + 1)
        XCTAssertEqual(vPh.placeholderDraws().map(\.text), ["Add caption…"])
        XCTAssertTrue(vPh.placeholderDraws(in: bodyClip).isEmpty)
        vPh.setCaret(global: origHead)
        XCTAssertEqual(vPh.placeholderDraws(in: bodyClip).first?.origin, vPh.boxes[2].textOrigin)
    }

    func test_visibleRangeAndClippedDraw() throws {
        let blocks: [Block] = (0..<30).map { i in
            switch i {
            case 3: return .blockQuote(BlockQuote(id: BlockID.generate(), children: [para("q\(i)", "Quoted \(i)")], collapsed: false))
            case 4, 5: return para("l\(i)", "Bullet \(i)", list: ListMembership(marker: .bullet, level: 0))
            case 6: return codeBlock("c\(i)", language: "swift", "let x = \(i)")
            default: return para("p\(i)", "Paragraph \(i) quick brown fox jumps over the lazy dog.")
            }
        }
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        editor.document = Document(blocks: blocks)
        editor.layoutSubtreeIfNeeded()
        let canvas = editor.canvas
        let viewport = NSRect(x: 0, y: 0, width: 320, height: 240)
        let visible = canvas.root.visibleRange(in: viewport)
        XCTAssertTrue(visible.count > 0 && visible.count < canvas.boxes.count)
        for i in canvas.boxes.indices {
            XCTAssertEqual(visible.contains(i), canvas.boxes[i].frame.maxY >= viewport.minY && canvas.boxes[i].frame.minY <= viewport.maxY)
        }
        let rep = try XCTUnwrap(canvas.view.bitmapImageRepForCachingDisplay(in: viewport))
        canvas.view.cacheDisplay(in: viewport, to: rep)
        var nonEmpty = 0
        for y in stride(from: 0, to: min(rep.pixelsHigh, 200), by: 8) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 8) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 { nonEmpty += 1 }
            }
        }
        XCTAssertGreaterThan(nonEmpty, 20)
    }
}
