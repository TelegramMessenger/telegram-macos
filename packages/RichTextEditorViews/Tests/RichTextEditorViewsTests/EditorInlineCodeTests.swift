import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorInlineCodeTests {
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func inlineCodeRoundTripsEmphasis(bold: Bool, italic: Bool) {
        guard #available(macOS 12, *) else { return }
        let mapper = AttributedStringMapper()
        let source = CharacterAttributes(bold: bold, italic: italic, inlineCode: true)
        let rendered = mapper.attributes(for: source, style: .body)
        #expect(mapper.characterAttributes(from: rendered) == source)
    }

    @Test(arguments: [true, false])
    func selectionKeepsEmphasisInEitherOrder(codeFirst: Bool) throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([para("p", "abc")])
        selectParagraph(canvas, "p", 0, 3)
        if codeFirst { canvas.toggleInlineCode() }
        canvas.toggleBold()
        canvas.toggleItalic()
        if !codeFirst { canvas.toggleInlineCode() }

        let restored = makeCanvas(canvas.currentBlocks())
        let code = try #require(runs(restored, "p").first?.attributes)
        #expect(code.bold && code.italic && code.inlineCode)
        selectParagraph(restored, "p", 0, 3)
        restored.toggleInlineCode()
        let plain = try #require(runs(restored, "p").first?.attributes)
        #expect(plain.bold && plain.italic && !plain.inlineCode)
    }

    @Test func pendingCodeToggleKeepsEmphasisAcrossTyping() {
        guard #available(macOS 12, *) else { return }
        let (canvas, start) = canvasWith("")
        canvas.setCaret(global: start)
        canvas.toggleBold()
        canvas.toggleItalic()
        canvas.toggleInlineCode()
        canvas.commitText("a")
        canvas.toggleInlineCode()
        canvas.commitText("b")

        let typed = runs(canvas, "p")
        #expect(typed.map(\.text) == ["a", "b"])
        #expect(typed.map(\.attributes.inlineCode) == [true, false])
        #expect(typed.allSatisfy { $0.attributes.bold && $0.attributes.italic })
    }
}
