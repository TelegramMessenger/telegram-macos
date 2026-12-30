import XCTest
@testable import ChatHistoryPosition

final class FirstRowTests: XCTestCase {
    private func openedEngine(zeroHeights: Set<Int> = []) -> (PositionEngine, [RowSpec]) {
        let world = World.w300()
        var specs = world.loadedSpecs()
        for index in zeroHeights { specs[index].heightPx = 0 }
        let engine = PositionEngine(lines: world.lines)
        _ = engine.openFixture(specs, at: .saved(specs[150].key, distancePx: 0, order: world.history[150].order), initialLines: world.lines)
        return (engine, specs)
    }

    func testFirstRowInScreenRangeSkipsAndStopsAtEnd() throws {
        let (engine, opened) = openedEngine(), lines = engine.lines
        for shift: Px in [-37, 0, 1, 250, 999] {
            let range = (lines.topPx + shift)..<(lines.bottomPx + shift)
            let hit = try XCTUnwrap(engine.firstRow(inScreenRange: range, where: { _ in true }))
            XCTAssertEqual(hit.key, engine.key(atScreenY: max(range.lowerBound, -engine.offsetPx)))
            XCTAssertEqual(hit.topPx, engine.topPx(of: hit.key))
            XCTAssertEqual(hit.heightPx, opened.first { $0.key == hit.key }?.heightPx)
        }
        var visited: [RowHit] = []
        XCTAssertNil(engine.firstRow(inScreenRange: lines.topPx..<lines.bottomPx, where: { visited.append($0); return false }))
        XCTAssertFalse(visited.isEmpty)
        XCTAssertTrue(visited.allSatisfy { $0.topPx < lines.bottomPx + engine.offsetPx })
        XCTAssertNil(engine.firstRow(inScreenRange: lines.topPx..<lines.topPx, where: { _ in true }))

        let (zEngine, specs) = openedEngine(zeroHeights: [152, 153])
        let range = lines.topPx..<lines.bottomPx
        let start = try XCTUnwrap(specs.firstIndex { $0.key == zEngine.firstRow(inScreenRange: range, where: { _ in true })?.key })
        var skipped = 0
        let hit = try XCTUnwrap(zEngine.firstRow(inScreenRange: range, where: { defer { skipped += 1 }; return skipped >= 4 && $0.heightPx > 0 }))
        XCTAssertEqual(hit.key, specs[(start + 4)...].first { $0.heightPx > 0 }?.key)
        XCTAssertGreaterThan(hit.heightPx, 0)
    }

    func testRowsKeepTheirFlagsAndOrder() {
        let world = World.w300d(), engine = PositionEngine(lines: world.lines), specs = world.loadedSpecs()
        _ = engine.openFixture(specs, initialLines: world.lines)
        XCTAssertEqual(engine.rows.map { RowSpec(key: $0.key, heightPx: $0.heightPx, flags: $0.flags, order: $0.order) }, specs)
    }
}
