import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasRichClipboardTests: AppKitTestCase {
    private func canvas(_ blocks: [Block]) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setBlocks(blocks, width: 400)
        _ = hostInWindow(v); v.frame = CGRect(x: 0, y: 0, width: 400, height: 400); v.layoutSubtreeIfNeeded()
        return v
    }
    private func bold(_ t: String) -> TextRun { TextRun(text: t, attributes: CharacterAttributes(bold: true)) }
    private func paras(_ v: DocumentCanvasSession) -> [ParagraphBlock] {
        v.currentBlocks().compactMap { if case .paragraph(let p) = $0 { return p } else { return nil } }
    }

    func test_selectedFragment_slicesRunsWithAttributes() {
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "ab"), bold("CD")]))])
        v.selectedGlobalRange = (v.boxes[0].textStart + 1, v.boxes[0].textStart + 3)
        guard case .paragraph(let p) = v.selectedFragment().first else { return XCTFail() }
        XCTAssertEqual(p.runs.map(\.text).joined(), "bC")
        XCTAssertEqual(p.runs.first(where: { $0.attributes.bold })?.text, "C", "only the 'C' half keeps bold")
        XCTAssertEqual(p.runs.first(where: { !$0.attributes.bold })?.text, "b")
    }

    func test_copyPaste_preservesBoldWithinEditor() {
        let pb = FakePasteboard()
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "x"), bold("BOLD"), TextRun(text: "y")]))])
        v.pasteboard = pb
        v.selectedGlobalRange = (v.boxes[0].textStart + 1, v.boxes[0].textStart + 5)
        v.copySelectionToPasteboard()
        XCTAssertEqual(pb.string, "BOLD", "plain text is on the pasteboard too")
        XCTAssertNotNil(pb.richFragment, "the rich fragment is written")

        v.setCaret(global: v.boxes[0].textStart + v.boxes[0].textLength)
        v.pasteFromPasteboard()
        let runs = paras(v).first!.runs
        XCTAssertEqual(runs.map(\.text).joined(), "xBOLDyBOLD")
        XCTAssertEqual(runs.filter { $0.attributes.bold }.map(\.text).joined(), "BOLDBOLD", "pasted run keeps bold")
    }

    func test_fragmentEndingInTable_placesCaretInTailOrAtTableBoundary() {
        for includeFirstParagraph in [false, true] {
            for offset in [0, 2] {
                let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "ab")]))])
                v.setCaret(global: v.boxes[0].textStart + offset)
                let table = Block.table(.empty(rows: 2, columns: 2))
                let title = Block.paragraph(ParagraphBlock(id: BlockID("h"), style: .heading1, runs: [TextRun(text: "Title")]))
                v.insertFragment(includeFirstParagraph ? [title, table] : [table])
                let expected = offset == 0 ? ["ab"] : (includeFirstParagraph ? ["abTitle"] : ["ab", ""])
                let texts = paras(v).map(\.text)
                XCTAssertEqual(texts, offset == 0 && includeFirstParagraph ? ["Title", "ab"] : expected)
                XCTAssertEqual(v.boxes.last is TableBlockBox, offset == 2 && includeFirstParagraph)
                XCTAssertEqual(v.head, v.boxes.last?.textStart)
                XCTAssertEqual(v.anchor, v.head)
            }
        }
    }

    func test_fragmentUsesUTF16OffsetsAcrossCombinedCharacters() throws {
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [
            TextRun(text: "a"), bold("e\u{301}👋🏽"), TextRun(text: "b"),
        ]))])
        let start = v.boxes[0].textStart
        v.selectedGlobalRange = (start + 1, start + 7)
        guard case .paragraph(let fragment) = try XCTUnwrap(v.selectedFragment().first) else { return XCTFail() }
        XCTAssertEqual(fragment.text, "e\u{301}👋🏽")
        XCTAssertTrue(fragment.runs.filter { $0.attributes.bold }.map(\.text).joined().hasPrefix("e\u{301}"))
    }

    func test_paste_multiParagraphFragment_splitsAndMergesBoundaries() {
        let pb = FakePasteboard()
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "HelloWorld")]))])
        v.pasteboard = pb
        let fragment = [Block.paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "A")])),
                        Block.paragraph(ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "B")]))]
        pb.richFragment = try! DocumentCodec.encode(Document(blocks: fragment))
        v.setCaret(global: v.boxes[0].textStart + 5)
        v.pasteFromPasteboard()
        XCTAssertEqual(paras(v).map { $0.runs.map(\.text).joined() }, ["HelloA", "BWorld"])
    }

    func test_paste_plainMultiLine_createsParagraphs() {
        let pb = FakePasteboard(); pb.string = "one\ntwo\nthree"
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: []))])
        v.pasteboard = pb
        v.setCaret(global: v.boxes[0].textStart)
        v.pasteFromPasteboard()
        XCTAssertEqual(paras(v).map { $0.runs.map(\.text).joined() }, ["one", "two", "three"])
    }

    func test_pastingLinesInsideAQuoteKeepsThemAtTheCaretAsOneUndoStep() {
        let line = { (text: String) in Block.paragraph(ParagraphBlock(id: BlockID(text), runs: [TextRun(text: text)])) }
        let copied = Block.blockQuote(BlockQuote(id: BlockID("c"), children: [line("one"), line(""), line("\ttwo")]))
        for list in [nil, ListMembership(marker: .bullet)] {
            let example = Block.paragraph(ParagraphBlock(id: BlockID("e"), list: list, runs: [TextRun(text: "Example")]))
            for tail in [[], [line("")]] {
                for newline in ["\n", "\r\n", nil] {
                    let v = canvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [example]))] + tail), pb = FakePasteboard()
                    let start = v.boxes[0].leafRegions()[0].globalStart, before = v.currentBlocks()
                    v.pasteboard = pb
                    v.setCaret(global: start + 1)
                    pb.string = newline.map { "one\($0)\($0)\ttwo" }
                    if newline == nil { pb.richFragment = try! DocumentCodec.encode(Document(blocks: [copied])) }
                    let undo = withUndo(v) { v.pasteFromPasteboard() }
                    guard case .blockQuote(let quote) = v.currentBlocks()[0] else { return XCTFail() }
                    XCTAssertEqual(quote.children.map { DocumentEditor.plainText(of: [$0]) }, ["Eone", "", "\ttwoxample"])
                    XCTAssertEqual(v.currentBlocks().count, before.count)
                    XCTAssertEqual(v.text(inGlobalRange: start, v.head), "Eone\ttwo")
                    undo.undo()
                    XCTAssertEqual(v.currentBlocks(), before)
                }
            }
        }
        let hollow = Block.blockQuote(BlockQuote(id: BlockID("h"), children: []))
        for (offset, length, empty) in [(0, 2, hollow), (3, 2, .blockQuote(BlockQuote(id: BlockID("n"), children: [hollow]))), (3, 0, .table(.empty(rows: 1, columns: 1)))] {
            let v = canvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [line("Example")]))])
            let start = v.boxes[0].leafRegions()[0].globalStart, before = v.currentBlocks()
            v.selectedGlobalRange = (start + offset, start + offset + length)
            v.insertFragment([empty])
            XCTAssertEqual(v.currentBlocks(), before)
        }
    }

    func test_cutAndPasteInsideCodeKeepsLinesAndTabs() {
        let text = "if ready:\n\tprint(42)\nprint(17)", code = Block.code(CodeBlock(id: BlockID("c"), runs: [TextRun(text: "")]))
        let quote = Block.blockQuote(BlockQuote(id: BlockID("q"), children: [code]))
        for block in [code, quote, .pullQuote(PullQuote(id: BlockID("pq"), runs: []))] {
            let v = canvas([block]), pb = FakePasteboard(), start = v.boxes[0].leafRegions().last!.globalStart
            v.pasteboard = pb
            v.setCaret(global: start)
            pb.string = text.replacingOccurrences(of: "\n", with: "\r\n")
            v.pasteFromPasteboard()
            XCTAssertEqual(v.text(inGlobalRange: start, v.head), text)
            v.selectedGlobalRange = (start, v.head)
            v.cut()
            v.pasteFromPasteboard()
            XCTAssertEqual(v.text(inGlobalRange: start, v.head), text)
        }
    }

    func test_copyWholeDocument_extractsBlocksWithStyles() {
        let v = canvas([
            .paragraph(ParagraphBlock(id: BlockID("p1"), style: .heading1, runs: [TextRun(text: "Title")])),
            .paragraph(ParagraphBlock(id: BlockID("p2"), runs: [TextRun(text: "body")])),
        ])
        v.selectedGlobalRange = (v.boxes[0].textStart, v.boxes[1].textStart + v.boxes[1].textLength)
        let frag = v.selectedFragment().compactMap { if case .paragraph(let p) = $0 { return p } else { return nil } }
        XCTAssertEqual(frag.map { $0.runs.map(\.text).joined() }, ["Title", "body"])
        XCTAssertEqual(frag.first?.style, .heading1, "the extracted fragment keeps each block's style")
    }

    func test_paste_intoEmptyParagraph_preservesBlockStyles() {
        let pb = FakePasteboard()
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: []))])
        v.pasteboard = pb
        let fragment = [Block.paragraph(ParagraphBlock(id: BlockID("h"), style: .heading1, runs: [TextRun(text: "Title")])),
                        Block.paragraph(ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "body")]))]
        pb.richFragment = try! DocumentCodec.encode(Document(blocks: fragment))
        v.setCaret(global: v.boxes[0].textStart)
        v.pasteFromPasteboard()
        let ps = paras(v)
        XCTAssertEqual(ps.map { $0.runs.map(\.text).joined() }, ["Title", "body"])
        XCTAssertEqual(ps.first?.style, .heading1, "a heading pasted into an empty paragraph keeps its style")
    }

    func testPasteContextEnclosesNativeHostAndPlainImports() throws {
        for route in 0..<5 {
            let pb = FakePasteboard()
            let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "x")]))])
            v.pasteboard = pb
            v.setCaret(global: v.boxes[0].textStart + v.boxes[0].textLength)
            let fragment = [Block.paragraph(ParagraphBlock(id: BlockID("pasted"), runs: [bold("hello")]))]
            pb.string = route == 3 ? "hello\r\nworld" : "hello"
            if route == 0 { pb.richFragment = try DocumentCodec.encode(Document(blocks: fragment)) }
            if route == 4 { pb.richFragment = Data("invalid".utf8) }
            var active = false, contexts = 0, mutations = 0, hostCalls = 0
            v.withPasteContext = { paste in
                contexts += 1
                active = true
                defer { active = false }
                paste()
            }
            v.hostPasteFragmentProvider = {
                XCTAssertTrue(active)
                hostCalls += 1
                return route == 1 ? fragment : nil
            }
            v.onSelectionOrFormatChange = {
                XCTAssertTrue(active)
                mutations += 1
            }
            v.pasteFromPasteboard()
            XCTAssertFalse(active)
            XCTAssertEqual(contexts, 1)
            XCTAssertEqual(hostCalls, route == 0 ? 0 : 1)
            XCTAssertGreaterThan(mutations, 0)
            XCTAssertEqual(paras(v).map { $0.runs.map(\.text).joined() }, route == 3 ? ["xhello", "world"] : ["xhello"])
            if route < 2 {
                XCTAssertEqual(paras(v).flatMap(\.runs).filter { $0.attributes.bold }.map(\.text).joined(), "hello")
            }
        }
    }

    func testEmptyPasteRunsContextWithoutChangingContent() {
        let pb = FakePasteboard()
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "keep")]))])
        v.pasteboard = pb
        var contexts = 0
        v.withPasteContext = { paste in contexts += 1; paste() }
        v.pasteFromPasteboard()
        XCTAssertEqual(contexts, 1)
        XCTAssertEqual(paras(v).flatMap(\.runs).map(\.text).joined(), "keep")
    }

    func testEditorPasteContextCanBeCleared() {
        let editor = RichTextEditorView(frame: .zero)
        let pb = FakePasteboard()
        editor.canvas.pasteboard = pb
        var contexts = 0
        editor.canvas.withPasteContext = { paste in contexts += 1; paste() }
        XCTAssertNotNil(editor.canvas.withPasteContext)
        editor.canvas.pasteFromPasteboard()
        XCTAssertEqual(contexts, 1)
        editor.canvas.withPasteContext = nil
        XCTAssertNil(editor.canvas.withPasteContext)
        editor.canvas.pasteFromPasteboard()
        XCTAssertEqual(contexts, 1)
    }
}
