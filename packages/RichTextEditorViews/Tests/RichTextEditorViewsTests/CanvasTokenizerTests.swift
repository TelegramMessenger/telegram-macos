import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTokenizerTests: XCTestCase {
    private func canvas(_ blocks: [Block]) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.setBlocks(blocks, width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600); v.layoutSubtreeIfNeeded()
        return v
    }
    private func wordFwd(_ v: DocumentCanvasSession, _ pos: Int) -> Int {
        let tok = DocumentTokenizer(canvas: v)
        return tok.wordBoundary(fromGlobal: pos, forward: true)
    }
    private func wordBack(_ v: DocumentCanvasSession, _ pos: Int) -> Int {
        let tok = DocumentTokenizer(canvas: v)
        return tok.wordBoundary(fromGlobal: pos, forward: false)
    }

    func test_wordForward_withinParagraph_landsOnWordEnds() {
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Hello World")]))])
        let r = v.allLeafRegions().first!
        let gs = r.globalStart
        XCTAssertEqual(wordFwd(v, gs + 0), gs + 5)
        XCTAssertEqual(wordFwd(v, gs + 5), gs + 11)
    }
    func test_wordBackward_withinParagraph_landsOnWordStarts() {
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Hello World")]))])
        let gs = v.allLeafRegions().first!.globalStart
        XCTAssertEqual(wordBack(v, gs + 8), gs + 6)
        XCTAssertEqual(wordBack(v, gs + 6), gs + 0)
    }

    func test_wordForward_doesNotSkipAcrossBlocks() {
        let v = canvas([
            .paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Hello")])),
            .paragraph(ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "World")])),
        ])
        let a = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("a")) }!
        let b = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("b")) }!
        XCTAssertEqual(wordFwd(v, a.globalStart + 2), a.globalStart + 5)
        let crossed = wordFwd(v, a.globalStart + 5)
        XCTAssertEqual(crossed, b.globalStart + b.length, "crossing a block boundary lands at the next word's end")
        XCTAssertTrue(v.isRenderablePosition(crossed))
    }

    func test_wordBackward_doesNotSkipAcrossBlocks() {
        let v = canvas([
            .paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Hello")])),
            .paragraph(ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "World")])),
        ])
        let a = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("a")) }!
        let b = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("b")) }!
        XCTAssertEqual(wordBack(v, b.globalStart + 2), b.globalStart)
        let crossed = wordBack(v, b.globalStart)
        XCTAssertEqual(crossed, a.globalStart, "crossing back lands at the previous word's start")
        XCTAssertTrue(v.isRenderablePosition(crossed))
    }

    func test_wordForward_doesNotGlueTableCells() {
        let v = canvas([.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
            rows: [Row(id: BlockID("r0"), cells: [cell("c", "Ada"), cell("d", "Lovelace")])]))])
        let c = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("cp")) }!
        XCTAssertEqual(wordFwd(v, c.globalStart + 1), c.globalStart + 3)
    }

    func test_wordBoundary_alwaysRenderable() {
        let v = canvas([
            .paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Hello")])),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("c", "Ada"), cell("d", "Lovelace")])])),
            .paragraph(ParagraphBlock(id: BlockID("b"), runs: [TextRun(text: "End word here")])),
        ])
        for pos in 0...v.documentSizeValue {
            XCTAssertTrue(v.isRenderablePosition(wordFwd(v, pos)), "fwd from \(pos)")
            XCTAssertTrue(v.isRenderablePosition(wordBack(v, pos)), "back from \(pos)")
        }
    }

    func test_rangeEnclosingWord_isWholeWord() {
        let v = canvas([.paragraph(ParagraphBlock(id: BlockID("a"), runs: [TextRun(text: "Hello World")]))])
        let gs = v.allLeafRegions().first!.globalStart
        let tok = DocumentTokenizer(canvas: v)
        let range = tok.wordRange(atGlobal: gs + 8)
        XCTAssertEqual(range?.0, gs + 6)
        XCTAssertEqual(range?.1, gs + 11)
    }

}
