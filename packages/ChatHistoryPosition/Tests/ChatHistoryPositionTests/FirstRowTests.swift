import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class FirstRowTests: XCTestCase {
    private func openedEngine(zeroHeights: Set<Int>) -> (PositionEngine, [RowSpec]) {
        let world = World.w300()
        var specs = world.loadedSpecs()
        for index in zeroHeights { specs[index].heightPx = 0 }
        let engine = PositionEngine(lines: world.lines)
        _ = engine.apply(PositionTransaction(ops: [.replaceWindow(specs)], window: .whole, lines: world.lines,
                                             intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .saved(specs[150].key, distancePx: 0, order: specs[150].order))))],
                                             cause: .opening),
                         snapshot: Snapshot(time: PositionTime(seconds: 1000), frame: 0, modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, input: .idle,
                                            overscrollPx: 0, isVisible: true))
        return (engine, specs)
    }

    func testTheFirstRowMatchesTheRowAtTheRangeTopWithItsStoredGeometry() throws {
        let (engine, _) = openedEngine(zeroHeights: [])
        let lines = engine.lines
        for shift: Px in [-37, 0, 1, 250, 999] {
            let range = (lines.topPx + shift) ..< (lines.bottomPx + shift)
            let hit = try XCTUnwrap(engine.firstRow(inScreenRange: range, where: { _ in true }))
            XCTAssertEqual(hit.key, engine.key(atScreenY: max(range.lowerBound, -engine.offsetPx)))
            XCTAssertEqual(hit.topPx, engine.topPx(of: hit.key))
            XCTAssertEqual(hit.heightPx, engine.heightPx(of: hit.key))
        }
    }

    func testRejectedRowsAreSkippedInOrderWithTheirOwnGeometry() throws {
        let (engine, specs) = openedEngine(zeroHeights: [152, 153])
        let lines = engine.lines
        let range = lines.topPx ..< lines.bottomPx
        let first = try XCTUnwrap(engine.firstRow(inScreenRange: range, where: { _ in true }))
        let start = try XCTUnwrap(specs.firstIndex { $0.key == first.key })
        var skipped = 0
        let hit = try XCTUnwrap(engine.firstRow(inScreenRange: range, where: { candidate in
            defer { skipped += 1 }
            return skipped >= 4 && candidate.heightPx > 0
        }))
        let expected = specs[(start + 4)...].first { $0.heightPx > 0 }
        XCTAssertEqual(hit.key, expected?.key)
        XCTAssertEqual(hit.topPx, engine.topPx(of: hit.key))
        XCTAssertEqual(hit.heightPx, engine.heightPx(of: hit.key))
        XCTAssertGreaterThan(hit.heightPx, 0)
    }

    func testNothingIsReturnedPastTheRangeEnd() {
        let (engine, _) = openedEngine(zeroHeights: [])
        let lines = engine.lines
        var visited: [RowHit] = []
        let hit = engine.firstRow(inScreenRange: lines.topPx ..< lines.bottomPx, where: { visited.append($0); return false })
        XCTAssertNil(hit)
        XCTAssertFalse(visited.isEmpty)
        let end = lines.bottomPx + engine.offsetPx
        XCTAssertTrue(visited.allSatisfy { $0.topPx < end })
        XCTAssertNil(engine.firstRow(inScreenRange: lines.topPx ..< lines.topPx, where: { _ in true }))
    }
}
