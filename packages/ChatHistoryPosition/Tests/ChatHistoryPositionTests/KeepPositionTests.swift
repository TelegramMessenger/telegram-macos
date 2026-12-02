import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class KeepPositionTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()
    private let full: [InvariantId] = [.instant, .anchor, .side, .presence, .rest]

    private func reading(_ name: String, row: Int = 100, offsetPt: Double = 0, frames: Int = 50) -> Scenario {
        Scenario(name: name, start: .reading(row: row, offsetPt: offsetPt), frames: frames)
    }

    private func moved(_ run: EngineRun, _ row: Int, from: Int = 15, to: Int) -> Double {
        run.result.displacement(key(row), frames: from...to) ?? .nan
    }

    func testC058EndGrowthBelowTheAnchorPushesOnlyTheRowsBelow() {
        let run = EngineHarness.run(reading("C58").at(20, .grow(.r(102), byPt: 80, at: .end, byUser: false)))
        assertClean(run, "C58", evaluates: full)
        XCTAssertEqual(moved(run, 100, to: 49), 0, accuracy: 0.5)
        XCTAssertEqual(moved(run, 101, to: 49), 0, accuracy: 0.5)
        XCTAssertEqual(moved(run, 103, to: 49), 80, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 49)?.kind, .reading)
    }

    func testC058AtTheOldestEdgeKeepsTheFirstRowOnTop() {
        let run = EngineHarness.run(Scenario(name: "C58 oldest", start: .open(.oldest), frames: 40)
            .at(5, .grow(.r(0), byPt: 100, at: .end, byUser: false)))
        assertClean(run, "C58 oldest", evaluates: full)
        assertNoFailures(Expectations.placed(run.result, row: key(0), linePt: viewport.topPt, at: 39), "C58 oldest")
    }

    func testC059AnchorRowGrowthAtEndKeepsTheTopAndAtStartKeepsTheBottom() {
        let end = EngineHarness.run(reading("C59 end").at(20, .grow(.r(100), byPt: 60, at: .end, byUser: false)))
        assertClean(end, "C59 end", evaluates: full)
        XCTAssertEqual(moved(end, 100, to: 49), 0, accuracy: 0.5)
        XCTAssertEqual(moved(end, 101, to: 49), 60, accuracy: 0.5)
        let start = EngineHarness.run(reading("C59 start", offsetPt: 20).at(20, .grow(.r(100), byPt: 60, at: .start, byUser: false)))
        assertClean(start, "C59 start", evaluates: full)
        XCTAssertEqual(moved(start, 99, to: 49), -60, accuracy: 0.5)
        XCTAssertEqual(moved(start, 101, to: 49), 0, accuracy: 0.5)
    }

    func testC066AtLocationsSplitByTheAnchorPoint() {
        for (y, above, below) in [(10.0, -40.0, 0.0), (200.0, 0.0, 40.0)] {
            let run = EngineHarness.run(reading("C66 \(y)", row: 107, offsetPt: 100).at(20, .grow(.r(107), byPt: 40, at: .at(y), byUser: false)))
            assertClean(run, "C66 \(y)", evaluates: full)
            XCTAssertEqual(moved(run, 106, to: 49), above, accuracy: 0.5, "at \(y)")
            XCTAssertEqual(moved(run, 108, to: 49), below, accuracy: 0.5, "at \(y)")
        }
    }

    func testC060GrowthWhilePinnedKeepsTheNewestBottomOnThePinLine() {
        let run = EngineHarness.run(Scenario(name: "C60", start: .pinned, frames: 60)
            .at(3, .grow(.r(299), byPt: 90, at: .end, byUser: false))
            .at(8, .grow(.r(297), byPt: 40, at: .start, byUser: false)))
        assertClean(run, "C60", evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(run.result.row(key(299), at: 59)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .pinned)
    }

    func testC061HeldPointMapsThroughTheTargetsOwnChange() {
        let run = EngineHarness.run(Scenario(name: "C61", start: .held(row: 150, placement: .center), frames: 50)
            .at(5, .grow(.r(150), byPt: 60, at: .end, byUser: false))
            .at(9, .grow(.r(149), byPt: 30, at: .end, byUser: false)))
        assertClean(run, "C61", evaluates: [.instant, .anchor, .presence, .rest])
        XCTAssertEqual(run.result.mode(at: 49)?.kind, .held)
        XCTAssertEqual(moved(run, 150, from: 0, to: 49), 0, accuracy: 0.5)
    }

    func testC062OffScreenChangesMoveNothingVisible() {
        let run = EngineHarness.run(reading("C62")
            .at(20, .grow(.r(40), byPt: 300, at: .end, byUser: false), .grow(.r(180), byPt: -20, at: .end, byUser: false)))
        assertClean(run, "C62", evaluates: full)
        assertNoFailures(Expectations.still(run.result, rows: [key(100), key(101), key(102)], frames: 15...49), "C62")
    }

    func testC064WholeAndC065StartChangesOfRowsAboveMoveOnlyTheRowsAbove() {
        let run = EngineHarness.run(reading("C64", offsetPt: 10)
            .at(20, .setHeight(.r(98), pt: 160, at: .whole))
            .at(22, .grow(.r(99), byPt: 30, at: .start, byUser: false)))
        assertClean(run, "C64", evaluates: full)
        XCTAssertEqual(moved(run, 100, to: 49), 0, accuracy: 0.5)
        XCTAssertEqual(moved(run, 97, to: 49), -(160 - 72 + 30), accuracy: 0.5)
    }

    func testC067ManyUpdatesInOneTransactionAreOneSolve() {
        let run = EngineHarness.run(reading("C67", offsetPt: 0)
            .at(20, .grow(.r(97), byPt: 20, at: .end, byUser: false), .grow(.r(98), byPt: 30, at: .end, byUser: false),
                .grow(.r(101), byPt: 40, at: .end, byUser: false), .grow(.r(103), byPt: -10, at: .end, byUser: false)))
        assertClean(run, "C67", evaluates: full)
        XCTAssertEqual(moved(run, 97, to: 49), -50, accuracy: 0.5)
        XCTAssertEqual(moved(run, 102, to: 49), 40, accuracy: 0.5)
        XCTAssertEqual(moved(run, 104, to: 49), 30, accuracy: 0.5)
        XCTAssertEqual(run.records(at: 20), 1)
    }

    func testC071RenameAndRegroupKeepTheAnchorAndMoveNothing() {
        let run = EngineHarness.run(reading("C71", offsetPt: 30)
            .at(20, .rename(.r(100), toKey: 77_100))
            .at(24, .regroup([.key(77_100), .r(101)], intoKey: 77_200, heightPt: 44 + 62)))
        assertClean(run, "C71", evaluates: full)
        XCTAssertEqual(run.result.mode(at: 49)?.anchor?.key, RowKey(77_200))
        assertNoFailures(Expectations.still(run.result, rows: [key(99), key(102)], frames: 15...49), "C71")
    }

    func testC072DateRowsNeverAnchorAndTheirInsertionIsAbsorbed() {
        let world = World.w300d()
        let first = world.history.firstIndex { $0.key == 1_096 }!
        let run = EngineHarness.run(Scenario(name: "C72", world: world, start: .reading(row: first, offsetPt: 0), frames: 50)
            .at(20, .insert(count: 1, heightPt: 30, at: .before(.r(95)))))
        assertClean(run, "C72", evaluates: full)
        XCTAssertFalse(run.result.decisions.contains { ($0.mode.anchor?.key.raw ?? 0) >= 500_000 }, "a date row anchored")
    }

    func testC074DeletionBelowTheAnchorPullsTheRowsBelowUp() {
        let run = EngineHarness.run(reading("C74").at(20, .delete([.r(102)])))
        assertClean(run, "C74", evaluates: full)
        XCTAssertEqual(moved(run, 103, to: 49), -88, accuracy: 0.5)
        XCTAssertEqual(moved(run, 101, to: 49), 0, accuracy: 0.5)
    }

    func testC075DeletingTheAnchorRowAboveTopPutsTheNextRowOnTop() {
        let run = EngineHarness.run(reading("C75", row: 105, offsetPt: 100).at(20, .delete([.r(105)])))
        assertClean(run, "C75", evaluates: [.instant, .presence, .rest])
        assertNoFailures(Expectations.placed(run.result, row: key(106), linePt: viewport.topPt, at: 49), "C75")
        XCTAssertEqual(run.result.mode(at: 49)?.anchor?.key, key(106))
    }

    func testC076DeletingAHeldRowWithAVisibleBoundaryKeepsTheBoundaryAndReleasesTheHold() {
        let run = EngineHarness.run(Scenario(name: "C76", start: .held(row: 150, placement: .center), frames: 50)
            .at(5, .delete([.r(150)])))
        assertClean(run, "C76", evaluates: [.instant, .presence, .rest])
        XCTAssertEqual(run.result.mode(at: 49)?.kind, .reading)
        XCTAssertTrue(run.decisions.contains { $0.holdRelease == .heldRowDeleted })
        let boundary = run.result.row(key(149), at: 4)!.presentedBottomPt
        XCTAssertEqual(run.result.row(key(151), at: 49)!.presentedTopPt, boundary, accuracy: 0.5)
    }

    func testC077OffScreenInsertAndDeleteMoveNothingVisible() {
        let run = EngineHarness.run(reading("C77")
            .at(20, .insert(count: 4, heightPt: 100, at: .before(.r(50))), .delete([.r(200), .r(201)])))
        assertClean(run, "C77", evaluates: full)
        assertNoFailures(Expectations.still(run.result, rows: [key(100), key(103)], frames: 15...49), "C77")
    }

    func testC078DeletingTheNewestWhilePinnedKeepsTheBottomOnThePinLine() {
        let run = EngineHarness.run(Scenario(name: "C78", start: .pinned, frames: 50).at(4, .delete([.r(299)])))
        assertClean(run, "C78", evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(run.result.row(key(298), at: 49)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 49)?.kind, .pinned)
    }

    func testC079AdsAreTuckedBelowThePinLine() {
        var world = World.w300()
        world.history.append(WorldRow(key: 990_000, heightPt: 120, flags: [.sponsored], order: HistoryOrder(major: 1_800_000_000)))
        world.loaded = 0..<world.history.count
        let run = EngineHarness.run(Scenario(name: "C79", world: world, start: .pinned, frames: 40)
            .at(5, .incoming(heightPt: 70)))
        assertClean(run, "C79", evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(run.result.row(key(299), at: 4)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
    }

    func testC083ZeroHeightRowsNeverAnchor() {
        var world = World.w300()
        world.history[100].heightPt = 0
        let run = EngineHarness.run(Scenario(name: "C83", world: world, start: .reading(row: 101, offsetPt: 0), frames: 40)
            .at(20, .grow(.r(99), byPt: 20, at: .end, byUser: false)))
        assertClean(run, "C83", evaluates: full)
        XCTAssertFalse(run.decisions.contains { $0.mode.anchor?.key == key(100) })
    }

    func testC099ReflowKeepsTheReadingPointsFraction() {
        let run = EngineHarness.run(reading("C99", offsetPt: 40).at(20, .reflow(rows: .all, factor: 1.5)))
        assertClean(run, "C99", evaluates: [.anchor, .presence, .rest])
        let row = run.result.row(key(100), at: 49)!
        XCTAssertEqual(row.presentedTopPt, viewport.topPt - 60, accuracy: 1)
        XCTAssertEqual(run.decisions.last { $0.frame == 20 }?.instantReason, .reflow)
    }

    func testC053ReplaceWindowWithKeptKeysMovesNothing() {
        var world = World.w300()
        world.loaded = 50..<250
        let run = EngineHarness.run(Scenario(name: "C53", world: world, start: .reading(row: 150, offsetPt: 20), frames: 40)
            .at(20, .replaceWindow(rows: 40..<260)))
        assertClean(run, "C53", evaluates: full)
        assertNoFailures(Expectations.still(run.result, rows: [key(150), key(151)], frames: 15...39), "C53")
    }

    func testC140MoveKeepsTheKeyAndItsAnchor() {
        let run = EngineHarness.run(reading("C140", offsetPt: 0).at(20, .move(.r(98), to: .after(.r(103)))))
        assertClean(run, "C140", evaluates: full)
        XCTAssertEqual(moved(run, 100, to: 49), 0, accuracy: 0.5)
        XCTAssertEqual(moved(run, 104, to: 49), 72, accuracy: 0.5)
    }
}

extension EngineRun {
    func records(at frame: Int) -> Int {
        result.records.filter { $0.frame == frame }.count
    }
}
