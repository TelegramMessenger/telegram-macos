import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorQuoteTests {
    @Test(arguments: [false, true])
    func blockQuoteStopsBeforeAnUnselectedParagraph(reversed: Bool) throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([para("a", "One"), para("b", "Two")])
        let first = canvas.boxes[0].textStart
        let second = canvas.boxes[1].textStart
        canvas.selectedGlobalRange = reversed ? (second, first) : (first, second)
        let undo = withUndo(canvas) { canvas.wrapInBlockQuote() }
        let quote = try #require(canvas.boxes.first as? BlockQuoteBox)
        #expect(quote.children.boxes.count == 1)
        #expect(runs(canvas, "b").map(\.text) == ["Two"])
        undo.undo()
        #expect(canvas.selectedText() == "One")

        canvas.selectedGlobalRange = (first, second + 1)
        canvas.wrapInBlockQuote()
        let both = try #require(canvas.boxes.first as? BlockQuoteBox)
        #expect(both.children.boxes.count == 2)
    }

    @Test func caretAtParagraphStartQuotesThatParagraph() throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([para("a", "One"), para("b", "Two")])
        canvas.setCaret(global: canvas.boxes[1].textStart)
        canvas.wrapInBlockQuote()
        let quote = try #require(canvas.boxes.last as? BlockQuoteBox)
        #expect(quote.children.boxes.count == 1)
        #expect(runs(canvas, "a").map(\.text) == ["One"])
    }

    @Test(arguments: ["", "Content"])
    func pullQuotePreservesLeadingEmptyParagraphs(last: String) throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([para("a"), para("b"), para("c", last), para("d", "Next")])
        canvas.selectedGlobalRange = (canvas.boxes[0].textStart, canvas.boxes[3].textStart)
        canvas.makePullQuote()
        let quote = try #require(canvas.boxes.first as? PullQuoteBox)
        #expect(quote.layout.attributedString.string == "\n\n" + last)
        canvas.makePullQuote()
        #expect(canvas.boxes.map { $0.textLayout.attributedString.string } == ["", "", last, "Next"])
    }

    @Test(arguments: [false, true])
    func pullQuoteKeepsAuthorInReadingOrder(combine: Bool) throws {
        guard #available(macOS 12, *) else { return }
        let author = TextRun(text: "Ada", attributes: CharacterAttributes(underline: true))
        let quote = PullQuote(id: BlockID("q"), runs: [TextRun(text: "Hello")], author: [author])
        let canvas = makeCanvas([.pullQuote(quote), para("p", "Next")])
        let start = canvas.boxes[0].textStart
        canvas.selectedGlobalRange = (start, combine ? canvas.boxes[1].textStart + 1 : start)
        let undo = withUndo(canvas) { canvas.makePullQuote() }
        if combine {
            let combined = try #require(canvas.boxes.first as? PullQuoteBox)
            #expect(combined.layout.attributedString.string == "Hello\nAda\nNext")
            canvas.makePullQuote()
        }
        let paragraphs = canvas.boxes.compactMap { ($0 as? BlockBox)?.currentParagraph() }
        #expect(paragraphs.map(\.text) == ["Hello", "Ada", "Next"])
        #expect(paragraphs.dropFirst().first?.runs.first?.attributes.underline == true)
        if !combine {
            undo.undo()
            let restored = try #require(canvas.boxes.first as? PullQuoteBox)
            #expect(restored.authorLayout.attributedString.string == "Ada")
        }
    }
}
