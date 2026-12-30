import XCTest
@testable import ChatHistoryPosition

final class LinesPagesMotionTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()

    func testInsetsViewportAndScaleChanges() {
        let c14 = EngineHarness.runChecked(Scenario(name: "C14", start: .reading(row: 100, offsetPt: 0), frames: 50)
            .at(20, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))), evaluates: [.instant, .anchor, .presence, .rest])
        c14.assertStill([key(100), key(101)], frames: 15...49)

        let c102 = EngineHarness.runChecked(Scenario(name: "C102", start: .held(row: 150, placement: .top(gapPx: 0)), frames: 60)
            .at(5, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
        c102.assertStill([key(150), key(151)], frames: 4...59)

        let c101 = EngineHarness.runChecked(Scenario(name: "C101", start: .reading(row: 100, offsetPt: 0), frames: 40)
            .at(20, .viewport(heightPt: 700)), evaluates: [.presence, .rest])
        XCTAssertEqual(c101.result.displacement(key(102), frames: 19...39) ?? .nan, -100, accuracy: 0.5)
        XCTAssertEqual(c101.decisions.last { $0.frame == 20 }?.decision.instantReason, .viewportHeight)

        var configuration = PositionConfiguration()
        configuration.rowCurve = .easeOut(duration: 0.25)
        let pinned = EngineHarness.runChecked(Scenario(name: "C103 pinned", start: .pinned, frames: 60)
            .at(5, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))), configuration: configuration, evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(pinned.result.row(key(299), at: 59)!.presentedBottomPt, 640, accuracy: 0.5)
        XCTAssertTrue(pinned.decisions.contains { $0.decision.motion == .animated(.easeOut(duration: 0.25)) })

        let reading = EngineHarness.runChecked(Scenario(name: "C103 reading", start: .reading(row: 100, offsetPt: 0), frames: 60)
            .at(20, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))), evaluates: [.instant, .anchor, .presence, .rest])
        reading.assertStill([key(100), key(103)], frames: 15...59)

        let c150 = EngineHarness.runChecked(Scenario(name: "C150", start: .held(row: 150, placement: .minimalVisible), frames: 60)
            .at(5, .insets(topPt: nil, bottomPt: 600, curve: .easeOut(duration: 0.25))))
        XCTAssertLessThanOrEqual(c150.result.row(key(150), at: 59)!.presentedBottomPt, 600.5)

        let c106 = EngineHarness.runChecked(Scenario(name: "C106", start: .reading(row: 100, offsetPt: 0), frames: 40)
            .at(20, .scale(1)).at(30, .grow(.r(98), byPt: 20, at: .end, byUser: false)), evaluates: [.presence, .rest])
        XCTAssertEqual(c106.decisions.last { $0.frame == 20 }?.decision.instantReason, .scale)
        c106.assertPlaced(key(100), linePt: viewport.topPt, at: 39, tolerance: 1)
    }

    func testAViewThatGetsHigherAndLowerAgainKeepsThePlaceAtTheStartOfTheChat() {
        for (event, moved) in [(ScenarioEvent.viewport(heightPt: 950), 0.0), (.incoming(heightPt: 90), 0), (.input(.wheel(lines: 0)), 0),
                               (.scale(1), 0), (.insert(count: 1, heightPt: 100, at: .before(.r(0))), -260)] {
            let run = EngineHarness.run(Scenario(name: "start", start: .reading(row: 0, offsetPt: 40), frames: 80)
                .at(20, .viewport(heightPt: 1100)).at(40, event).at(60, .viewport(heightPt: 800)))
            XCTAssertEqual(run.result.displacement(key(2), frames: 19...79) ?? .nan, moved, accuracy: 0.5, "\(event)")
        }
    }

    func testHeldAnchorSurvivesScaleAndInsetChanges() {
        let held = EngineHarness.runChecked(Scenario(name: "held scale", start: .held(row: 150, placement: .top(gapPx: 0)), frames: 40)
            .at(5, .scale(1)).at(15, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
        XCTAssertEqual(held.result.mode(at: 39)?.hold, .jump)
        XCTAssertEqual(held.result.mode(at: 39)?.anchor?.key, key(150))
    }

    func testFirstFrameAcrossDisplaysRequestsThePageInTheScrollDirection() {
        func lines(_ scale: PixelScale) -> Lines { Lines(viewportPx: scale.px(400), topPx: 0, bottomPx: scale.px(400), scale: scale) }
        for direction in [PageDirection.older, .newer] {
            let old = PixelScale(factor: direction == .older ? 1 : 2), new = PixelScale(factor: direction == .older ? 2 : 1)
            let engine = PositionEngine(lines: lines(old))
            _ = engine.openFixture((0..<40).map { RowSpec(key: key($0), heightPx: old.px(100), order: HistoryOrder(major: Int64($0))) }, at: .oldest)
            let start = direction == .older ? 810.0 : 2790.0
            let tracking = Snapshot.testSnapshot(offset: old.px(start))
            _ = engine.handle(.inputBegan(.trackpad), snapshot: tracking)
            let changed = engine.apply(FixtureTransaction(window: WindowEdges(containsOldest: false, containsNewest: false), lines: lines(new), cause: .scale), snapshot: tracking)
            XCTAssertEqual(changed.offsetPx, new.px(start))
            XCTAssertTrue(changed.requests.isEmpty)
            let snapshot = Snapshot.testSnapshot(offset: new.px(direction == .older ? 790 : 2810))
            XCTAssertEqual(engine.handle(.frame, snapshot: snapshot).requests, [.loadPage(direction)])
            XCTAssertTrue(engine.handle(.frame, snapshot: snapshot).requests.isEmpty)
        }
    }

    func testPagingRetriesReducedMotionAndCoalescing() {
        let c93 = EngineHarness.runChecked(Scenario(name: "C93", world: .w300(loaded: 100..<200), start: .reading(row: 103, offsetPt: 0), frames: 40), evaluates: [.presence, .rest])
        XCTAssertEqual(c93.requests(containing: "loadPage(ChatHistoryPosition.PageDirection.older)").count, 1)
        XCTAssertEqual(c93.requests(containing: "loadPage(ChatHistoryPosition.PageDirection.newer)").count, 0)
        c93.assertStill([key(103)], frames: 0...39)
        XCTAssertEqual(c93.runner.server.loaded.lowerBound, 50)

        let c56 = EngineHarness.runChecked(Scenario(name: "C56", world: .w300(loaded: 180..<250), start: .reading(row: 230, offsetPt: 0), frames: 120)
            .at(5, .input(.wheel(lines: -80))).at(30, .input(.wheel(lines: -80))).at(55, .input(.wheel(lines: -80))))
        XCTAssertGreaterThanOrEqual(c56.requests(containing: "older").count, 1)
        XCTAssertLessThan(c56.runner.server.loaded.lowerBound, 180)

        let world = World.w300(), engine = PositionEngine(lines: world.lines)
        let opened = engine.openFixture(Array(world.loadedSpecs()[100..<200]), at: .oldest, window: WindowEdges(containsOldest: false, containsNewest: false), initialLines: world.lines)
        XCTAssertEqual(opened.requests.filter { $0 == .loadPage(.older) }.count, 1)
        let snapshot = Snapshot.testSnapshot(offset: opened.offsetPx)
        XCTAssertFalse(engine.handle(.frame, snapshot: snapshot).requests.contains(.loadPage(.older)))
        XCTAssertEqual(engine.handle(.pageFailed(.older), snapshot: snapshot).requests.filter { $0 == .loadPage(.older) }.count, 1)

        var reduced = PositionConfiguration(); reduced.motion = .reduced
        let c139 = EngineHarness.runChecked(Scenario(name: "C139", start: .reading(row: 110, offsetPt: 0), frames: 40)
            .at(2, .jump(.r(104), JumpSpec())).at(10, .grow(.r(103), byPt: 30, at: .end, byUser: false)), configuration: reduced, evaluates: [.presence, .rest])
        XCTAssertEqual(c139.result.highlightStarts.map(\.frame), [2])
        XCTAssertTrue(c139.decisions.filter { $0.frame >= 2 }.allSatisfy { $0.decision.motion == .instant })
        XCTAssertEqual(c139.decisions.first { $0.frame == 2 }?.decision.instantReason, .reducedMotion)

        let burst = Scenario(name: "burst", start: .reading(row: 100, offsetPt: 0), frames: 80)
            .at(20, .grow(.r(98), byPt: 40, at: .end, byUser: false), .grow(.r(102), byPt: 60, at: .end, byUser: false),
                .insert(count: 2, heightPt: 50, at: .after(.r(104))), .delete([.r(96)]))
        var spread = burst; spread.coalescesPerFrame = false
        let a = EngineHarness.runChecked(burst), b = EngineHarness.runChecked(spread)
        XCTAssertEqual(a.engine.offsetPx, b.engine.offsetPx)
        XCTAssertEqual(a.engine.rows, b.engine.rows)
        XCTAssertEqual(a.result.sample(79)?.rows.map(\.presentedTopPt), b.result.sample(79)?.rows.map(\.presentedTopPt))
    }
}
