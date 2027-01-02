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
}
