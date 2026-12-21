import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasLinkTests: XCTestCase {
    private func canvas() -> DocumentCanvasSession {
        makeCanvas([
            para("h", "Hello"),
            para("w", "World"),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])])),
        ], width: 320, height: 600)
    }

    private func linkedText(_ v: DocumentCanvasSession, _ id: String = "h") -> String {
        runs(v, id).filter { $0.attributes.link != nil }.map(\.text).joined()
    }

    func test_setRemoveCurrentLinkUndoStylingAndCrossCell() {
        let v = canvas()
        selectParagraph(v, "h", 2, 2); XCTAssertEqual(v.selectedText(), "")
        v.setLink("https://x.com"); XCTAssertEqual(linkedText(v), "")

        selectParagraph(v, "h", 1, 4); XCTAssertEqual(v.selectedText(), "ell")
        let um = withUndo(v) { v.setLink("https://x.com") }
        let linked = runs(v, "h").first { $0.attributes.link != nil }!
        XCTAssertEqual(linkedText(v), "ell")
        XCTAssertEqual(linked.attributes.link, "https://x.com")
        XCTAssertFalse(linked.attributes.underline); XCTAssertNil(linked.attributes.foreground)

        let liveAttrs = region(v, .paragraph(BlockID("h")))!.layout.contentStorage.textStorage!.attributes(at: 2, effectiveRange: nil)
        XCTAssertEqual(liveAttrs[.link] as? String, "https://x.com")
        XCTAssertNotNil(liveAttrs[.foregroundColor]); XCTAssertNil(liveAttrs[.underlineStyle])

        selectParagraph(v, "h", 1, 4); XCTAssertEqual(v.currentLink(), "https://x.com")
        selectParagraph(v, "h", 0, 5); XCTAssertNil(v.currentLink())
        um.undo(); XCTAssertEqual(linkedText(v), "")
        selectParagraph(v, "h", 1, 4); v.setLink("https://x.com")
        selectParagraph(v, "h", 0, 5); v.removeLink()
        XCTAssertEqual(linkedText(v), "")

        let vc = canvas()
        let a = region(vc, .paragraph(BlockID("ap")))!, b = region(vc, .paragraph(BlockID("bp")))!
        vc.selectedGlobalRange = (a.globalStart + 1, b.globalStart + 3); vc.setLink("https://x.com")
        XCTAssertEqual(cellRuns(vc, 0, 0).filter { $0.attributes.link != nil }.map(\.text).joined(), "lpha")
        XCTAssertEqual(cellRuns(vc, 0, 1).filter { $0.attributes.link != nil }.map(\.text).joined(), "Bet")
        vc.selectedGlobalRange = (a.globalStart, b.globalStart + b.length); vc.setLink("https://x.com")
        vc.selectedGlobalRange = (a.globalStart, b.globalStart + b.length); XCTAssertEqual(vc.currentLink(), "https://x.com")
    }

    func test_typingEdgesAndApplyLinkVariantsAndTableBoundaries() {
        for (caretOffset, expectedLinked) in [(1, "ell"), (4, "ell"), (2, "eZll")] {
            let v = canvas()
            selectParagraph(v, "h", 1, 4); v.setLink("https://x.com")
            let h = region(v, .paragraph(BlockID("h")))!
            v.setCaret(global: h.globalStart + caretOffset); v.commitText("Z")
            XCTAssertEqual(linkedText(v), expectedLinked)
        }

        for (lo, hi, label, url, expFull, expLinked) in [
            (1, 4, "ell", "https://x.com" as String?, "Hello", "ell"),
            (1, 4, "ELL", "https://x.com", "HELLo", "ELL"),
            (2, 2, "Z", "https://x.com", "HeZllo", "Z"),
            (1, 4, "ELL", nil, "HELLo", ""),
            (1, 4, "E\nL\nL", "https://x.com", "HE L Lo", "E L L"),
        ] {
            let v = canvas()
            selectParagraph(v, "h", lo, hi); v.applyLink(text: label, url: url)
            XCTAssertEqual(runs(v, "h").map(\.text).joined(), expFull)
            XCTAssertEqual(linkedText(v), expLinked)
        }

        let vLead = makeCanvas([
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])])),
            para("p", "Tail"),
        ], width: 320, height: 600)
        vLead.setCaret(global: 0); vLead.applyLink(text: "Hi", url: "https://x.com")
        XCTAssertEqual(cellRuns(vLead, 0, 0).map(\.text).joined(), "HiAlpha")
        XCTAssertEqual(cellRuns(vLead, 0, 0).filter { $0.attributes.link != nil }.map(\.text).joined(), "Hi")

        let vTrail = makeCanvas([
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])])),
        ], width: 320, height: 600)
        vTrail.setCaret(global: vTrail.documentSize); vTrail.applyLink(text: "Hi", url: "https://x.com")
        let linkedCol = (0..<2).first { col in cellRuns(vTrail, 0, col).contains { $0.attributes.link != nil } }
        XCTAssertNotNil(linkedCol)
        if let col = linkedCol {
            XCTAssertEqual(cellRuns(vTrail, 0, col).filter { $0.attributes.link != nil }.map(\.text).joined(), "Hi")
        }
    }
}
