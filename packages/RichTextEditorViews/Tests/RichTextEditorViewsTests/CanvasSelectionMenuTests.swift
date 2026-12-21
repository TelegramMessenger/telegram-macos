import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasSelectionMenuTests: XCTestCase {
    func canvas() -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("h"), runs: [TextRun(text: "Hello world")])),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])])),
        ], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutSubtreeIfNeeded()
        return v
    }
    func region(_ v: DocumentCanvasSession, _ id: String) -> LeafTextRegion {
        v.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
    }

    func test_selectWord_atCaret_selectsWord() {
        let v = canvas()
        let r = region(v, "h"); v.selectWord(at: r.globalStart + 2)
        XCTAssertEqual(v.selFrom, r.globalStart + 0)
        XCTAssertEqual(v.selTo, r.globalStart + 5)
    }
    func test_selectWord_insideCell() {
        let v = canvas()
        let a = region(v, "ap")
        v.selectWord(at: a.globalStart + 1)
        XCTAssertEqual(v.selFrom, a.globalStart)
        XCTAssertEqual(v.selTo, a.globalStart + 5)
    }
    func test_selectParagraph_selectsWholeRegion() {
        let v = canvas()
        let r = region(v, "h"); v.selectParagraph(at: r.globalStart + 4)
        XCTAssertEqual(v.selFrom, r.globalStart)
        XCTAssertEqual(v.selTo, r.globalStart + r.length)
    }

    func test_selectAllText_selectsRenderableBounds() {
        let v = canvas()
        v.selectAllText()
        XCTAssertEqual(v.selFrom, v.boxes.first?.nodeStart)
        XCTAssertEqual(v.selTo, v.lastRenderableGlobal())
        XCTAssertLessThan(v.selFrom, v.selTo)
    }
    func test_selectWordParagraph_atImageGap_isNoOp() throws {
        let v = DocumentCanvasSession()
        v.setModelBlocks([
            .core(.paragraph(ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hi")]))),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x")),
        ], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutSubtreeIfNeeded()
        let gap = try XCTUnwrap(v.boxes.first { $0 is MediaBlockBox }).nodeStart
        v.anchor = gap; v.head = gap
        v.selectWord(at: gap)
        XCTAssertEqual(v.selFrom, gap); XCTAssertEqual(v.selTo, gap)
        v.selectParagraph(at: gap)
        XCTAssertEqual(v.selFrom, gap); XCTAssertEqual(v.selTo, gap)
    }

    func test_selectAllText_emptyDocument_doesNotCrashAndCollapses() {
        let v = DocumentCanvasSession()
        v.setBlocks([], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutSubtreeIfNeeded()
        v.selectAllText()
        XCTAssertEqual(v.selFrom, v.selTo)
    }

}
