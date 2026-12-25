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

    #if os(macOS)
    @Test func emptyCellFollowsColumnAlignmentAcrossEdits() throws {
        guard #available(macOS 12, *) else { return }
        let row = Row(id: BlockID("row"), cells: [cell("a", ""), cell("b", "abc")])
        let table = TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)], rows: [row])
        let canvas = makeCanvas([.table(table)])
        let initial = try #require(canvas.boxes.first(where: { $0 is TableBlockBox }) as? TableBlockBox)
        let start = try #require(initial.cellTextStart(row: 0, column: 0))
        canvas.setCaret(global: start)

        for (alignment, fraction) in [(TextAlignment.center, CGFloat(0.5)), (.right, 1), (.left, 0)] {
            canvas.setTableColumnAlignment(alignment)
            canvas.layoutSubtreeIfNeeded()
            let box = try #require(canvas.activeStack(at: start)?.box as? BlockBox)
            let expected = box.textOrigin.x + box.frame.width * fraction
            #expect(abs(canvas.caretRect(forGlobal: start).minX - expected) < 0.5)
            canvas.insert("a", replacing: NSRange(location: NSNotFound, length: 0))
            canvas.layoutSubtreeIfNeeded()
            let leading = canvas.caretRect(forGlobal: start).minX
            let trailing = canvas.caretRect(forGlobal: start + 1).minX
            #expect(trailing > leading)
            #expect(abs(leading + (trailing - leading) * fraction - expected) < 1)

            canvas.performDeleteBackward()
            canvas.layoutSubtreeIfNeeded()
            #expect(box.length == 0)
            #expect(abs(canvas.caretRect(forGlobal: start).minX - expected) < 0.5)
            #expect(box.currentParagraph().paragraph.alignment == .natural)
        }
    }
    #endif
}
