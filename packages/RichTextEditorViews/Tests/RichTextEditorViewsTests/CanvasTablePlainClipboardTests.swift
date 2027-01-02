import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTablePlainClipboardTests: XCTestCase {
    private func table(_ contents: [[[String]]] = [[["111"], ["333"]], [["222"], ["444"]]]) -> Block {
        .table(TableBlock(id: BlockID("table"), columns: (0..<(contents.first?.count ?? 0)).map { _ in ColumnSpec(width: 120) },
                          rows: contents.enumerated().map { row, cells in
            Row(id: BlockID("r\(row)"), cells: cells.enumerated().map { col, texts in
                let id = "r\(row)c\(col)"
                return Cell(id: BlockID(id), blocks: texts.enumerated().map { para(id + "p\($0.offset)", $0.element) })
            })
        }))
    }

    private func canvas(_ blocks: [Block]) -> (DocumentCanvasSession, FakePasteboard) {
        let c = makeCanvas(blocks, width: 400); let pb = FakePasteboard(); c.pasteboard = pb
        return (c, pb)
    }

    private func reg(_ c: DocumentCanvasSession, _ id: String) throws -> LeafTextRegion {
        try XCTUnwrap(region(c, .paragraph(BlockID(id))))
    }

    func test_tableSelectionDirectionsPartialsBoundariesAndUTF16() throws {
        let (c, pb) = canvas([table()])
        let a = try reg(c, "r0c0p0"), b = try reg(c, "r0c1p0"), d = try reg(c, "r1c0p0"), e = try reg(c, "r1c1p0")
        let before = c.currentBlocks()
        for range in [(a.globalStart, e.globalStart + e.length), (e.globalStart + e.length, a.globalStart)] {
            c.selectedGlobalRange = range; c.copySelectionToPasteboard()
            XCTAssertEqual(pb.string, "111\t333\n222\t444")
            XCTAssertEqual(c.text(inGlobalRange: range.0, range.1), "111333222444")
            XCTAssertEqual(c.currentBlocks(), before)
            XCTAssertEqual(try DocumentCodec.decode(XCTUnwrap(pb.richFragment)).blocks, before)
        }

        for (range, expected) in [
            ((a.globalStart + 1, e.globalStart + 2), "11\t333\n222\t44"),
            ((a.globalStart + 1, b.globalStart + 2), "11\t33"),
            ((b.globalStart + 1, d.globalStart + 2), "33\n22"),
            ((a.globalStart, b.globalStart), "111"),
            ((a.globalStart + a.length, b.globalStart + b.length), "333"),
        ] {
            c.selectedGlobalRange = range; c.copySelectionToPasteboard()
            XCTAssertEqual(pb.string, expected)
        }

        c.setCaret(global: a.globalStart); pb.string = "keep"; c.copySelectionToPasteboard()
        XCTAssertEqual(pb.string, "keep")

        let (cu, pbu) = canvas([table([[["A𝄞B\r\nC\tD"], ["other"]]])])
        let cell = try reg(cu, "r0c0p0")
        cu.selectedGlobalRange = (cell.globalStart + 1, cell.globalStart + cell.length - 1); cu.copySelectionToPasteboard()
        XCTAssertEqual(pbu.string, "𝄞B\r\nC\t")
    }

    func test_emptyCellsMultiParagraphsAndStructuralCopy() throws {
        let (c1, pb1) = canvas([table([[[""], ["A"], []], [[], [""], []], [["B"], [], [""]]])])
        c1.selectAllText(); c1.copySelectionToPasteboard()
        XCTAssertEqual(pb1.string, "\tA\t\n\t\t\nB\t\t")

        let (c2, pb2) = canvas([table([[[""], ["A"], [""]]])])
        c2.selectedGlobalRange = (try reg(c2, "r0c0p0").globalStart, try reg(c2, "r0c2p0").globalStart); c2.copySelectionToPasteboard()
        XCTAssertEqual(pb2.string, "\tA\t")

        let (ce, pbe) = canvas([table([[[""], [""]], [[""], [""]]])])
        ce.selectAllText(); ce.copySelectionToPasteboard(); XCTAssertEqual(pbe.string, "\t\n\t")
        ce.setCaret(global: try reg(ce, "r0c0p0").globalStart); ce.selectTable(.rows(0...1)); ce.copySelectionToPasteboard()
        XCTAssertEqual(pbe.string, "\t\n\t")

        let (cm, pbm) = canvas([table([[["first", "", "last"], [""]], [["next"], ["right"]]])])
        cm.setCaret(global: try reg(cm, "r0c0p0").globalStart)
        cm.selectTable(.rows(0...0)); cm.copySelectionToPasteboard(); XCTAssertEqual(pbm.string, "first\n\nlast\t")
        cm.selectTable(.columns(0...0)); cm.copySelectionToPasteboard(); XCTAssertEqual(pbm.string, "first\n\nlast\nnext")
        cm.selectedGlobalRange = (try reg(cm, "r0c0p0").globalStart + 2, try reg(cm, "r0c0p2").globalStart + 2); cm.copySelectionToPasteboard()
        XCTAssertEqual(pbm.string, "rst\n\nla")

        let (cs, pbs) = canvas([table()])
        cs.setCaret(global: try reg(cs, "r0c0p0").globalStart)
        for (sel, expected) in [
            (TableStructuralSelection.rows(1...1), "222\t444"),
            (.columns(1...1), "333\n444"),
            (.rows(0...1), "111\t333\n222\t444"),
            (.columns(0...1), "111\t333\n222\t444"),
        ] {
            cs.selectTable(sel); cs.copySelectionToPasteboard(); XCTAssertEqual(pbs.string, expected)
        }
    }

    func testCopyAndCutKeepTheLineBreaksBetweenBlocks() {
        let quote = Block.blockQuote(BlockQuote(id: BlockID("q"), children: [para("c", "three"), para("d", "four")], collapsed: false))
        for (from, to, expected) in [(0, 5, "one\n\ntwo\nthree\nfour\nfive"), (0, 1, "one\n"), (2, 3, "two\nthree")] {
            for cuts in [false, true] {
                let (view, pasteboard) = canvas([para("a", "one"), para("e"), para("b", "two"), quote, para("f", "five")])
                let texts = view.allLeafRegions()
                view.selectedGlobalRange = (texts[from].globalStart, texts[to].globalStart + texts[to].length)
                if cuts { view.cut() } else { view.copySelectionToPasteboard() }
                XCTAssertEqual(pasteboard.string, expected)
            }
        }
    }

    func test_nestedSurroundingFormattingAndPullQuoteCoexistence() throws {
        let (cn, pbn) = canvas([para("before", "before"), .blockQuote(BlockQuote(id: BlockID("outer"), children: [table()], collapsed: false)), para("after", "after")])
        cn.selectedGlobalRange = (try reg(cn, "r0c0p0").globalStart + 1, try reg(cn, "r1c1p0").globalStart + 2); cn.copySelectionToPasteboard()
        XCTAssertEqual(pbn.string, "11\t333\n222\t44")
        let docN = try DocumentCodec.decode(XCTUnwrap(pbn.richFragment))
        guard case let .blockQuote(outer) = docN.blocks.first, case let .table(copied) = outer.children.first else { return XCTFail() }
        XCTAssertTrue((copied.rowCount, copied.columnCount) == (2, 2))

        let (cp, pbp) = canvas([para("before", "before"), table(), para("after", "after")])
        cp.selectAllText(); cp.copySelectionToPasteboard()
        XCTAssertEqual(pbp.string, "before\n111\t333\n222\t444\nafter")

        let (cf, pbf) = canvas([.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120)], rows: [
            Row(id: BlockID("r"), cells: [Cell(id: BlockID("c"), blocks: [
                .paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "a"), TextRun(text: "BC", attributes: CharacterAttributes(underline: true))]))
            ])])
        ]))])
        let r = try reg(cf, "p"); cf.selectedGlobalRange = (r.globalStart + 1, r.globalStart + 2); cf.copySelectionToPasteboard()
        XCTAssertEqual(pbf.string, "B")
        let docF = try DocumentCodec.decode(XCTUnwrap(pbf.richFragment))
        guard case let .table(t) = docF.blocks.first, case let .paragraph(p) = t.rows[0].cells[0].blocks.first else { return XCTFail() }
        XCTAssertEqual(p.runs.filter { $0.attributes.underline }.map(\.text).joined(), "BC")

        let quote = Block.pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "Quote")], author: [TextRun(text: "Ada")]))
        let (cq, pbq) = canvas([
            .blockQuote(BlockQuote(id: BlockID("outer"), children: [quote, table()], collapsed: false)),
            .pullQuote(PullQuote(id: BlockID("after"), runs: [TextRun(text: "Other")], author: [TextRun(text: "Grace")]))
        ])
        cq.selectAllText(); cq.copySelectionToPasteboard()
        XCTAssertEqual(pbq.string, "Quote\nAda\n111\t333\n222\t444\nOther\nGrace")

        let (cx, pbx) = canvas([table(), quote])
        let r10 = try reg(cx, "r1c0p0"), auth = try XCTUnwrap(region(cx, .quoteAuthor(BlockID("q"))))
        for range in [(r10.globalStart + 1, auth.globalStart + 2), (auth.globalStart + 2, r10.globalStart + 1)] {
            cx.selectedGlobalRange = range; cx.copySelectionToPasteboard()
            XCTAssertEqual(pbx.string, "22\t444\nQuote\nAd")
        }
    }
}
