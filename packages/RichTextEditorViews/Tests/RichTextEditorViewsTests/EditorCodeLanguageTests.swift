import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorCodeLanguageTests {
    @Test(arguments: [(nil, "javascript"), ("javascript", nil), ("swift", "js")] as [(String?, String?)])
    func typingStaysInCodeAfterLanguageChange(from: String?, to: String?) throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([codeBlock("c", language: from, "abcdef"), para("p", "Next")])
        let code = try #require(canvas.boxes.first as? CodeBlockBox)
        canvas.setCaret(global: code.textStart + 2)
        canvas.setCodeBlockLanguage(to)
        canvas.commitText("X")
        #expect(code.currentCode().text == "abXcdef")
        #expect(code.currentCode().language == to)
        #expect(runs(canvas, "p").map(\.text) == ["Next"])
    }

    @Test(arguments: [true, false])
    func selectionAcrossBlocksKeepsItsDirectionAndOffsets(reversed: Bool) {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([codeBlock("c", language: "js", "a🙂bc"), para("p", "Next")])
        let start = canvas.boxes[0].textStart + "a🙂".utf16.count
        let end = canvas.boxes[1].textStart + 2
        canvas.selectedGlobalRange = reversed ? (end, start) : (start, end)
        let (anchor, head) = canvas.selectedGlobalRange
        let language = "Swift🚀"
        let shift = language.utf16.count - "js".utf16.count
        let undo = withUndo(canvas) { canvas.setCodeBlockLanguage("  \(language)\n") }
        #expect(canvas.anchor == anchor + shift)
        #expect(canvas.head == head + shift)
        #expect(canvas.selectedText() == "bcNe")
        undo.undo()
        #expect(canvas.caretCodeBlockLanguage() == "js")
        #expect(canvas.anchor == anchor)
        #expect(canvas.head == head)
    }

    @Test func languageSelectionClampsToCharacterBoundaries() throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([codeBlock("c", language: "swift", "abc")])
        let label = try #require(region(canvas, .codeLanguage(BlockID("c"))))
        canvas.selectedGlobalRange = (label.globalStart + label.length, label.globalStart + 1)
        canvas.setCodeBlockLanguage("🚀")
        #expect(canvas.anchor == label.globalStart + "🚀".utf16.count)
        #expect(canvas.head == label.globalStart)
        #expect(canvas.selectedText() == "🚀")
        canvas.setCodeBlockLanguage(nil)
        #expect(canvas.anchor == label.globalStart)
        #expect(canvas.head == label.globalStart)
    }
}
