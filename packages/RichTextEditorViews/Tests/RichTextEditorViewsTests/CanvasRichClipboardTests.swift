import Foundation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasRichClipboardTests: AppKitTestCase {
    private func canvas(_ blocks: [Block]) -> DocumentCanvasSession {
        let v = makeCanvas(blocks, width: 400, height: 400)
        _ = hostInWindow(v); v.frame = CGRect(x: 0, y: 0, width: 400, height: 400); v.layoutSubtreeIfNeeded()
        return v
    }
    private func pasting(_ blocks: [Block]) -> (FakePasteboard, DocumentCanvasSession) {
        let v = canvas(blocks), pb = FakePasteboard()
        v.pasteboard = pb
        return (pb, v)
    }
    private func bold(_ t: String) -> TextRun { TextRun(text: t, attributes: CharacterAttributes(bold: true)) }

    func test_cut_leavesASelectionWithMediaAlone() {
        let caption = [TextRun(text: "Caption")]
        let media: [CanvasModelBlock] = [
            .media(MediaBlock(id: BlockID("m"), kind: .image, mediaID: "one", caption: caption)),
            .media(MediaBlock(id: BlockID("m"), kind: .image, mediaID: "one")),
            .mediaGroup(MediaGroupBlock(id: BlockID("m"), mediaIDs: ["one", "two"], caption: caption)),
        ]
        for block in media {
            let v = makeCanvas([.core(para("a", "Above")), block, .core(para("z", "Below"))])
            let pb = FakePasteboard()
            v.pasteboard = pb
            let above = v.boxes[0].textStart, node = v.boxes[1].nodeStart, inCaption = v.boxes[1].textStart, below = v.boxes[2].textStart
            let before = v.currentModelBlocks()
            for selection in [(above, below + 5), (below + 5, above), (node, inCaption), (node, below), (above, inCaption)] {
                v.selectedGlobalRange = selection
                v.copySelectionToPasteboard()
                let copied = pb.string
                pb.string = nil
                let undo = withUndo(v) { v.cut() }
                XCTAssertEqual(pb.string, copied)
                XCTAssertEqual(v.currentModelBlocks(), before)
                XCTAssertTrue(v.selectedGlobalRange == selection)
                XCTAssertFalse(undo.canUndo)
            }
        }
    }

    func test_pastingLinesInsideAQuoteKeepsThemAtTheCaretAsOneUndoStep() {
        let line = { (text: String) in Block.paragraph(ParagraphBlock(id: BlockID(text), runs: [TextRun(text: text)])) }
        let copied = Block.blockQuote(BlockQuote(id: BlockID("c"), children: [line("one"), line(""), line("\ttwo")]))
        for list in [nil, ListMembership(marker: .bullet)] {
            let example = para("e", "Example", list: list)
            for tail in [[], [line("")]] {
                for newline in ["\n", "\r\n", nil] {
                    let (pb, v) = pasting([.blockQuote(BlockQuote(id: BlockID("q"), children: [example]))] + tail)
                    let start = v.boxes[0].leafRegions()[0].globalStart, before = v.currentBlocks()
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

    func testPasteContextEnclosesNativeHostAndPlainImports() throws {
        for route in 0..<5 {
            let (pb, v) = pasting([para("p", "x")])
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
            XCTAssertEqual(v.currentParagraphs().map(\.text), route == 3 ? ["xhello", "world"] : ["xhello"])
            if route < 2 {
                XCTAssertEqual(v.currentParagraphs().flatMap(\.runs).filter { $0.attributes.bold }.map(\.text).joined(), "hello")
            }
        }
    }

    func testEmptyPasteRunsContextWithoutChangingContent() {
        let (pb, v) = pasting([para("p", "keep")])
        var contexts = 0
        v.withPasteContext = { paste in contexts += 1; paste() }
        v.pasteFromPasteboard()
        XCTAssertEqual(contexts, 1)
        XCTAssertEqual(v.currentParagraphs().map(\.text).joined(), "keep")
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
