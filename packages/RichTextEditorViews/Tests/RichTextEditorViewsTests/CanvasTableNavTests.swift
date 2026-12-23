import XCTest
import Foundation
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasTableNavTests: XCTestCase {
    private func table(_ id: String = "t", twoRows: Bool = false) -> Block {
        var rows = [Row(id: BlockID("r0"), cells: [cell("a", "Alpha"), cell("b", "Beta")])]
        if twoRows { rows.append(Row(id: BlockID("r1"), cells: [cell("c", "Gamma"), cell("d", "Delta")])) }
        return .table(TableBlock(id: BlockID(id), columns: [ColumnSpec(width: 120), ColumnSpec(width: 120)], rows: rows))
    }

    private func canvas2x2() -> DocumentCanvasSession {
        makeCanvas([para("top", "Top"), table(twoRows: true), para("bot", "Bot")], width: 320, height: 700)
    }

    private func ref(_ v: DocumentCanvasSession, at pos: Int) -> TextNodeRef? {
        v.leafRegion(containingGlobal: pos)?.region.ref
    }

    func test_horizontalVerticalAndSelectionGeometryInTable() {
        let v = makeCanvas([table()], width: 320, height: 300)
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

        let v2 = canvas2x2()
        let top = region(v2, .paragraph(BlockID("top")))!, a = region(v2, .paragraph(BlockID("ap")))!, c = region(v2, .paragraph(BlockID("cp")))!
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: c.globalStart + 2, down: false)), .paragraph(BlockID("ap")))
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: a.globalStart + 2, down: false)), .paragraph(BlockID("top")))
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: a.globalStart + 2, down: true)), .paragraph(BlockID("cp")))
        XCTAssertEqual(ref(v2, at: v2.verticalPosition(from: c.globalStart + 2, down: true)), .paragraph(BlockID("bot")))
        v2.setCaret(global: top.globalStart); v2.moveDown(nil)
        XCTAssertEqual(ref(v2, at: v2.head), .paragraph(BlockID("ap")))
    }

    func test_backspaceBoundariesAcrossCellsAndSurroundingBlocks() throws {
        let v1 = makeCanvas([table()], width: 320, height: 300)
        let rA = region(v1, .paragraph(BlockID("ap")))!, rB = region(v1, .paragraph(BlockID("bp")))!
        let size1 = v1.documentSizeValue
        v1.setCaret(global: rA.globalStart); v1.performDeleteBackward()
        XCTAssertEqual(v1.head, rA.globalStart)
        v1.setCaret(global: rB.globalStart); v1.performDeleteBackward()
        XCTAssertEqual(v1.documentSizeValue, size1)
        XCTAssertEqual(v1.head, rA.globalStart + rA.length)

        let v2 = canvas2x2()
        let top = region(v2, .paragraph(BlockID("top")))!, ap = region(v2, .paragraph(BlockID("ap")))!
        let bp = region(v2, .paragraph(BlockID("bp")))!, cp = region(v2, .paragraph(BlockID("cp")))!, bot = region(v2, .paragraph(BlockID("bot")))!
        let dp = region(v2, .paragraph(BlockID("dp")))!
        let size2 = v2.documentSizeValue
        for (start, expected) in [
            (cp.globalStart, bp.globalStart + bp.length),
            (ap.globalStart, top.globalStart + top.length),
            (bot.globalStart, dp.globalStart + dp.length),
        ] {
            v2.setCaret(global: start); v2.performDeleteBackward()
            XCTAssertEqual(v2.documentSizeValue, size2)
            XCTAssertEqual(v2.head, expected)
            XCTAssertNotNil(v2.leafRegion(containingGlobal: v2.head))
        }
        v2.commitText("X")
        guard case .table(let model) = (v2.boxes[1] as! TableBlockBox).currentBlock(),
              case .paragraph(let last) = model.rows[1].cells[1].blocks[0] else { return XCTFail() }
        XCTAssertEqual(last.text, "DeltaX")

        let vm = DocumentCanvasSession()
        vm.setModelBlocks([
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", caption: [TextRun(text: "Cap")])),
            .core(table()),
        ], width: 340)
        vm.frame = CGRect(x: 0, y: 0, width: 340, height: 500); vm.layoutSubtreeIfNeeded()
        let img = try XCTUnwrap(vm.boxes.first { $0 is MediaBlockBox })
        let apM = try XCTUnwrap(region(vm, .paragraph(BlockID("ap"))))
        vm.setCaret(global: apM.globalStart); vm.performDeleteBackward()
        XCTAssertEqual(vm.head, img.textStart + img.textLength)
    }

    func test_tabNavigationAndExitTargets() throws {
        let vOnly = makeCanvas([table()], width: 340, height: 400)
        let rA = region(vOnly, .paragraph(BlockID("ap")))!, rB = region(vOnly, .paragraph(BlockID("bp")))!
        vOnly.setCaret(global: rA.globalStart + 1); vOnly.moveToCell(forward: true)
        XCTAssertEqual(vOnly.head, rB.globalStart)
        vOnly.setCaret(global: rB.globalStart + 1); vOnly.moveToCell(forward: false)
        XCTAssertEqual(vOnly.head, rA.globalStart)
        vOnly.setCaret(global: rB.globalStart + 1); let before = vOnly.head; vOnly.moveToCell(forward: true)
        XCTAssertEqual(vOnly.head, before)

        let vAfter = makeCanvas([table(), para("after", "After")], width: 340, height: 400)
        vAfter.setCaret(global: region(vAfter, .paragraph(BlockID("bp")))!.globalStart + 1)
        vAfter.moveToCell(forward: true)
        XCTAssertEqual(vAfter.head, region(vAfter, .paragraph(BlockID("after")))!.globalStart)
        XCTAssertEqual((vAfter.boxes[0] as! TableBlockBox).rowCount, 1)

        let vImg = DocumentCanvasSession()
        vImg.setModelBlocks([.core(table()), .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x"))], width: 340)
        vImg.frame = CGRect(x: 0, y: 0, width: 340, height: 500); vImg.layoutSubtreeIfNeeded()
        vImg.setCaret(global: region(vImg, .paragraph(BlockID("bp")))!.globalStart + 1)
        vImg.moveToCell(forward: true)
        XCTAssertEqual(vImg.head, try XCTUnwrap(vImg.boxes.first { $0 is MediaBlockBox }).nodeStart)

        let t2: Block = .table(TableBlock(id: BlockID("t2"), columns: [ColumnSpec(width: 140), ColumnSpec(width: 140)],
                                          rows: [Row(id: BlockID("r1"), cells: [cell("c", "Gamma"), cell("d", "Delta")])]))
        let vTwo = makeCanvas([table("t1"), t2], width: 340, height: 600)
        vTwo.setCaret(global: region(vTwo, .paragraph(BlockID("bp")))!.globalStart + 1)
        vTwo.moveToCell(forward: true)
        XCTAssertEqual(vTwo.head, region(vTwo, .paragraph(BlockID("cp")))!.globalStart)
    }

    func test_tableBoundarySelectionsDeletionsAndEdgeTyping() {
        let vStraddle = makeCanvas([para("top", "Top"), table(), para("bot", "Bot")], width: 320, height: 500)
        vStraddle.selectedGlobalRange = (2, region(vStraddle, .paragraph(BlockID("ap")))!.globalStart + 2)
        vStraddle.performDeleteBackward()
        XCTAssertTrue(hasTable(vStraddle)); XCTAssertEqual(vStraddle.currentBlocks().count, 3)

        let vAll = makeCanvas([para("top", "Top"), table(), para("bot", "Bot")], width: 320, height: 500)
        vAll.selectedGlobalRange = (0, vAll.documentSizeValue); vAll.performDeleteBackward()
        XCTAssertFalse(hasTable(vAll))

        let vSpan = makeCanvas([para("top", "Top"), table(), para("bot", "Bot")], width: 320, height: 500)
        vSpan.selectedGlobalRange = (region(vSpan, .paragraph(BlockID("top")))!.globalStart + 1,
                                     region(vSpan, .paragraph(BlockID("bot")))!.globalStart + 1)
        vSpan.performDeleteBackward()
        XCTAssertFalse(hasTable(vSpan))
        XCTAssertEqual(vSpan.currentParagraphs().first?.text, "Tot")

        let vLead = makeCanvas([table(), para("bot", "Bot")], width: 320, height: 500)
        vLead.setCaret(global: 0); vLead.commitText("X")
        guard case .table(let m1) = (vLead.boxes[0] as! TableBlockBox).currentBlock(),
              case .paragraph(let p1) = m1.rows[0].cells[0].blocks[0] else { return XCTFail() }
        XCTAssertEqual(p1.text, "XAlpha")

        let vTrail = makeCanvas([para("top", "Top"), table()], width: 320, height: 500)
        vTrail.setCaret(global: vTrail.documentSizeValue); vTrail.commitText("Y")
        guard case .table(let m2) = (vTrail.boxes[1] as! TableBlockBox).currentBlock(),
              case .paragraph(let p2) = m2.rows[0].cells[1].blocks[0] else { return XCTFail() }
        XCTAssertEqual(p2.text, "YBeta")
    }
}
