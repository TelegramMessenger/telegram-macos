import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTableNavTests: XCTestCase {
    private func ref(_ v: DocumentCanvasSession, at pos: Int) -> TextNodeRef? {
        v.leafRegion(containingGlobal: pos)?.region.ref
    }

    func test_horizontalVerticalAndSelectionGeometryInTable() {
        let v = makeCanvas([sampleTable()], height: 300)
        let rA = region(v, .paragraph(BlockID("ap")))!, rB = region(v, .paragraph(BlockID("bp")))!
        XCTAssertEqual(v.nextTextPosition(after: rA.globalStart + rA.length), rB.globalStart)
        XCTAssertEqual(v.prevTextPosition(before: rB.globalStart), rA.globalStart + rA.length)
        XCTAssertNotNil(v.leafRegion(containingGlobal: v.verticalPosition(from: rA.globalStart + 2, down: false)))

        XCTAssertEqual(ref(v, at: v.closestGlobalPosition(to: CGPoint(x: rB.canvasOrigin.x + 2, y: rB.canvasOrigin.y + 2))), .paragraph(BlockID("bp")))
        XCTAssertFalse(v.selectionRects(globalFrom: rA.globalStart, globalTo: rA.globalStart + rA.length).isEmpty)
        XCTAssertGreaterThan(v.caretRect(forGlobal: rB.globalStart).minX, rB.canvasOrigin.x - 1)
        let cross = v.selectionRects(globalFrom: rA.globalStart + 2, globalTo: rB.globalStart + 2)
        XCTAssertTrue(cross.contains { $0.minX < rB.canvasOrigin.x - 1 } && cross.contains { $0.maxX > rB.canvasOrigin.x - 1 })
        XCTAssertNotNil(v.leafRegion(containingGlobal: v.closestGlobalPosition(to: CGPoint(x: rB.canvasOrigin.x - 2, y: rB.canvasOrigin.y + 2))))
        XCTAssertNotNil(v.leafRegion(containingGlobal: v.closestGlobalPosition(to: CGPoint(x: rA.canvasOrigin.x + 2, y: v.bounds.height - 1))))

        let v2 = canvasWithTable(sampleTable(twoRows: true), height: 700)
        let top = region(v2, .paragraph(BlockID("top")))!, a = region(v2, .paragraph(BlockID("ap")))!, c = region(v2, .paragraph(BlockID("cp")))!
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: c.globalStart + 2, down: false)), .paragraph(BlockID("ap")))
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: a.globalStart + 2, down: false)), .paragraph(BlockID("top")))
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: a.globalStart + 2, down: true)), .paragraph(BlockID("cp")))
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: c.globalStart + 2, down: true)), .paragraph(BlockID("bot")))
        v2.setCaret(global: top.globalStart); XCTAssertTrue(v2.performCommand("moveDown:"))
        XCTAssertEqual(ref(v2, at: v2.head), .paragraph(BlockID("ap")))
    }

    func test_backspaceBoundariesAcrossCellsAndSurroundingBlocks() throws {
        let v1 = makeCanvas([sampleTable()], height: 300)
        let rA = region(v1, .paragraph(BlockID("ap")))!, rB = region(v1, .paragraph(BlockID("bp")))!
        let size1 = v1.documentSizeValue
        v1.setCaret(global: rA.globalStart); v1.performDeleteBackward()
        XCTAssertEqual(v1.head, rA.globalStart)
        v1.setCaret(global: rB.globalStart); v1.performDeleteBackward()
        XCTAssertEqual(v1.documentSizeValue, size1)
        XCTAssertEqual(v1.head, rA.globalStart + rA.length)

        let v2 = canvasWithTable(sampleTable(twoRows: true), height: 700)
        let size2 = v2.documentSizeValue
        for (from, to) in [("cp", "bp"), ("ap", "top"), ("bot", "dp")] {
            let start = try XCTUnwrap(region(v2, .paragraph(BlockID(from))))
            let previous = try XCTUnwrap(region(v2, .paragraph(BlockID(to))))
            v2.setCaret(global: start.globalStart)
            v2.performDeleteBackward()
            XCTAssertEqual(v2.documentSizeValue, size2)
            XCTAssertEqual(v2.head, previous.globalStart + previous.length)
            XCTAssertNotNil(v2.leafRegion(containingGlobal: v2.head))
        }
        v2.commitText("X")
        XCTAssertEqual(cellInfo(v2, 1, 1, table: 1)?.firstText, "DeltaX")

        let vm = makeCanvas([
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", caption: [TextRun(text: "Cap")])), .core(sampleTable())
        ], width: 340, height: 500)
        let img = try XCTUnwrap(vm.boxes.first { $0 is MediaBlockBox })
        let apM = try XCTUnwrap(region(vm, .paragraph(BlockID("ap"))))
        vm.setCaret(global: apM.globalStart); vm.performDeleteBackward()
        XCTAssertEqual(vm.head, img.textStart + img.textLength)
    }

    func test_tabNavigationAndExitTargets() throws {
        let vOnly = makeCanvas([sampleTable()], width: 340, height: 400)
        let rA = region(vOnly, .paragraph(BlockID("ap")))!, rB = region(vOnly, .paragraph(BlockID("bp")))!
        for (from, forward, expected) in [(rA, true, rB.globalStart), (rB, false, rA.globalStart), (rB, true, rB.globalStart + 1)] {
            vOnly.setCaret(global: from.globalStart + 1)
            vOnly.moveToCell(forward: forward)
            XCTAssertEqual(vOnly.head, expected)
        }

        let t2: Block = .table(TableBlock(id: BlockID("t2"), columns: [ColumnSpec(width: 140), ColumnSpec(width: 140)],
                                          rows: [Row(id: BlockID("r1"), cells: [cell("c", "Gamma"), cell("d", "Delta")])]))
        for (first, next, target, height): (Block, CanvasModelBlock, String?, CGFloat) in [
            (sampleTable(), .core(para("after", "After")), "after", 400),
            (sampleTable(), .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x")), nil, 500),
            (sampleTable("t1"), .core(t2), "cp", 600)
        ] {
            let view = makeCanvas([.core(first), next], width: 340, height: height)
            view.setCaret(global: try XCTUnwrap(region(view, .paragraph(BlockID("bp")))).globalStart + 1)
            view.moveToCell(forward: true)
            if let target { XCTAssertEqual(view.head, try XCTUnwrap(region(view, .paragraph(BlockID(target)))).globalStart) }
            else { XCTAssertEqual(view.head, try XCTUnwrap(view.boxes[1] as? MediaBlockBox).nodeStart) }
            XCTAssertEqual((view.boxes[0] as? TableBlockBox)?.rowCount, 1)
        }
    }

    func test_tableBoundarySelectionsDeletionsAndEdgeTyping() {
        func deleting(_ selection: (DocumentCanvasSession) -> (Int, Int)) -> DocumentCanvasSession {
            let view = canvasWithTable(height: 500)
            view.selectedGlobalRange = selection(view)
            view.performDeleteBackward()
            return view
        }
        let intoTable = deleting { (2, region($0, .paragraph(BlockID("ap")))!.globalStart + 2) }
        XCTAssertTrue(hasTable(intoTable))
        XCTAssertEqual(intoTable.currentBlocks().count, 3)
        XCTAssertFalse(hasTable(deleting { (0, $0.documentSizeValue) }))
        let across = deleting { (region($0, .paragraph(BlockID("top")))!.globalStart + 1, region($0, .paragraph(BlockID("bot")))!.globalStart + 1) }
        XCTAssertFalse(hasTable(across))
        XCTAssertEqual(across.currentParagraphs().first?.text, "Tot")

        for (index, text, expected) in [(0, "X", "XAlpha"), (1, "Y", "YBeta")] {
            let blocks = index == 0 ? [sampleTable(), para("bot", "Bot")] : [para("top", "Top"), sampleTable()]
            let view = makeCanvas(blocks, height: 500)
            view.setCaret(global: index == 0 ? 0 : view.documentSizeValue)
            view.commitText(text)
            XCTAssertEqual(cellInfo(view, 0, index, table: index)?.firstText, expected)
        }
    }
}
