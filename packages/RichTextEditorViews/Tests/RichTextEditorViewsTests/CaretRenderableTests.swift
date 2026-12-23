import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CaretRenderableTests: XCTestCase {
    private func step(_ v: DocumentCanvasSession, from start: Int, offset: Int) -> Int {
        var p = start
        for _ in 0..<abs(offset) { p = offset >= 0 ? v.nextTextPosition(after: p) : v.prevTextPosition(before: p) }
        return p
    }
    private var table: Block {
        .table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)],
                          rows: [Row(id: BlockID("r0"), cells: [cell("c", "Ada"), cell("d", "Lovelace")])]))
    }

    func test_positionFromOffset_neverYieldsNonRenderable() {
        let v = makeCanvas([para("a", "Hello"), table, para("b", "End")])
        let size = v.documentSizeValue
        for start in 0...size {
            for delta in [-5, -2, -1, 0, 1, 2, 5, size] {
                let p = step(v, from: v.snapToRenderable(start, forward: delta >= 0), offset: delta)
                XCTAssertTrue(v.isRenderablePosition(p),
                              "position(from: \(start), offset: \(delta)) = \(p) must be renderable")
            }
        }
    }

    func test_snapToRenderable_identityOnRenderablePositions() {
        let v = makeCanvas([para("a", "Hello")])
        for r in v.allLeafRegions() {
            for off in 0...r.length {
                let p = r.globalStart + off
                XCTAssertEqual(v.snapToRenderable(p, forward: true), p)
                XCTAssertEqual(v.snapToRenderable(p, forward: false), p)
            }
        }
    }

    func test_endOfDocument_isLastRenderableTextPosition() {
        let v = makeCanvas([para("a", "Hello")])
        let end = v.lastRenderableGlobal()
        XCTAssertTrue(v.isRenderablePosition(end))
        XCTAssertLessThan(end, v.documentSizeValue, "endOfDocument is not the structural documentSize slot")
        let last = v.allLeafRegions().last!
        XCTAssertEqual(end, last.globalStart + last.length, "endOfDocument is the end of the last text region")
    }

    func test_endOfDocument_trailingTable_landsInLastCell() {
        let v = makeCanvas([para("a", "Top"), table])
        let end = v.lastRenderableGlobal()
        XCTAssertTrue(v.isRenderablePosition(end))
        let last = v.allLeafRegions().last!
        XCTAssertEqual(end, last.globalStart + last.length)
        XCTAssertEqual(last.ref, .paragraph(BlockID("dp")), "the last renderable region is the last cell")
    }

    func test_emptyParagraph_endpointsAreRenderable() {
        let v = makeCanvas([para("a")])
        let begin = v.firstRenderableGlobal()
        let end = v.lastRenderableGlobal()
        XCTAssertTrue(v.isRenderablePosition(begin))
        XCTAssertTrue(v.isRenderablePosition(end))
        XCTAssertEqual(begin, end, "single empty paragraph has exactly one caret position")
    }

    func test_trailingImage_endpointIsRenderable() {
        let v = makeCanvas([.core(para("a", "Top")), .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", caption: [TextRun(text: "Capt")]))])
        let end = v.lastRenderableGlobal()
        XCTAssertTrue(v.isRenderablePosition(end))
        XCTAssertLessThan(end, v.documentSizeValue)
    }

    func test_beginningOfDocument_isFirstRenderableTextPosition() {
        let v = makeCanvas([para("a", "Hello")])
        let begin = v.firstRenderableGlobal()
        XCTAssertTrue(v.isRenderablePosition(begin))
        XCTAssertEqual(begin, v.allLeafRegions().first!.globalStart, "beginningOfDocument is the first text region start")
    }
}
