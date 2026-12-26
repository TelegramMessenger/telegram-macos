import Foundation
import LoomCore
import LoomUI
import PlatformServices
import RichTextEditorCore
import enum RichTextEditorCore.TextAlignment
@testable import RichTextEditorViews
import XCTest

@available(macOS 12, *)
final class CanvasTextRulesTests: AppKitTestCase {
    private func layout(multiple: CGFloat) -> BlockLayout {
        var paragraph = PlatformParagraph()
        paragraph.lineHeightMultiple = multiple
        return BlockLayout(attributedString: NSAttributedString(string: "Hi", attributes: [.font: LoomFont.systemFont(ofSize: 16), .paragraphStyle: paragraph.attribute]), width: 300)
    }

    func test_firstLineBaselineFromTop_growsWithLineHeightMultiple() {
        let plain = layout(multiple: 1).firstLineBaselineFromTop ?? 0
        let tall  = layout(multiple: 1.5).firstLineBaselineFromTop ?? 0
        XCTAssertGreaterThan(tall, plain)
    }

    func test_toggleBoldAndItalic_toggleOffWhenSelectionIncludesUnicodeEmoji() throws {
        let v = makeCanvas([para("p", "Hello 😀 world")], width: 320, height: 200)
        let r = try XCTUnwrap(v.allLeafRegions().first)
        let storage = r.layout.flow.text
        storage.addAttribute(.font, value: try XCTUnwrap(emojiFont(size: 14)), range: (storage.string as NSString).range(of: "😀"))
        v.selectedGlobalRange = (r.globalStart, r.globalStart + r.length)
        v.toggleBold(); XCTAssertTrue(v.currentCharacterFormatState().bold)
        v.toggleBold(); XCTAssertFalse(v.currentCharacterFormatState().bold)
        XCTAssertFalse(v.currentParagraphs()[0].runs.contains { $0.attributes.bold })
        v.toggleItalic(); XCTAssertTrue(v.currentCharacterFormatState().italic)
        v.toggleItalic(); XCTAssertFalse(v.currentCharacterFormatState().italic)
        XCTAssertFalse(v.currentParagraphs()[0].runs.contains { $0.attributes.italic })
    }

    func test_indentOnEmptyTrailingSoftLine_caretSitsAtIndent() {
        let (v, _) = host([ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "hello\n")])])
        v.setCaret(global: v.boxes[0].textStart + 6)
        v.indent()
        let after = v.caretRect(forGlobal: v.head)
        XCTAssertEqual(after.minX, v.boxes[0].textOrigin.x + 24, accuracy: 0.5,
                       "the caret on the trailing soft line honors the paragraph indent")
    }

    func testEmptyCellFollowsColumnAlignmentAcrossEdits() throws {
        let row = Row(id: BlockID("row"), cells: [cell("a", ""), cell("b", "abc")])
        let table = TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)], rows: [row])
        let canvas = makeCanvas([.table(table)])
        let initial = try XCTUnwrap(canvas.boxes.first(where: { $0 is TableBlockBox }) as? TableBlockBox)
        let start = try XCTUnwrap(initial.cellTextStart(row: 0, column: 0))
        canvas.setCaret(global: start)

        for (alignment, fraction) in [(TextAlignment.center, CGFloat(0.5)), (.right, 1), (.left, 0)] {
            canvas.setTableColumnAlignment(alignment)
            canvas.layoutSubtreeIfNeeded()
            let box = try XCTUnwrap(canvas.activeStack(at: start)?.box as? BlockBox)
            let expected = box.textOrigin.x + box.frame.width * fraction
            XCTAssertTrue(abs(canvas.caretRect(forGlobal: start).minX - expected) < 0.5)
            canvas.insert("a", replacing: NSRange(location: NSNotFound, length: 0))
            canvas.layoutSubtreeIfNeeded()
            let leading = canvas.caretRect(forGlobal: start).minX
            let trailing = canvas.caretRect(forGlobal: start + 1).minX
            XCTAssertTrue(trailing > leading)
            XCTAssertTrue(abs(leading + (trailing - leading) * fraction - expected) < 1)

            canvas.performDeleteBackward()
            canvas.layoutSubtreeIfNeeded()
            XCTAssertTrue(box.length == 0)
            XCTAssertTrue(abs(canvas.caretRect(forGlobal: start).minX - expected) < 0.5)
            XCTAssertTrue(box.currentParagraph().paragraph.alignment == .natural)
        }
    }

    func test_aLargerFontMakesTheLayoutTaller() throws {
        let text = layout(multiple: 1), storage = text.flow.text, height = text.boundingHeight
        storage.addAttribute(.font, value: LoomFont.systemFont(ofSize: 40), range: NSRange(location: 0, length: storage.length))
        XCTAssertGreaterThan(text.boundingHeight, height)
    }

    func test_returnAtTheQuoteEndCentresTheCaret() throws {
        let quote = PullQuote(id: BlockID("q"), runs: [TextRun(text: "Quote")], author: [TextRun(text: "Ada")])
        let canvas = makeCanvas([.pullQuote(quote)], width: 400)
        let box = try XCTUnwrap(canvas.boxes[0] as? PullQuoteBox)
        canvas.setCaret(global: box.textStart + box.textLength)
        pressReturn(canvas)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(canvas.caretRect(forGlobal: canvas.head).minX, box.frame.midX, accuracy: 0.5)
    }
}

@available(macOS 12, *)
final class CanvasButtonPictureTests: DrawnEditorTestCase {
    func test_buttonLabelsBecomePictures() throws {
        for title in ["Open", "Test 👻", "", "Long clipped label with several letters"] {
            let button = ButtonRef(label: title.isEmpty ? [] : [TextRun(text: title)], action: .url("https://t.me"))
            let image = try XCTUnwrap(AttributedStringMapper().buttonAttachment(button: button, isBlockPill: true, maxWidth: 120).attachmentImage)
            XCTAssertGreaterThan(attachmentSize(image).width, 0)
            XCTAssertGreaterThan(attachmentSize(image).height, 0)
        }
    }
}
