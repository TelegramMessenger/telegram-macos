import Foundation
import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

@MainActor
struct EditorAlignmentTests {
    @Test(arguments: [TextAlignment.left, .natural, .justified, .center, .right])
    func emptyBodyKeepsThePlaceholderAtLeadingCaretsOnly(alignment: TextAlignment) throws {
        guard #available(macOS 12, *) else { return }
        let paragraph = ParagraphBlock(id: BlockID("p"), paragraph: ParagraphAttributes(alignment: alignment))
        let canvas = makeCanvas([.paragraph(paragraph)], width: 400)
        let box = try #require(canvas.boxes.first as? BlockBox)
        canvas.setCaret(global: box.textStart)
        let x = canvas.currentCaretRect().minX
        let expected = alignment == .center ? box.frame.midX : alignment == .right ? box.frame.maxX : box.frame.minX
        #expect(abs(x - expected) < 0.5)
        #expect(canvas.placeholderDraws().isEmpty == (x > box.frame.minX))
        #expect(canvas.accessibility.placeholder != nil)
        #expect(canvas.accessibilityRect(for: NSRange(location: 0, length: 0)).minX == x)
    }

    @Test(arguments: [(TextAlignment.left, 0.0), (.natural, 0.0), (.justified, 0.0), (.center, 0.5), (.right, 1.0)])
    func emptyParagraphUsesIndentedLineWidth(alignment: TextAlignment, fraction: Double) throws {
        guard #available(macOS 12, *) else { return }
        let paragraph = ParagraphBlock(id: BlockID("p"),
                                       paragraph: ParagraphAttributes(alignment: alignment, firstLineIndent: 8),
                                       list: ListMembership(marker: .bullet, level: 1))
        let canvas = makeCanvas([.paragraph(paragraph)], width: 400)
        let box = try #require(canvas.boxes.first as? BlockBox)
        let indent = 8 + StyleSheet.listIndentStep + StyleSheet.listMarkerSpacing
        let expected = box.textOrigin.x + indent + (box.frame.width - indent) * CGFloat(fraction)
        #expect(abs(canvas.caretRect(forGlobal: box.textStart).minX - expected) < 0.5)
    }
}
