import Foundation
import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorLinkTests {
    @Test(arguments: [RichTextEditorViews.MediaKind.image, .video, .file])
    func typingPastALinkAndUnlinkingRestoreCaptionColor(kind: RichTextEditorViews.MediaKind) throws {
        guard #available(macOS 12, *) else { return }
        let canvas = DocumentCanvasSession()
        let link = TextRun(text: "abc", attributes: CharacterAttributes(link: "https://example.com"))
        let media = MediaBlock(id: BlockID("m"), kind: kind, mediaID: "test", caption: [link])
        canvas.setModelBlocks([.media(media)], width: 320)
        let caption = try #require(region(canvas, .caption(media.id)))
        let start = caption.globalStart
        let end = start + caption.length
        func color(_ index: Int) -> Any? {
            caption.layout.attributedString.attribute(.foregroundColor, at: index, effectiveRange: nil)
        }

        canvas.setCaret(global: end)
        canvas.commitText("x")
        #expect(canvas.editorAppearance.linkColor.isEqual(color(0)))
        #expect(canvas.editorAppearance.secondaryForeground.isEqual(color(3)))
        canvas.selectedGlobalRange = (start, end)
        canvas.removeLink()
        #expect(canvas.editorAppearance.secondaryForeground.isEqual(color(0)))
        #expect(canvas.currentLink() == nil)
    }

    @Test func unlinkStaysInsideTheSelection() {
        guard #available(macOS 12, *) else { return }
        let url = "https://example.com"
        let link = TextRun(text: "abcd", attributes: CharacterAttributes(link: url))
        let canvas = makeCanvas([.paragraph(ParagraphBlock(id: BlockID("p"), runs: [link]))])
        selectParagraph(canvas, "p", 1, 3)
        canvas.removeLink()
        let result = runs(canvas, "p")
        #expect(result.map(\.text) == ["a", "bc", "d"])
        #expect(result.map(\.attributes.link) == [url, nil, url])
    }

    @Test func unlinkOnlyTouchesLinkedTextInAMixedSelection() throws {
        guard #available(macOS 12, *) else { return }
        let link = TextRun(text: "link", attributes: CharacterAttributes(link: "https://example.com"))
        let neighbor = TextRun(text: "word", attributes: CharacterAttributes(underline: true))
        let paragraph = ParagraphBlock(id: BlockID("p"), runs: [link, neighbor])
        let canvas = makeCanvas([.paragraph(paragraph)])
        selectParagraph(canvas, "p", 0, 8)
        let undo = withUndo(canvas) { canvas.removeLink() }
        let result = runs(canvas, "p")
        #expect(result.allSatisfy { $0.attributes.link == nil })
        #expect(result.filter { $0.attributes.underline }.map(\.text) == ["word"])
        let box = try #require(canvas.boxes.first as? BlockBox)
        let color = box.layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)
        #expect(canvas.editorAppearance.defaultForeground.isEqual(color))
        undo.undo()
        #expect(runs(canvas, "p").first?.attributes.link == link.attributes.link)
        #expect(runs(canvas, "p").last?.attributes.underline == true)
    }
}
