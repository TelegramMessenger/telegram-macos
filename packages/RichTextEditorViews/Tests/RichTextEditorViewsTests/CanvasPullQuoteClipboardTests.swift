import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasPullQuoteClipboardTests: AppKitTestCase {
    private func canvas(_ blocks: [Block], pasteboard: FakePasteboard) -> DocumentCanvasSession {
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
}
