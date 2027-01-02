import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasPullQuoteClipboardTests: AppKitTestCase {
    private func canvas(_ blocks: [Block], pasteboard: FakePasteboard = FakePasteboard()) -> DocumentCanvasSession {
        let c = makeCanvas(blocks, width: 400)
        c.pasteboard = pasteboard
        return c
    }

    private func quoteCanvas() -> (DocumentCanvasSession, FakePasteboard) {
        let pb = FakePasteboard()
        let quote = PullQuote(id: BlockID("q"),
                              runs: [TextRun(text: "Quoted "), TextRun(text: "words", attributes: CharacterAttributes(bold: true))],
                              author: [TextRun(text: "Ada "), TextRun(text: "Lovelace", attributes: CharacterAttributes(underline: true))])
        return (canvas([.pullQuote(quote)], pasteboard: pb), pb)
    }

    private func regions(_ c: DocumentCanvasSession) throws -> (body: LeafTextRegion, author: LeafTextRegion) {
        let body = try XCTUnwrap(c.allLeafRegions().first { if case .pullQuote = $0.ref { return true }; return false })
        let author = try XCTUnwrap(c.allLeafRegions().first { if case .quoteAuthor = $0.ref { return true }; return false })
        return (body, author)
    }

    private func copiedQuote(_ c: DocumentCanvasSession, _ pb: FakePasteboard) throws -> PullQuote {
        c.copySelectionToPasteboard()
        let doc = try DocumentCodec.decode(XCTUnwrap(pb.richFragment))
        XCTAssertEqual(doc.blocks.count, 1)
        return try XCTUnwrap(doc.blocks.compactMap { if case let .pullQuote(q) = $0 { return q }; return nil }.first)
    }

    func test_selectAllAuthoredQuote_roundTripsAuthorAndAttributes() throws {
        let (source, pb) = quoteCanvas()
        let spans = try regions(source)
        source.selectAllText()
        XCTAssertEqual(source.selTo, spans.author.globalStart + spans.author.length)
        let quote = try copiedQuote(source, pb)
        XCTAssertEqual(quote.text, "Quoted words")
        XCTAssertEqual(quote.author.map(\.text).joined(), "Ada Lovelace")
        XCTAssertEqual(quote.runs.filter { $0.attributes.bold }.map(\.text).joined(), "words")
        XCTAssertEqual(quote.author.filter { $0.attributes.underline }.map(\.text).joined(), "Lovelace")
        XCTAssertTrue(quote.author.allSatisfy { !$0.attributes.bold && !$0.attributes.italic && $0.attributes.foreground == nil })
        XCTAssertNotEqual(quote.id, BlockID("q"))
        XCTAssertEqual(pb.string, "Quoted words\nAda Lovelace")

        let dest = canvas([para("p")], pasteboard: pb)
        let before = dest.currentBlocks()
        dest.setCaret(global: dest.boxes[0].textStart)
        let undo = withUndo(dest) { dest.pasteFromPasteboard() }
        guard case let .pullQuote(pasted) = dest.currentBlocks().first else { return XCTFail() }
        XCTAssertEqual(pasted.runs, quote.runs)
        XCTAssertEqual(pasted.author, quote.author)
        XCTAssertNotEqual(pasted.id, quote.id)
        undo.undo()
        XCTAssertEqual(dest.currentBlocks(), before)
        undo.redo()
        guard case let .pullQuote(redone) = dest.currentBlocks().first else { return XCTFail() }
        XCTAssertEqual(redone.author, quote.author)
    }

    func test_sliceRanges_copyExpectedBodyAuthorAndPlainText() throws {
        let cases: [(
            (LeafTextRegion, LeafTextRegion) -> (Int, Int),
            String, String, String
        )] = [
            ({ b, a in (a.globalStart + a.length, b.globalStart) }, "Quoted words", "Ada Lovelace", "Quoted words\nAda Lovelace"),
            ({ b, _ in (b.globalStart, b.globalStart + b.length) }, "Quoted words", "", "Quoted words"),
            ({ b, _ in (b.globalStart + 7, b.globalStart + 10) }, "wor", "", "wor"),
            ({ b, a in (b.globalStart + 7, a.globalStart + 7) }, "words", "Ada Lov", "words\nAda Lov"),
            ({ b, a in (b.globalStart, a.globalStart) }, "Quoted words", "", "Quoted words"),
        ]
        for (makeRange, expBody, expAuthor, expPlain) in cases {
            let (c, pb) = quoteCanvas()
            let s = try regions(c)
            c.selectedGlobalRange = makeRange(s.body, s.author)
            let q = try copiedQuote(c, pb)
            XCTAssertEqual(q.text, expBody)
            XCTAssertEqual(q.author.map(\.text).joined(), expAuthor)
            XCTAssertEqual(pb.string, expPlain)
        }
    }

    func test_boundaryPlainCopyAndRawNewlines() throws {
        let (c, pb) = quoteCanvas()
        let s = try regions(c)
        c.selectedGlobalRange = (s.body.globalStart + s.body.length, s.author.globalStart + 3)
        c.copySelectionToPasteboard()
        XCTAssertEqual(pb.string, "Ada")

        let pb2 = FakePasteboard()
        let raw = canvas([.pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "one\r\ntwo\n")], author: [TextRun(text: "\nAda\tLovelace")]))], pasteboard: pb2)
        raw.selectAllText()
        raw.copySelectionToPasteboard()
        XCTAssertEqual(pb2.string, "one\r\ntwo\n\n\nAda\tLovelace")

        pb2.string = "keep"
        raw.setCaret(global: raw.boxes[0].textStart)
        raw.copySelectionToPasteboard()
        XCTAssertEqual(pb2.string, "keep")
    }

    func test_authorOnlyCopyCutAndPaste() throws {
        for range in [0..<12, 4..<7] {
            let (source, pb) = quoteCanvas()
            source.selectAllText(); source.copySelectionToPasteboard()
            XCTAssertNotNil(pb.richFragment)
            let s = try regions(source)
            source.selectedGlobalRange = (s.author.globalStart + range.lowerBound, s.author.globalStart + range.upperBound)
            let expected = ("Ada Lovelace" as NSString).substring(with: NSRange(location: range.lowerBound, length: range.count))
            source.copySelectionToPasteboard()
            XCTAssertEqual(pb.string, expected)
            XCTAssertNil(pb.richFragment)
            let dest = canvas([para("p")], pasteboard: pb)
            dest.setCaret(global: dest.boxes[0].textStart)
            dest.pasteFromPasteboard()
            XCTAssertEqual(dest.currentParagraphs().map(\.text), [expected])
        }

        let (c, pb) = quoteCanvas()
        let s = try regions(c)
        c.selectedGlobalRange = (s.author.globalStart, s.author.globalStart + s.author.length)
        c.cut()
        XCTAssertEqual(pb.string, "Ada Lovelace")
        XCTAssertNil(pb.richFragment)
        let quote = try XCTUnwrap(c.boxes.first as? PullQuoteBox)
        XCTAssertEqual(quote.authorLength, 0)
        XCTAssertEqual(quote.textLayout.attributedString.string, "Quoted words")
        c.setCaret(global: quote.authorRegionStart)
        c.pasteFromPasteboard()
        XCTAssertEqual(quote.authorLayout.attributedString.string, "Ada Lovelace")
        XCTAssertEqual(quote.textLayout.attributedString.string, "Quoted words")
    }

    func test_emptyPartsAndUTF16AndNestedAndCrossBlock() throws {
        for (body, author, expRich, expPlain) in [
            ("", "Ada", true, "Ada"),
            ("Quote", "", true, "Quote"),
            ("", "", false, nil),
        ] as [(String, String, Bool, String?)] {
            let pb = FakePasteboard()
            let q = PullQuote(id: BlockID("q"), runs: body.isEmpty ? [] : [TextRun(text: body)], author: author.isEmpty ? [] : [TextRun(text: author)])
            let c = canvas([.pullQuote(q)], pasteboard: pb)
            c.selectAllText(); c.copySelectionToPasteboard()
            XCTAssertEqual(pb.richFragment != nil, expRich)
            if let expPlain { XCTAssertEqual(pb.string, expPlain) }
        }

        let pbU = FakePasteboard()
        let cU = canvas([.pullQuote(PullQuote(id: BlockID("q"), runs: [TextRun(text: "Q\u{1D11E}")], author: [TextRun(text: "A\u{1D11E}B")]))], pasteboard: pbU)
        let sU = try regions(cU)
        cU.selectedGlobalRange = (sU.body.globalStart, sU.author.globalStart + 3)
        let qU = try copiedQuote(cU, pbU)
        XCTAssertEqual(qU.text, "Q\u{1D11E}")
        XCTAssertEqual(qU.author.map(\.text).joined(), "A\u{1D11E}")

        let (original, pbN) = quoteCanvas()
        let nested = canvas([
            para("before", "Before"),
            .blockQuote(BlockQuote(id: BlockID("outer"), children: original.currentBlocks(), collapsed: false)),
            para("after", "After"),
        ], pasteboard: pbN)
        let sN = try regions(nested)
        nested.selectedGlobalRange = (sN.body.globalStart, sN.author.globalStart + sN.author.length)
        nested.copySelectionToPasteboard()
        let docN = try DocumentCodec.decode(XCTUnwrap(pbN.richFragment))
        guard case let .blockQuote(outer) = docN.blocks.first,
              case let .pullQuote(copied) = outer.children.first else { return XCTFail() }
        XCTAssertEqual(copied.text, "Quoted words")
        XCTAssertEqual(copied.author.map(\.text).joined(), "Ada Lovelace")

        let pbX = FakePasteboard()
        let cross = canvas(original.currentBlocks() + [para("p", "After")], pasteboard: pbX)
        let sX = try regions(cross)
        cross.selectedGlobalRange = (sX.author.globalStart + 4, cross.boxes[1].textStart + 2)
        cross.copySelectionToPasteboard()
        let docX = try DocumentCodec.decode(XCTUnwrap(pbX.richFragment))
        let paras = docX.blocks.compactMap { if case let .paragraph(p) = $0 { return p }; return nil }
        XCTAssertEqual(paras.map(\.text), ["Lovelace", "Af"])
        XCTAssertEqual(paras.first?.runs.filter { $0.attributes.underline }.map(\.text).joined(), "Lovelace")
        let dest = canvas([para("destination")], pasteboard: pbX)
        dest.setCaret(global: dest.boxes[0].textStart)
        dest.pasteFromPasteboard()
        XCTAssertEqual(dest.currentParagraphs().map(\.text), ["Lovelace", "Af"])
    }
}
