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

    @Test(arguments: [false, true])
    func blockQuoteLeavesASelectionWithMediaAlone(group: Bool) throws {
        guard #available(macOS 12, *) else { return }
        let caption = [TextRun(text: "Caption")]
        let media: CanvasModelBlock = group
            ? .mediaGroup(MediaGroupBlock(id: BlockID("m"), mediaIDs: ["one", "two"], caption: caption))
            : .media(MediaBlock(id: BlockID("m"), kind: .image, mediaID: "one", caption: caption))
        let canvas = makeCanvas([.core(para("a", "Above")), media, .core(para("z", "Below"))])
        let above = canvas.boxes[0].textStart, inCaption = canvas.boxes[1].textStart, below = canvas.boxes[2].textStart
        let before = canvas.currentModelBlocks()
        for selection in [(inCaption, inCaption), (above, below), (below, above)] {
            canvas.selectedGlobalRange = selection
            let undo = withUndo(canvas) { canvas.wrapInBlockQuote() }
            #expect(canvas.currentModelBlocks() == before)
            #expect(canvas.selectedGlobalRange == selection)
            #expect(!undo.canUndo)
        }
    }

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

    @Test(arguments: ["", "Content"])
    func pullQuotePreservesLeadingEmptyParagraphs(last: String) throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([para("a"), para("b"), para("c", last), para("d", "Next")])
        canvas.selectedGlobalRange = (canvas.boxes[0].textStart, canvas.boxes[3].textStart)
        canvas.makePullQuote()
        let quote = try #require(canvas.boxes.first as? PullQuoteBox)
        #expect(quote.layout.attributedString.string == "\n\n" + last)
        canvas.makePullQuote()
        #expect(canvas.boxes.map { $0.textLayout?.attributedString.string } == ["", "", last, "Next"])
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
