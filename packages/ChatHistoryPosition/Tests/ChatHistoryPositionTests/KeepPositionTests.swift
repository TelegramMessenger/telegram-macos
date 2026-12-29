import XCTest
@testable import ChatHistoryPosition

final class KeepPositionTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()
    private let full: [InvariantId] = [.instant, .anchor, .side, .presence, .rest]

    private func reading(_ name: String, row: Int = 100, offsetPt: Double = 0, frames: Int = 50) -> Scenario {
        Scenario(name: name, start: .reading(row: row, offsetPt: offsetPt), frames: frames)
    }

    private func moved(_ run: EngineRun, _ row: Int, from: Int = 15, to: Int = 49) -> Double {
        run.result.displacement(key(row), frames: from...to) ?? .nan
    }

    func testGrowthAboveBelowAtAndInAnchorRow() {
        let below = EngineHarness.runChecked(reading("C58").at(20, .grow(.r(102), byPt: 80, at: .end, byUser: false)), evaluates: full)
        XCTAssertEqual(moved(below, 100), 0, accuracy: 0.5)
        XCTAssertEqual(moved(below, 103), 80, accuracy: 0.5)
        XCTAssertEqual(below.result.mode(at: 49)?.kind, .reading)

        let oldest = EngineHarness.runChecked(Scenario(name: "C58 oldest", start: .open(.oldest), frames: 40)
            .at(5, .grow(.r(0), byPt: 100, at: .end, byUser: false)), evaluates: full)
        oldest.assertPlaced(key(0), linePt: viewport.topPt, at: 39)

        for (at, offset, growth) in [(LocationSpec.end, 0.0, 60.0), (.start, 20, 60), (.start, 0, 60), (.start, 0, -20), (.start, 10, -20)] {
            let run = EngineHarness.runChecked(reading("C59 \(at) \(offset) \(growth)", offsetPt: offset).at(20, .grow(.r(100), byPt: growth, at: at, byUser: false)), evaluates: growth > 0 ? full : [.instant, .presence, .rest])
            XCTAssertEqual(moved(run, at == .end ? 100 : 101), 0, accuracy: 0.5)
            XCTAssertEqual(moved(run, at == .end ? 101 : 99), at == .end ? growth : -growth, accuracy: 0.5)
        }

        for (y, above, belowDy) in [(10.0, -40.0, 0.0), (200.0, 0.0, 40.0)] {
            let run = EngineHarness.runChecked(reading("C66 \(y)", row: 107, offsetPt: 100).at(20, .grow(.r(107), byPt: 40, at: .at(y), byUser: false)), evaluates: full)
            XCTAssertEqual(moved(run, 106), above, accuracy: 0.5)
            XCTAssertEqual(moved(run, 108), belowDy, accuracy: 0.5)
        }

        let above = EngineHarness.runChecked(reading("C64", offsetPt: 10)
            .at(20, .setHeight(.r(98), pt: 160, at: .whole))
            .at(22, .grow(.r(99), byPt: 30, at: .start, byUser: false)), evaluates: full)
        XCTAssertEqual(moved(above, 100), 0, accuracy: 0.5)
        XCTAssertEqual(moved(above, 97), -(160 - 72 + 30), accuracy: 0.5)
    }

    func testPinnedHeldAndOffscreenUpdates() {
        let pinned = EngineHarness.runChecked(Scenario(name: "C60", start: .pinned, frames: 60)
            .at(3, .grow(.r(299), byPt: 90, at: .end, byUser: false))
            .at(8, .grow(.r(297), byPt: 40, at: .start, byUser: false)), evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(pinned.result.row(key(299), at: 59)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        XCTAssertEqual(pinned.result.mode(at: 59)?.kind, .pinned)

        let held = EngineHarness.runChecked(Scenario(name: "C61", start: .held(row: 150, placement: .center), frames: 50)
            .at(5, .grow(.r(150), byPt: 60, at: .end, byUser: false))
            .at(9, .grow(.r(149), byPt: 30, at: .end, byUser: false)), evaluates: [.instant, .anchor, .presence, .rest])
        XCTAssertEqual(held.result.mode(at: 49)?.kind, .held)
        XCTAssertEqual(moved(held, 150, from: 0), 0, accuracy: 0.5)

        let offscreen = EngineHarness.runChecked(reading("C62")
            .at(20, .grow(.r(40), byPt: 300, at: .end, byUser: false), .grow(.r(180), byPt: -20, at: .end, byUser: false),
                .insert(count: 4, heightPt: 100, at: .before(.r(50))), .delete([.r(200), .r(201)])), evaluates: full)
        offscreen.assertStill([key(100), key(101), key(103)], frames: 15...49)

        let batch = EngineHarness.runChecked(reading("C67")
            .at(20, .grow(.r(97), byPt: 20, at: .end, byUser: false), .grow(.r(98), byPt: 30, at: .end, byUser: false),
                .grow(.r(101), byPt: 40, at: .end, byUser: false), .grow(.r(103), byPt: -10, at: .end, byUser: false)), evaluates: full)
        XCTAssertEqual(moved(batch, 97), -50, accuracy: 0.5)
        XCTAssertEqual(moved(batch, 102), 40, accuracy: 0.5)
        XCTAssertEqual(moved(batch, 104), 30, accuracy: 0.5)
        XCTAssertEqual(batch.result.records.filter { $0.frame == 20 }.count, 1)
    }

    func testRenameRegroupAndMoveKeepAnchor() {
        let run = EngineHarness.runChecked(reading("C71", offsetPt: 30)
            .at(20, .rename(.r(100), toKey: 77_100))
            .at(24, .regroup([.key(77_100), .r(101)], intoKey: 77_200, heightPt: 44 + 62)), evaluates: full)
        XCTAssertEqual(run.result.mode(at: 49)?.anchor?.key, RowKey(77_200))
        run.assertStill([key(99), key(102)], frames: 15...49)

        for members: [RowRef] in [[.r(100), .r(101)], [.r(101), .r(100)]] {
            let album = EngineHarness.runChecked(reading("album", offsetPt: 30)
                .at(20, .regroup(members, intoKey: 1_101, heightPt: 44 + 62)), evaluates: full)
            XCTAssertEqual(album.result.mode(at: 49)?.anchor?.key, key(101))
            XCTAssertEqual(album.result.mode(at: 49)?.anchor?.pointPx, album.result.mode(at: 15)?.anchor?.pointPx)
            album.assertStill([key(99), key(102)], frames: 15...49)
        }

        let movedRun = EngineHarness.runChecked(reading("C140").at(20, .move(.r(98), to: .after(.r(103)))), evaluates: full)
        XCTAssertEqual(moved(movedRun, 100), 0, accuracy: 0.5)
        XCTAssertEqual(moved(movedRun, 104), 72, accuracy: 0.5)
    }

    func testDeletionsInReadingHeldAndPinned() {
        let below = EngineHarness.runChecked(reading("C74").at(20, .delete([.r(102)])), evaluates: full)
        XCTAssertEqual(moved(below, 103), -88, accuracy: 0.5)
        XCTAssertEqual(moved(below, 101), 0, accuracy: 0.5)

        let anchorDel = EngineHarness.runChecked(reading("C75", row: 105, offsetPt: 100).at(20, .delete([.r(105)])), evaluates: [.instant, .presence, .rest])
        anchorDel.assertPlaced(key(106), linePt: viewport.topPt, at: 49)
        XCTAssertEqual(anchorDel.result.mode(at: 49)?.anchor?.key, key(106))

        let heldDel = EngineHarness.runChecked(Scenario(name: "C76", start: .held(row: 150, placement: .center), frames: 50).at(5, .delete([.r(150)])), evaluates: [.instant, .presence, .rest])
        XCTAssertEqual(heldDel.result.mode(at: 49)?.kind, .reading)
        XCTAssertTrue(heldDel.decisions.contains { $0.decision.holdRelease == .heldRowDeleted })
        XCTAssertEqual(heldDel.result.row(key(151), at: 49)!.presentedTopPt, heldDel.result.row(key(149), at: 4)!.presentedBottomPt, accuracy: 0.5)

        let pinnedDel = EngineHarness.runChecked(Scenario(name: "C78", start: .pinned, frames: 50).at(4, .delete([.r(299)])), evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(pinnedDel.result.row(key(298), at: 49)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        XCTAssertEqual(pinnedDel.result.mode(at: 49)?.kind, .pinned)
    }

    func testExcludedRowsAdsReflowAndWindowReplacement() {
        let dated = World.w300d()
        let first = dated.history.firstIndex { $0.key == 1_096 }!
        let c72 = EngineHarness.runChecked(Scenario(name: "C72", world: dated, start: .reading(row: first, offsetPt: 0), frames: 50)
            .at(20, .insert(count: 1, heightPt: 30, at: .before(.r(95)))), evaluates: full)
        XCTAssertFalse(c72.decisions.contains { ($0.decision.mode.anchor?.key.raw ?? 0) >= 500_000 })

        var adWorld = World.w300()
        adWorld.history.append(WorldRow(key: 990_000, heightPt: 120, flags: [.sponsored], order: HistoryOrder(major: 1_800_000_000)))
        adWorld.loaded = 0..<adWorld.history.count
        let c79 = EngineHarness.runChecked(Scenario(name: "C79", world: adWorld, start: .pinned, frames: 40).at(5, .incoming(heightPt: 70)), evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(c79.result.row(key(299), at: 4)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)

        var zeroWorld = World.w300()
        zeroWorld.history[100].heightPt = 0
        let c83 = EngineHarness.runChecked(Scenario(name: "C83", world: zeroWorld, start: .reading(row: 101, offsetPt: 0), frames: 40)
            .at(20, .grow(.r(99), byPt: 20, at: .end, byUser: false)), evaluates: full)
        XCTAssertFalse(c83.decisions.contains { $0.decision.mode.anchor?.key == key(100) })

        let c99 = EngineHarness.runChecked(reading("C99", offsetPt: 40).at(20, .reflow(rows: .all, factor: 1.5)), evaluates: [.anchor, .presence, .rest])
        XCTAssertEqual(c99.result.row(key(100), at: 49)!.presentedTopPt, viewport.topPt - 60, accuracy: 1)
        XCTAssertEqual(c99.decisions.last { $0.frame == 20 }?.decision.instantReason, .reflow)

        let c53 = EngineHarness.runChecked(Scenario(name: "C53", world: .w300(loaded: 50..<250), start: .reading(row: 150, offsetPt: 20), frames: 40)
            .at(20, .replaceWindow(rows: 40..<260)), evaluates: full)
        c53.assertStill([key(150), key(151)], frames: 15...39)
    }

    func testIgnoredDuplicateDoesNotMoveTheFocusedRowOnWindowReplacement() {
        let world = World.w300(), engine = PositionEngine(lines: world.lines)
        var rows = world.loadedSpecs()
        let target = rows[150]
        let before = engine.openFixture(rows, at: .focus(target.key, nil), initialLines: world.lines)
        XCTAssertEqual(before.mode.anchor?.key, target.key)
        XCTAssertGreaterThan(before.mode.anchor?.pointPx ?? 0, 1)
        var duplicate = target; duplicate.heightPx = 1
        rows.insert(duplicate, at: 151)
        let after = engine.apply(PositionTransaction(ops: [.replaceWindow(rows)]), snapshot: .testSnapshot(offset: before.offsetPx))
        XCTAssertEqual(engine.rowCount, rows.count - 1)
        XCTAssertEqual(engine.rows.first { $0.key == target.key }?.heightPx, target.heightPx)
        XCTAssertEqual(after.mode.anchor, before.mode.anchor)
        XCTAssertEqual(after.offsetPx, before.offsetPx)
        rows.remove(at: 151); rows[150].key = rows[100].key
        XCTAssertEqual(engine.apply(PositionTransaction(ops: [.replaceWindow(rows)]), snapshot: .testSnapshot(offset: after.offsetPx)).mode.anchor?.key, rows[151].key)
    }
}
