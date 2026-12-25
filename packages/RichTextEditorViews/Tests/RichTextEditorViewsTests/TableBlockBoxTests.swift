import XCTest
#if os(macOS)
import AppKit
#else
import Foundation
#endif
import LoomCore
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class TableBlockBoxTests: AppKitTestCase {
    private func alignedCell(_ id: String, _ text: String, hAlign: TextAlignment = .left) -> Cell {
        Cell(id: BlockID(id), blocks: [para(id + "p", text)], horizontalAlignment: hAlign)
    }

    private func table2x2(isHeader: Bool = false) -> TableBlock {
        TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                   rows: [
                       Row(id: BlockID("r0"), isHeader: isHeader, cells: [alignedCell("a", "Name"), alignedCell("b", "Role", hAlign: .center)]),
                       Row(id: BlockID("r1"), cells: [alignedCell("c", "Ada"), alignedCell("d", "Eng", hAlign: .center)]),
                   ])
    }

    func test_spansRoundTripEmptyCellsAndHeaderFormatting() {
        let v = makeCanvas([para("top", "Top"), .table(table2x2()), para("bot", "Bot")], width: 320, height: 600)
        let doc = Document(blocks: v.currentBlocks())
        let tree = DocumentTree.build(from: doc)
        XCTAssertEqual(v.documentSizeValue, DocumentTree.documentSize(doc))
        for id in ["ap", "bp", "cp", "dp"] {
            XCTAssertEqual(region(v, .paragraph(BlockID(id)))?.globalStart, PositionResolver.globalPosition(of: .paragraph(BlockID(id)), offset: 0, in: tree))
        }
        guard case .table(let out) = v.currentBlocks()[1] else { return XCTFail() }
        XCTAssertTrue((out.rowCount, out.columnCount) == (2, 2))

        let vEmpty = makeCanvas([.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
            rows: [
                Row(id: BlockID("r0"), cells: [alignedCell("a", ""), alignedCell("b", "Beta")]),
                Row(id: BlockID("r1"), cells: [alignedCell("c", ""), alignedCell("d", "")]),
            ]))], width: 320, height: 400)
        let et = vEmpty.boxes.first as! TableBlockBox
        let filledH = et.cells[0][1].boxes[0].height
        XCTAssertEqual(et.cells[0][0].boxes[0].height, filledH, accuracy: 1.0)
        XCTAssertEqual(et.cells[1][0].boxes[0].height, filledH, accuracy: 1.0)
        XCTAssertGreaterThan(et.cells[0][0].boxes[0].height, 20)

        let vh = makeCanvas([.table(table2x2(isHeader: true))], width: 320, height: 400)
        let ht = vh.boxes.first as! TableBlockBox
        func font(_ r: Int, _ c: Int) -> LoomFont { LoomFont.stored((ht.cells[r][c].boxes[0] as! BlockBox).layout.attributedString.attribute(.font, at: 0, effectiveRange: nil))! }
        #if os(macOS)
        func align(_ r: Int, _ c: Int) -> NSTextAlignment { ((ht.cells[r][c].boxes[0] as! BlockBox).layout.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment ?? .natural }
        #endif
        XCTAssertTrue(font(0, 0).isBold)
        XCTAssertTrue(font(0, 1).isBold)
        XCTAssertFalse(font(1, 0).isBold)
        XCTAssertFalse(font(1, 1).isBold)
        #if os(macOS)
        XCTAssertEqual(align(1, 1), .center); XCTAssertEqual(align(1, 0), .left)
        #else
        XCTAssertEqual((ht.cells[1][1].boxes[0] as! BlockBox).displayParagraphAttributes.alignment, .center)
        XCTAssertEqual((ht.cells[1][0].boxes[0] as! BlockBox).displayParagraphAttributes.alignment, .left)
        #endif
        guard case .table(let hout) = vh.currentBlocks()[0],
              case .paragraph(let hp) = hout.rows[0].cells[0].blocks[0],
              case .paragraph(let bp) = hout.rows[1].cells[1].blocks[0] else { return XCTFail() }
        XCTAssertFalse(hp.runs.first?.attributes.bold ?? true)
        XCTAssertEqual(hout.rows[1].cells[1].horizontalAlignment, .center)
        XCTAssertEqual(bp.paragraph.alignment, .natural)
    }

    func test_cachedTableAndQuoteLayoutInvalidatesOnEditsResizesAlignmentAndOverlays() throws {
        var spoilerAttrs = CharacterAttributes(); spoilerAttrs.spoiler = true
        var emojiAttrs = CharacterAttributes(); emojiAttrs.emoji = EmojiRef(id: "e1", instanceID: "inst1", altText: "😀")
        let overlayPara = ParagraphBlock(id: BlockID.generate(), runs: [
            TextRun(text: "secret", attributes: spoilerAttrs), TextRun(text: " "), TextRun(text: "\u{FFFC}", attributes: emojiAttrs)
        ])
        let table = TableBlock(id: BlockID.generate(), columns: [ColumnSpec(width: 100), ColumnSpec(width: 100)], rows: [
            Row(id: BlockID.generate(), isHeader: true, cells: [cell("h1", "H1"), cell("h2", "H2")]),
            Row(id: BlockID.generate(), isHeader: false, cells: [Cell(id: BlockID.generate(), blocks: [.paragraph(overlayPara)]), cell("b2", "B2")]),
        ])
        let quote = BlockQuote(id: BlockID.generate(), children: [para("qb", "Quoted body text")], collapsed: false)
        let v = DocumentCanvasSession()
        #if os(macOS)
        v.emojiLayerProvider = { _, _ in EditorEmojiLayer(CALayer()) }
        #endif
        v.setBlocks([para("lead", "Lead"), .table(table), .blockQuote(quote)], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600); v.layoutSubtreeIfNeeded()

        let t = try XCTUnwrap(v.boxes[1] as? TableBlockBox), bq = try XCTUnwrap(v.boxes[2] as? BlockQuoteBox)
        #if os(macOS)
        XCTAssertTrue(v.documentHasSpoilers); XCTAssertEqual(v.emojiLayers.count, 1)
        #else
        XCTAssertTrue(v.documentHasSpoilers)
        #endif
        let t0 = t.nodeStart, q0 = bq.nodeStart, c0 = t.cellTextStart(row: 1, column: 0), qc0 = bq.children.boxes[0].nodeStart

        v.setCaret(global: 5)
        v.view.insertText(" more", replacementRange: NSRange(location: NSNotFound, length: 0))
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(t.nodeStart, t0 + 5); XCTAssertEqual(bq.nodeStart, q0 + 5)
        XCTAssertEqual(t.cellTextStart(row: 1, column: 0), c0.map { $0 + 5 })
        XCTAssertEqual(bq.children.boxes[0].nodeStart, qc0 + 5)
        #if os(macOS)
        XCTAssertEqual(v.emojiLayers.count, 1)
        #endif

        let h0 = t.height, s0 = t.nodeSize
        v.setCaret(global: try XCTUnwrap(t.cellTextStart(row: 1, column: 0)))
        v.insertTableRowBelow(); v.layoutSubtreeIfNeeded()
        let t2 = try XCTUnwrap(v.boxes[1] as? TableBlockBox)
        XCTAssertGreaterThan(t2.height, h0); XCTAssertGreaterThan(t2.nodeSize, s0)

        let y0 = t2.cells[1][1].boxes[0].frame.minY
        t2.rowMinHeights[1] = 80; t2.cellVAlign[1][1] = .bottom; t2.recompute()
        XCTAssertGreaterThan(t2.cells[1][1].boxes[0].frame.minY, y0)

        v.frame = CGRect(x: 0, y: 0, width: 180, height: 600); v.setParagraphsWidthIfNeeded(180); v.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(t2.maxScrollX, 0)
        v.setCaret(global: try XCTUnwrap(t2.cellTextStart(row: 1, column: 1)))
        XCTAssertGreaterThan(t2.scrollX, 0)
    }
}
