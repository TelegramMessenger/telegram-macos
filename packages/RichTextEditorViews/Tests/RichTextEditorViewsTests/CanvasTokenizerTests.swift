import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTokenizerTests: XCTestCase {
    private func canvas(_ blocks: [Block]) -> DocumentCanvasSession {
        makeCanvas(blocks, width: 320, height: 600)
    }
    private func wordFwd(_ v: DocumentCanvasSession, _ pos: Int) -> Int {
        v.tokenizer.system = .linux
        return v.tokenizer.wordBoundary(fromGlobal: pos, forward: true)
    }
    private func wordBack(_ v: DocumentCanvasSession, _ pos: Int) -> Int { v.tokenizer.wordBoundary(fromGlobal: pos, forward: false) }

    func testWordStepsStopAtWordEndsAndStartsInOneParagraph() {
        let v = canvas([para("a", "Hello World")]), start = v.boxes[0].textStart
        XCTAssertEqual([0, 5].map { wordFwd(v, start + $0) }, [start + 5, start + 11])
        XCTAssertEqual([8, 6].map { wordBack(v, start + $0) }, [start + 6, start])
    }

    func testWordStepsVisitEveryBlock() {
        let v = canvas([para("a", "Hello"), para("b", "World")]), a = v.boxes[0].textStart, b = v.boxes[1].textStart
        XCTAssertEqual([a + 2, a + 5].map { wordFwd(v, $0) }, [a + 5, b + 5])
        XCTAssertEqual([b + 2, b].map { wordBack(v, $0) }, [b, a])
    }

    func test_wordForward_doesNotGlueTableCells() {
        let v = canvas([.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
            rows: [Row(id: BlockID("r0"), cells: [cell("c", "Ada"), cell("d", "Lovelace")])]))])
        let c = v.allLeafRegions().first { $0.ref == .paragraph(BlockID("cp")) }!
        XCTAssertEqual(wordFwd(v, c.globalStart + 1), c.globalStart + 3)
    }

    func test_wordBoundary_alwaysRenderable() {
        let v = canvas([
            para("a", "Hello"),
            .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                rows: [Row(id: BlockID("r0"), cells: [cell("c", "Ada"), cell("d", "Lovelace")])])),
            para("b", "End word here"),
        ])
        for pos in 0...v.documentSizeValue {
            XCTAssertTrue(v.isRenderablePosition(wordFwd(v, pos)), "fwd from \(pos)")
            XCTAssertTrue(v.isRenderablePosition(wordBack(v, pos)), "back from \(pos)")
        }
    }

    func test_rangeEnclosingWord_isWholeWord() {
        let v = canvas([para("a", "Hello World")])
        let gs = v.allLeafRegions().first!.globalStart
        let tok = DocumentTokenizer(canvas: v)
        let range = tok.wordRange(atGlobal: gs + 8)
        XCTAssertEqual(range?.0, gs + 6)
        XCTAssertEqual(range?.1, gs + 11)
    }

}
