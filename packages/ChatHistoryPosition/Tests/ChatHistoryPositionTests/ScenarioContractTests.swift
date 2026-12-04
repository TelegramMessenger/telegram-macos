import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class ScenarioContractTests: XCTestCase {
    private func key(_ row: Int) -> RowKey {
        RowKey(1_000 + Int64(row))
    }

    private func run(_ scenario: Scenario, opening: LabOpening = .oldest, referee: PositionReferee? = nil) -> (result: RunResult, runner: ScenarioRunner) {
        let runner = ScenarioRunner(scenario, decider: PointKeeper(lines: scenario.world.lines, opening: opening), referee: referee)
        return (runner.run(), runner)
    }

    private func assertClean(_ result: RunResult, _ name: String, evaluates invariants: [InvariantId] = [.instant, .anchor, .side, .presence, .rest],
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.violations.map { $0.description }, [], name, file: file, line: line)
        for invariant in invariants {
            XCTAssertGreaterThan(result.checksByInvariant[invariant, default: 0], 0, "\(name) never evaluates \(invariant.rawValue)", file: file, line: line)
        }
        XCTAssertEqual(result.worstBlankPt, 0, "\(name) shows a blank", file: file, line: line)
    }

    private func moved(_ result: RunResult, _ row: Int) -> Double {
        result.displacement(key(row), frames: 1...39) ?? .nan
    }

    func testAnAnchorRowThatGrowsAtItsEndPushesOnlyTheRowsBelow() {
        let scenario = Scenario(name: "anchor row grows at its end", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(100), byPt: 60, at: .end, byUser: false))
        let (result, _) = run(scenario, opening: .row(100, pointPt: 0, screenYPt: 60))
        assertClean(result, "end")
        XCTAssertEqual(moved(result, 99), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 100), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 101), 60, accuracy: 1e-6)
    }

    func testAnAnchorRowThatGrowsAtItsStartPushesOnlyTheRowsAbove() {
        let scenario = Scenario(name: "anchor row grows at its start", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(100), byPt: 60, at: .start, byUser: false))
        let (result, _) = run(scenario, opening: .row(100, pointPt: 0, screenYPt: 60))
        assertClean(result, "start")
        XCTAssertEqual(moved(result, 99), -60, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 101), 0, accuracy: 1e-6)
    }

    func testAnAnchorPointKeepsItsSideOfAnAtChange() {
        for (y, above, below) in [(100.0, -40.0, 0.0), (250.0, 0.0, 40.0)] {
            let scenario = Scenario(name: "anchor row grows at \(y)", start: .open(.oldest), frames: 40)
                .at(2, .grow(.r(107), byPt: 40, at: .at(y), byUser: false))
            let (result, _) = run(scenario, opening: .row(107, pointPt: 200, screenYPt: 300))
            assertClean(result, "at \(y)")
            XCTAssertEqual(moved(result, 106), above, accuracy: 1e-6, "at \(y)")
            XCTAssertEqual(moved(result, 108), below, accuracy: 1e-6, "at \(y)")
        }
    }

    func testARowAboveTheAnchorGrowsUpward() {
        let scenario = Scenario(name: "a row above the anchor grows", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(98), byPt: 60, at: .end, byUser: false))
        let (result, _) = run(scenario, opening: .row(100, pointPt: 0, screenYPt: 400))
        assertClean(result, "above")
        XCTAssertEqual(moved(result, 97), -60, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 99), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 101), 0, accuracy: 1e-6)
    }

    func testAMoveAcrossTheAnchorShiftsOnlyTheRowsPastBothEnds() {
        let scenario = Scenario(name: "a row moves from above the anchor to below it", start: .open(.oldest), frames: 40)
            .at(2, .move(.r(98), to: .after(.r(103))))
        let (result, _) = run(scenario, opening: .row(100, pointPt: 0, screenYPt: 400))
        assertClean(result, "move")
        let record = result.records.first { $0.changes.contains { $0.location == "move" } }
        XCTAssertEqual(record?.changes.first { $0.location == "move" }?.deltaPt, 72)
        XCTAssertEqual(moved(result, 97), 72, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 99), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 103), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 104), 72, accuracy: 1e-6)
    }

    func testAHeldStartPlacesItsTargetInOneInstantCommit() {
        let world = World.w300()
        let scenario = Scenario(name: "held start", start: .held(row: 150, placement: .top(gapPx: 0)), frames: 5)
        let (result, _) = run(scenario, opening: .newest, referee: DiscontinuityReferee())
        assertClean(result, "held", evaluates: [.presence, .rest])
        let landed = result.row(key(150), at: 0)
        XCTAssertEqual(landed?.presentedTopPt ?? .nan, world.viewport.topPt, accuracy: 1e-6)
    }

    func testAnInstantFarJumpReplacesTheViewWithoutGhosts() {
        let scenario = Scenario(name: "an instant far jump", start: .open(.oldest), frames: 30)
            .at(2, .jump(.r(150), JumpSpec(animated: false, highlight: nil)))
        let (result, _) = run(scenario, referee: DiscontinuityReferee())
        assertClean(result, "instant jump", evaluates: [.presence, .rest])
        XCTAssertTrue(result.samples.allSatisfy { $0.departing.isEmpty })
    }

    func testAWheelStepThatScrollsRowsOutOfViewDropsNothingInView() {
        let scenario = Scenario(name: "a 240 pt wheel step", start: .open(.oldest), frames: 40)
            .at(2, .input(.wheel(lines: 10)))
        let (result, _) = run(scenario)
        assertClean(result, "wheel", evaluates: [.presence, .rest])
        XCTAssertEqual(result.sample(39)!.modelOffsetPt - result.sample(1)!.modelOffsetPt, 240, accuracy: 1e-6)
    }

    func testADeleteSlidesTheRowsItPullsIntoView() {
        let below = Scenario(name: "delete below the anchor", start: .open(.oldest), frames: 40)
            .at(2, .delete([.r(5)]))
        let (result, _) = run(below)
        assertClean(result, "delete below")
        let rigid = Expectations.rigid(result, rows: [key(6), key(7), key(8), key(9)], byPt: -200, from: 1, settledBy: 39)
        XCTAssertEqual(rigid, [])

        let low = Scenario(name: "delete a tall row above a low anchor", start: .open(.oldest), frames: 40)
            .at(2, .delete([.r(107)]))
        let (lowResult, _) = run(low, opening: .row(110, pointPt: 0, screenYPt: 600))
        assertClean(lowResult, "delete above")
        XCTAssertEqual(Expectations.rigid(lowResult, rows: [key(103), key(104), key(105), key(106)], byPt: 300, from: 1, settledBy: 39), [])
    }

    func testAGrowthKeepsTheRowsItPushesOutOfTheRealisedWindowDrawn() {
        for growth in [256.0, 600.0] {
            let scenario = Scenario(name: "row 1 grows by \(growth)", start: .open(.oldest), frames: 40)
                .at(2, .grow(.r(1), byPt: growth, at: .end, byUser: false))
            let (result, _) = run(scenario)
            assertClean(result, "growth \(growth)")
            XCTAssertEqual(Expectations.rigid(result, rows: [key(2), key(3)], byPt: growth, from: 1, settledBy: 39), [])
        }
    }

    func testARegroupKeyedByItsLowerMemberKeepsItsPlace() {
        let scenario = Scenario(name: "album keyed by its lower member", start: .open(.oldest), frames: 40)
            .at(2, .regroup([.r(2), .r(3)], intoKey: 1_003, heightPt: 208))
        let (result, _) = run(scenario)
        assertClean(result, "regroup lower", evaluates: [.instant, .presence, .rest])
    }

    func testARegroupWhoseSurvivorIsAboveTheRealisedWindowKeepsTheVisibleLayer() {
        let scenario = Scenario(name: "album whose top member is above the realised window", start: .open(.oldest), frames: 60)
            .at(2, .input(.wheel(lines: 34)))
            .at(30, .regroup([.r(6), .r(7)], intoKey: 1_006, heightPt: 354))
        let (result, _) = run(scenario)
        assertClean(result, "regroup unrealised", evaluates: [.instant, .presence, .rest])
        let before = result.samples.last { $0.frame == 30 && $0.phase == .beforeUpdate }!
        let after = result.samples.last { $0.frame == 30 && $0.phase == .afterUpdate }!
        XCTAssertFalse(before.row(1_006)?.realised ?? true)
        XCTAssertEqual(after.row(1_006)?.layer, before.row(1_007)?.layer)
        XCTAssertEqual(after.row(1_006)!.presentedTopPt + 54, before.row(1_007)!.presentedTopPt, accuracy: 1e-6)
    }

    func testAKeyAbsorbedByARegroupCanComeBackAsAnotherRow() {
        let scenario = Scenario(name: "a key absorbed by a regroup comes back", start: .open(.oldest), frames: 40)
            .at(2, .regroup([.r(2), .r(3)], intoKey: 1_002, heightPt: 208))
            .at(30, .rename(.r(5), toKey: 1_003))
        let (result, _) = run(scenario)
        assertClean(result, "stale alias", evaluates: [.presence, .rest])
    }

    func testTheServerKeepsTheScenarioEdits() {
        let scenario = Scenario(name: "edits then a hole fill", start: .open(.oldest), frames: 70)
            .at(2, .delete([.r(5)]))
            .at(3, .grow(.r(2), byPt: 100, at: .end, byUser: false))
            .at(5, .insert(count: 1, heightPt: 50, at: .after(.r(3))))
            .at(40, .replaceWindow(rows: 0..<300))
        let (result, runner) = run(scenario)
        assertClean(result, "server edits")
        XCTAssertFalse(runner.sim.keys.contains(key(5)))
        XCTAssertFalse(runner.server.history.contains { $0.key == 1_005 })
        XCTAssertEqual(runner.sim.modelHeightPx(of: key(2)), 376)
        XCTAssertEqual(runner.sim.keys.firstIndex(of: RowKey(800_001)), runner.sim.keys.firstIndex(of: key(3)).map { $0 + 1 })
        let fill = result.records.last!
        XCTAssertEqual(fill.deleted, [])
        XCTAssertEqual(fill.inserted, [])
        XCTAssertEqual(fill.changes, [])
    }

    func testAPinnedShortHistoryWithATrailingAdRestsOnTheTrueEnd() {
        var rows: [WorldRow] = (0..<3).map { k in WorldRow(key: 1_000 + Int64(k), heightPt: 200, order: HistoryOrder(major: 1_700_000_000 + Int64(k) * 60)) }
        rows.append(WorldRow(key: 2_000, heightPt: 300, flags: [.sponsored], order: HistoryOrder(major: 1_700_000_999)))
        let world = World(history: rows)
        let scenario = Scenario(name: "pinned, short, trailing ad", world: world, start: .pinned, frames: 10)
        let (result, _) = run(scenario, opening: .newest)
        assertClean(result, "short ad", evaluates: [.pin, .rest])
        XCTAssertEqual(result.sample(9)!.row(2_000)!.presentedBottomPt, world.viewport.bottomPt - world.viewport.restGapPt, accuracy: 1e-6)
    }

    func testARegroupContainingTheAnchorKeepsTheAnchorPoint() {
        for (into, row) in [(Int64(1_103), 103), (Int64(1_103), 102), (Int64(1_102), 103), (Int64(1_102), 102)] {
            let scenario = Scenario(name: "regroup into \(into) with the anchor in r\(row)", start: .open(.oldest), frames: 40)
                .at(2, .regroup([.r(102), .r(103)], intoKey: into, heightPt: 208))
            let (result, _) = run(scenario, opening: .row(row, pointPt: 20, screenYPt: 300))
            assertClean(result, "regroup into \(into), anchor in r\(row)")
            XCTAssertEqual(moved(result, 101), 0, accuracy: 1e-6, "into \(into), anchor in r\(row)")
            XCTAssertEqual(moved(result, 104), 0, accuracy: 1e-6, "into \(into), anchor in r\(row)")
        }
    }

    func testAnAnchorRowThatGrowsAndIsRenamedInOneFrameKeepsItsSide() {
        let scenario = Scenario(name: "the anchor row grows and is renamed", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(100), byPt: 60, at: .end, byUser: false), .rename(.r(100), toKey: 5_000))
        let (result, _) = run(scenario, opening: .row(100, pointPt: 0, screenYPt: 60))
        assertClean(result, "grow and rename")
        XCTAssertEqual(moved(result, 99), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 101), 60, accuracy: 1e-6)
    }

    func testARowThatGrowsAndIsRenamedInOneFramePushesTheRowsBeyondIt() {
        let scenario = Scenario(name: "a row below the anchor grows and is renamed", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(103), byPt: 40, at: .end, byUser: false), .rename(.r(103), toKey: 6_000))
        let (result, _) = run(scenario, opening: .row(100, pointPt: 0, screenYPt: 60))
        assertClean(result, "grow and rename below")
        XCTAssertEqual(moved(result, 102), 0, accuracy: 1e-6)
        XCTAssertEqual(moved(result, 104), 40, accuracy: 1e-6)
    }

    func testARowThatEntersDuringASecondUpdateJoinsItsMovingBlock() {
        for second in [4, 8, 12] {
            let scenario = Scenario(name: "a second delete at f\(second)", start: .open(.oldest), frames: 60)
                .at(2, .delete([.r(107)]))
                .at(second, .delete([.r(105)]))
            let (result, _) = run(scenario, opening: .row(110, pointPt: 0, screenYPt: 600))
            assertClean(result, "second delete at f\(second)")
            var seams = 0
            for sample in result.samples where sample.frame >= second {
                for k in 99..<104 {
                    guard let upper = sample.row(key(k).raw), let lower = sample.row(key(k + 1).raw), upper.realised, lower.realised else { continue }
                    seams += 1
                    XCTAssertEqual(lower.presentedTopPt, upper.presentedBottomPt, accuracy: 1e-6,
                                   "f\(sample.frame) \(sample.phase): r\(k + 1) leaves r\(k) (second delete at f\(second))")
                }
            }
            XCTAssertGreaterThan(seams, 0)
        }
    }

    func testRowsThatEnterNextToAResizingRowFollowItsEdge() {
        let above = Scenario(name: "a row enters above a row that grows at its end", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(105), byPt: 10, at: .end, byUser: false))
            .at(4, .delete([.r(107)]))
        let below = Scenario(name: "a row enters below a row that shrinks at its end", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(7), byPt: -10, at: .end, byUser: false))
            .at(4, .delete([.r(2)]))
        let cases: [(scenario: Scenario, opening: LabOpening, neighbour: Int, entering: Int, edgeMotion: (RowSample) -> Double)] = [
            (above, .row(110, pointPt: 0, screenYPt: 600), 105, 104, { $0.rowResidualPt }),
            (below, .oldest, 7, 8, { $0.presentedHeightPt - $0.modelHeightPt }),
        ]
        for (scenario, opening, neighbour, entering, edgeMotion) in cases {
            let name = scenario.name
            let (result, _) = run(scenario, opening: opening)
            assertClean(result, name)
            let before = result.samples.last { $0.frame == 4 && $0.phase == .beforeUpdate }!
            let after = result.samples.last { $0.frame == 4 && $0.phase == .afterUpdate }!
            XCTAssertFalse(before.row(key(entering).raw)?.realised ?? false, "\(name): r\(entering) is drawn before the second update")
            XCTAssertTrue(after.row(key(entering).raw)?.realised ?? false, "\(name): r\(entering) is not drawn after the second update")
            XCTAssertNotEqual(before.row(key(neighbour).raw).map(edgeMotion) ?? 0, 0, accuracy: 1, "\(name): the edge r\(entering) touches is not moving")
            let upper = min(neighbour, entering)
            var seams = 0
            for sample in result.samples where sample.frame >= 4 {
                guard let a = sample.row(key(upper).raw), let b = sample.row(key(upper + 1).raw), a.realised, b.realised else { continue }
                seams += 1
                XCTAssertEqual(b.presentedTopPt, a.presentedBottomPt, accuracy: 1e-6, "\(name): f\(sample.frame) \(sample.phase)")
            }
            XCTAssertGreaterThan(seams, 0, name)
        }
    }

    func testAnOlderInsertWhilePinnedKeepsTheRowsItPullsIntoThePresentedWindowWhereTheyWere() {
        let world = World.w300()
        let scenario = Scenario(name: "an insert above while pinned", start: .pinned, frames: 40)
            .at(2, .insert(count: 3, heightPt: 120, at: .before(.r(289))))
        let (result, _) = run(scenario, opening: .newest)
        assertClean(result, "insert above while pinned", evaluates: [.instant, .presence, .rest, .pin])
        let before = result.samples.last { $0.frame == 2 && $0.phase == .beforeUpdate }!
        let after = result.samples.last { $0.frame == 2 && $0.phase == .afterUpdate }!
        for k in 289...293 {
            XCTAssertFalse(before.row(key(k).raw)?.realised ?? false, "r\(k) is drawn before the insert")
            let row = after.row(key(k).raw)
            XCTAssertTrue(row?.realised ?? false, "r\(k) is not drawn after the insert")
            XCTAssertLessThan(row?.presentedBottomPt ?? .infinity, world.viewport.topPt, "r\(k) pops into view")
        }
    }

    func testARegroupOfUndrawnRowsStartsNoMotion() {
        let scenario = Scenario(name: "a regroup far below the view", start: .open(.oldest), frames: 10)
            .at(2, .regroup([.r(200), .r(201)], intoKey: 1_200, heightPt: 50))
        let (result, _) = run(scenario)
        assertClean(result, "far regroup", evaluates: [.presence, .rest])
        let after = result.samples.last { $0.frame == 2 && $0.phase == .afterUpdate }!
        XCTAssertFalse(after.row(1_200)?.realised ?? false)
        XCTAssertEqual(after.motions, 0)
    }

    func testARestartKeepsTheContentOfAMorphingRowInPlace() {
        let scenario = Scenario(name: "a second update while a row morphs", start: .open(.oldest), frames: 40)
            .at(2, .grow(.r(3), byPt: 40, at: .start, byUser: false))
            .at(5, .grow(.r(8), byPt: 30, at: .end, byUser: false))
        let (result, _) = run(scenario)
        assertClean(result, "restart of a morphing row")
        let before = result.samples.last { $0.frame == 5 && $0.phase == .beforeUpdate }!
        XCTAssertTrue(before.row(key(3).raw)?.morphing ?? false)
        XCTAssertNotEqual(before.row(key(3).raw)!.contentTopPt - before.row(key(3).raw)!.presentedTopPt, 46, accuracy: 1)
    }

    func testTheServerKeepsMovesRenamesAndRegroups() {
        let scenario = Scenario(name: "moves, renames and regroups then a hole fill", start: .open(.oldest), frames: 60)
            .at(2, .move(.r(1), to: .after(.r(4))))
            .at(3, .rename(.r(6), toKey: 7_000))
            .at(4, .regroup([.r(8), .r(9)], intoKey: 1_008, heightPt: 100))
            .at(40, .replaceWindow(rows: 0..<300))
        let (result, runner) = run(scenario)
        assertClean(result, "server edits", evaluates: [.presence, .rest])
        let fill = result.records.last!
        XCTAssertEqual(fill.deleted, [])
        XCTAssertEqual(fill.inserted, [])
        XCTAssertEqual(fill.changes, [])
        XCTAssertEqual(runner.sim.keys, runner.server.history.map { RowKey($0.key) })
    }

    func testAHiddenRunEvaluatesNothingOnHiddenFrames() {
        let scenario = Scenario(name: "hidden", start: .open(.oldest), frames: 70).at(0, .hide)
        let (result, _) = run(scenario)
        XCTAssertEqual(result.checksByInvariant[.instant, default: 0], 0)
        XCTAssertEqual(result.checksByInvariant[.side, default: 0], 0)
        XCTAssertLessThan(result.checks, 10)
    }
}
