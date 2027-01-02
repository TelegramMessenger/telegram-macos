import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTablePlainClipboardTests: XCTestCase {
    func test_fieldTextAndPasteboardRepresentationsOfTheSameTable() throws {
        let rows = [["111", "333"], ["222", "444"]].enumerated().map { row, values in
            let cells = values.enumerated().map { column, text in
                let id = "r\(row)c\(column)"
                return Cell(id: BlockID(id), blocks: [para(id + "p0", text)])
            }
            return Row(id: BlockID("r\(row)"), cells: cells)
        }
        let table = TableBlock(id: BlockID("table"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)], rows: rows)
        let c = makeCanvas([.table(table)], width: 400)
        let pb = FakePasteboard()
        c.pasteboard = pb
        let a = try XCTUnwrap(region(c, .paragraph(BlockID("r0c0p0"))))
        let e = try XCTUnwrap(region(c, .paragraph(BlockID("r1c1p0"))))
        let before = c.currentBlocks()
        for range in [(a.globalStart, e.globalStart + e.length), (e.globalStart + e.length, a.globalStart)] {
            c.selectedGlobalRange = range; c.copySelectionToPasteboard()
            XCTAssertEqual(pb.string, "111\t333\n222\t444")
            XCTAssertEqual(c.text(inGlobalRange: range.0, range.1), "111333222444")
            XCTAssertEqual(c.currentBlocks(), before)
            XCTAssertEqual(try DocumentCodec.decode(XCTUnwrap(pb.richFragment)).blocks, before)
        }

        c.setCaret(global: a.globalStart); pb.string = "keep"; c.copySelectionToPasteboard()
        XCTAssertEqual(pb.string, "keep")
    }
}
