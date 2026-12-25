import XCTest
#if os(macOS)
import AppKit
#else
import Foundation
#endif
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasCharacterFormatTests: AppKitTestCase {
    private func canvas() -> DocumentCanvasSession {
        makeCanvas([
            para("h", "Hello"),
            para("w", "World"),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), isHeader: true, cells: [cell("a", "Name"), cell("b", "Role")]),
                       Row(id: BlockID("r1"), cells: [cell("c", "Ada"), cell("d", "Eng")])])),
        ], width: 320, height: 600)
    }

    private func text(_ v: DocumentCanvasSession, _ id: String, matching pred: (CharacterAttributes) -> Bool) -> String {
        runs(v, id).filter { pred($0.attributes) }.map(\.text).joined()
    }

    func test_characterTogglesStackingUndoAndFormatState() {
        let toggles: [((DocumentCanvasSession) -> Void, (CharacterAttributes) -> Bool)] = [
            ({ $0.toggleBold() }, \.bold),
            ({ $0.toggleItalic() }, \.italic),
            ({ $0.toggleStrikethrough() }, \.strikethrough),
            ({ $0.toggleUnderline() }, \.underline),
            ({ $0.toggleInlineCode() }, \.inlineCode),
            ({ $0.toggleSpoiler() }, \.spoiler),
        ]
        for (toggle, check) in toggles {
            let v = canvas()
            selectParagraph(v, "h", 1, 4); toggle(v)
            XCTAssertEqual(text(v, "h", matching: check), "ell")
            XCTAssertEqual(text(v, "h") { !check($0) }, "Ho")
            selectParagraph(v, "h", 1, 4); toggle(v)
            XCTAssertEqual(text(v, "h", matching: check), "")
        }

        let vs = canvas()
        selectParagraph(vs, "h", 1, 4); vs.toggleBold(); vs.toggleItalic(); vs.toggleSpoiler()
        XCTAssertEqual(text(vs, "h") { $0.bold && $0.italic && $0.spoiler }, "ell")

        let vu = canvas()
        let um = withUndo(vu) { selectParagraph(vu, "h", 0, 5); vu.toggleBold() }
        XCTAssertEqual(text(vu, "h", matching: \.bold), "Hello")
        XCTAssertTrue(vu.currentCharacterFormatState().bold)
        um.undo(); XCTAssertEqual(text(vu, "h", matching: \.bold), "")
        selectParagraph(vu, "h", 0, 2); vu.toggleBold()
        selectParagraph(vu, "h", 0, 5); XCTAssertFalse(vu.currentCharacterFormatState().bold)

        let vc = canvas()
        vc.selectedGlobalRange = (region(vc, .paragraph(BlockID("h")))!.globalStart + 2, region(vc, .paragraph(BlockID("w")))!.globalStart + 3)
        vc.toggleBold()
        XCTAssertTrue((text(vc, "h", matching: \.bold), text(vc, "w", matching: \.bold)) == ("llo", "Wor"))

        let vt = canvas()
        let a = region(vt, .paragraph(BlockID("ap")))!, b = region(vt, .paragraph(BlockID("bp")))!, c = region(vt, .paragraph(BlockID("cp")))!
        vt.selectedGlobalRange = (a.globalStart + 1, b.globalStart + 3); vt.toggleBold()
        XCTAssertEqual(cellRuns(vt, 0, 0).filter { $0.attributes.bold }.map(\.text).joined(), "")
        vt.selectedGlobalRange = (c.globalStart, c.globalStart + 3); vt.toggleBold()
        XCTAssertEqual(cellRuns(vt, 1, 0).filter { $0.attributes.bold }.map(\.text).joined(), "Ada")

        let vr = canvas(); let t = vr.boxes[2] as! TableBlockBox
        vr.setCaret(global: t.cellTextStart(row: 1, column: 0)!); vr.selectTable(.rows(1...1)); vr.toggleBold()
        XCTAssertEqual(cellRuns(vr, 1, 0).filter { $0.attributes.bold }.map(\.text).joined(), "Ada")
        XCTAssertEqual(cellRuns(vr, 1, 1).filter { $0.attributes.bold }.map(\.text).joined(), "Eng")
        vr.setCaret(global: t.cellTextStart(row: 0, column: 1)!); vr.selectTable(.columns(1...1)); vr.toggleItalic()
        XCTAssertEqual(cellRuns(vr, 0, 1).filter { $0.attributes.italic }.map(\.text).joined(), "Role")
        XCTAssertEqual(cellRuns(vr, 1, 1).filter { $0.attributes.italic }.map(\.text).joined(), "Eng")
    }

    func test_pendingTypingAttributesCaretMoveAndNotification() throws {
        let v = canvas()
        selectParagraph(v, "h", 2, 2); v.toggleBold(); v.toggleItalic(); v.toggleSpoiler()
        XCTAssertTrue(v.currentCharacterFormatState().bold)
        v.commitText("a"); v.commitText("b")
        XCTAssertEqual(text(v, "h") { $0.bold && $0.italic && $0.spoiler }, "ab")

        let v2 = canvas()
        selectParagraph(v2, "h", 2, 2); v2.toggleBold(); v2.toggleBold()
        XCTAssertFalse(v2.currentCharacterFormatState().bold)
        v2.commitText("X"); XCTAssertEqual(text(v2, "h", matching: \.bold), "")

        let vMove = canvas()
        let hMove = region(vMove, .paragraph(BlockID("h")))!
        vMove.setCaret(global: hMove.globalStart + 5); vMove.toggleBold()
        vMove.setCaret(global: hMove.globalStart); vMove.commitText("Z")
        XCTAssertEqual(text(vMove, "h", matching: \.bold), "")

        let vNotify = canvas()
        selectParagraph(vNotify, "h", 0, 5); vNotify.toggleBold()
        selectParagraph(vNotify, "h", 5, 5); vNotify.toggleBold()
        var boldAtNotify: Bool?
        vNotify.onSelectionOrFormatChange = { boldAtNotify = vNotify.currentCharacterFormatState().bold }
        vNotify.commitText("X")
        XCTAssertEqual(boldAtNotify, false)
        XCTAssertEqual(text(vNotify, "h", matching: \.bold), "Hello")

        let (vEmoji, start) = canvasWith("A😀")
        let pos = start + 3
        vEmoji.setCaret(global: pos)
        vEmoji.toggleBold(); vEmoji.toggleItalic()
        let um = withUndo(vEmoji) {
            vEmoji.view.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
            vEmoji.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let p = try XCTUnwrap(vEmoji.boxes.first as? BlockBox).currentParagraph()
        XCTAssertEqual(p.text, "A😀éx")
        XCTAssertEqual(p.runs.filter { $0.attributes.bold && $0.attributes.italic }.map(\.text).joined(), "éx")
        XCTAssertEqual(vEmoji.view.selectedRange(), NSMakeRange(pos + 2, 0))
        um.undo()
        XCTAssertEqual(vEmoji.text(inGlobalRange: 0, vEmoji.documentSize), "A😀")
    }

    #if os(macOS)
    func test_toggleBoldAndItalic_toggleOffWhenSelectionIncludesUnicodeEmoji() throws {
        let v = makeCanvas([para("p", "Hello 😀 world")], width: 320, height: 200)
        let r = try XCTUnwrap(v.allLeafRegions().first)
        let storage = r.layout.flow.text
        storage.addAttribute(.font, value: try XCTUnwrap(NSFont(name: "AppleColorEmoji", size: 14)), range: (storage.string as NSString).range(of: "😀"))
        v.selectedGlobalRange = (r.globalStart, r.globalStart + r.length)
        v.toggleBold(); XCTAssertTrue(v.currentCharacterFormatState().bold)
        v.toggleBold(); XCTAssertFalse(v.currentCharacterFormatState().bold)
        XCTAssertFalse(v.currentParagraphs()[0].runs.contains { $0.attributes.bold })
        v.toggleItalic(); XCTAssertTrue(v.currentCharacterFormatState().italic)
        v.toggleItalic(); XCTAssertFalse(v.currentCharacterFormatState().italic)
        XCTAssertFalse(v.currentParagraphs()[0].runs.contains { $0.attributes.italic })
    }
    #endif

    func test_paragraphStyleListAlignmentAndFormatState() {
        let v = makeCanvas([para("a", "First"), para("b", "Second")], width: 320, height: 400)
        func p(_ id: String) -> ParagraphBlock? { v.currentParagraphs().first { $0.id == BlockID(id) } }
        let ra = region(v, .paragraph(BlockID("a")))!, rb = region(v, .paragraph(BlockID("b")))!
        v.setCaret(global: ra.globalStart + 1)
        XCTAssertEqual(v.currentParagraphFormatState().style, .body)
        XCTAssertEqual(v.currentParagraphFormatState().list, .none)

        let um = withUndo(v) { v.setParagraphStyle(.heading1) }
        XCTAssertEqual(p("a")?.style, .heading1); XCTAssertEqual(p("b")?.style, .body)
        XCTAssertEqual(v.currentParagraphFormatState().style, .heading1)
        v.selectedGlobalRange = (ra.globalStart + 1, rb.globalStart + 2)
        XCTAssertNil(v.currentParagraphFormatState().style)
        um.undo(); XCTAssertEqual(p("a")?.style, .body)
        v.selectedGlobalRange = (ra.globalStart + 1, rb.globalStart + 2)
        v.setParagraphStyle(.heading2)
        XCTAssertTrue((p("a")?.style, p("b")?.style) == (.heading2, .heading2))

        v.setCaret(global: ra.globalStart + 1); v.setList(.bullet)
        XCTAssertEqual(v.currentParagraphFormatState().list, .marker(.bullet))
        v.selectedGlobalRange = (ra.globalStart + 1, rb.globalStart + 2)
        XCTAssertEqual(v.currentParagraphFormatState().list, .mixed)
        v.setCaret(global: ra.globalStart + 1); v.setList(.ordered)
        XCTAssertEqual(v.currentParagraphFormatState().list, .marker(.ordered))

        let va = makeCanvas([.paragraph(ParagraphBlock(id: BlockID("a"), paragraph: ParagraphAttributes(alignment: .center), runs: [TextRun(text: "First")]))])
        va.setCaret(global: va.boxes[0].textStart + 1)
        XCTAssertEqual(va.currentParagraphFormatState().alignment, .center)
    }
}
