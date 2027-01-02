import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorQuoteTests {
    @Test(arguments: [["first 😀 line\nsecond line"], ["first 😀 line", "second line"]], [(3, 3), (13, 13), (20, 20), (25, 25), (6, 20), (20, 6)])
    func blockChangesKeepTheCaretAndTheSelectionInTheText(blocks: [String], selection: (Int, Int)) {
        guard #available(macOS 12, *) else { return }
        let quote = DocumentCanvasSession.wrapInBlockQuote, code = DocumentCanvasSession.makeCodeBlock, pull = DocumentCanvasSession.makePullQuote
        for changes in [[quote], [code], [pull], [quote, DocumentCanvasSession.unwrapBlockQuoteLevel], [code, code], [pull, pull]] {
            let canvas = makeCanvas(blocks.enumerated().map { para("\($0.offset)", $0.element) } + [para("end", "Next")])
            func position(_ offset: Int) -> Int { blocks.count == 2 && offset > 13 ? canvas.boxes[1].textStart + offset - 14 : canvas.boxes[0].textStart + offset }
            canvas.selectedGlobalRange = (position(selection.0), position(selection.1))
            let selected = canvas.selectedText().filter { $0 != "\n" }
            for change in changes {
                let before = canvas.selectedGlobalRange, undo = withUndo(canvas) { change(canvas)() }
                undo.undo()
                #expect(canvas.selectedGlobalRange == before)
                undo.redo()
                #expect(canvas.selectedText().filter { $0 != "\n" } == selected && (canvas.anchor < canvas.head) == (selection.0 < selection.1))
            }
            guard selected.isEmpty else { continue }
            canvas.commitText("|")
            var expected = "first 😀 line\nsecond line\nNext"
            expected.insert("|", at: String.Index(utf16Offset: selection.0, in: expected))
            #expect(canvas.allLeafRegions().map(\.layout.attributedString.string).filter { !$0.isEmpty }.joined(separator: "\n") == expected)
        }
    }

    @Test func typingLaysAQuoteOutOnceAndOnlyForItsOwnText() throws {
        guard #available(macOS 12, *) else { return }
        let content = BlockQuote(id: BlockID("q"), children: [para("b", "Two"), para("c", "Three")], collapsed: false)
        let canvas = makeCanvas([para("a", "One"), .blockQuote(content), para("d", "Next")])
        let quote = try #require(canvas.boxes[1] as? BlockQuoteBox), marked = quote.children.boxes[1], place = marked.frame
        for (edited, isInQuote) in [(canvas.boxes[0], false), (canvas.boxes[2], false), (quote.children.boxes[0], true), (marked, true)] {
            marked.frame = .zero
            canvas.setCaret(global: edited.textStart)
            canvas.commitText("x")
            #expect(marked.frame == (isInQuote ? place : .zero))
            marked.frame = .zero
            canvas.layoutSubtreeIfNeeded()
            #expect(marked.frame == .zero)
        }
    }
}
