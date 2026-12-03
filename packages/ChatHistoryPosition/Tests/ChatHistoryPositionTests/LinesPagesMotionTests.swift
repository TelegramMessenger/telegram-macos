import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class LinesPagesMotionTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()

    func testC014HeaderAfterFrameZeroKeepsScreenPositions() {
        let run = EngineHarness.run(Scenario(name: "C14", start: .reading(row: 100, offsetPt: 0), frames: 50)
            .at(20, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
        assertClean(run, "C14", evaluates: [.instant, .anchor, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [key(100), key(101)], frames: 15...49), "C14")
    }

    func testC102AHeaderPanelOverTheHeldRowLeavesTheHistoryWhereItIs() {
        let run = EngineHarness.run(Scenario(name: "C102", start: .held(row: 150, placement: .top(gapPx: 0)), frames: 60)
            .at(5, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
        assertClean(run, "C102")
        assertNoFailures(Expectations.still(run.result, rows: [key(150), key(151)], frames: 4...59), "C102")
    }

    func testC101ViewportHeightKeepsTheDistanceToTheViewportBottom() {
        let run = EngineHarness.run(Scenario(name: "C101", start: .reading(row: 100, offsetPt: 0), frames: 40)
            .at(20, .viewport(heightPt: 700)))
        assertClean(run, "C101", evaluates: [.presence, .rest])
        XCTAssertEqual(run.result.displacement(key(102), frames: 19...39) ?? .nan, -100, accuracy: 0.5)
        XCTAssertEqual(run.decisions.last { $0.frame == 20 }?.instantReason, .viewportHeight)
    }

    func testC103ComposerWhilePinnedFollowsOnItsCurveAndOtherwiseMovesNothing() {
        let pinned = EngineHarness.run(Scenario(name: "C103 pinned", start: .pinned, frames: 60)
            .at(5, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))))
        assertClean(pinned, "C103 pinned", evaluates: [.instant, .pin, .presence, .rest])
        XCTAssertEqual(pinned.result.row(key(299), at: 59)!.presentedBottomPt, 640, accuracy: 0.5)
        XCTAssertTrue(pinned.decisions.contains { $0.motion.contains("0.25") })
        let reading = EngineHarness.run(Scenario(name: "C103 reading", start: .reading(row: 100, offsetPt: 0), frames: 60)
            .at(20, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))))
        assertClean(reading, "C103 reading", evaluates: [.instant, .anchor, .presence, .rest])
        assertNoFailures(Expectations.still(reading.result, rows: [key(100), key(103)], frames: 15...59), "C103 reading")
    }

    func testC150ComposerOverTheHeldRowKeepsItVisible() {
        let run = EngineHarness.run(Scenario(name: "C150", start: .held(row: 150, placement: .minimalVisible), frames: 60)
            .at(5, .insets(topPt: nil, bottomPt: 600, curve: .easeOut(duration: 0.25))))
        assertClean(run, "C150")
        let row = run.result.row(key(150), at: 59)!
        XCTAssertLessThanOrEqual(row.presentedBottomPt, 600 + 0.5)
    }

    func testC106ScaleChangeIsInstantAndKeepsTheReadingPoint() {
        let run = EngineHarness.run(Scenario(name: "C106", start: .reading(row: 100, offsetPt: 0), frames: 40)
            .at(20, .scale(1))
            .at(30, .grow(.r(98), byPt: 20, at: .end, byUser: false)))
        assertClean(run, "C106", evaluates: [.presence, .rest])
        XCTAssertEqual(run.decisions.last { $0.frame == 20 }?.instantReason, .scale)
        assertNoFailures(Expectations.placed(run.result, row: key(100), linePt: viewport.topPt, at: 39, tolerance: 1), "C106")
    }

    func testC093PagesAreRequestedTwoViewportsAheadAndLandWithoutMovingAnything() {
        var world = World.w300()
        world.loaded = 100..<200
        let run = EngineHarness.run(Scenario(name: "C93", world: world, start: .reading(row: 103, offsetPt: 0), frames: 40))
        assertClean(run, "C93", evaluates: [.presence, .rest])
        XCTAssertEqual(run.requests(containing: "loadPage(ChatHistoryPosition.PageDirection.older)").count, 1)
        XCTAssertEqual(run.requests(containing: "loadPage(ChatHistoryPosition.PageDirection.newer)").count, 0)
        assertNoFailures(Expectations.still(run.result, rows: [key(103)], frames: 0...39), "C93")
        XCTAssertEqual(run.runner.server.loaded.lowerBound, 50)
    }

    func testPagesKeepComingWhileTheUserScrollsTowardTheEdge() {
        var world = World.w300()
        world.loaded = 180..<250
        let run = EngineHarness.run(Scenario(name: "C56", world: world, start: .reading(row: 230, offsetPt: 0), frames: 120)
            .at(5, .input(.wheel(lines: -80)))
            .at(30, .input(.wheel(lines: -80)))
            .at(55, .input(.wheel(lines: -80))))
        assertClean(run, "C56")
        XCTAssertGreaterThanOrEqual(run.requests(containing: "older").count, 1)
        XCTAssertLessThan(run.runner.server.loaded.lowerBound, 180)
    }

    func testAFailedPageIsRequestedAgainAndNeverSwallowed() {
        let world = World.w300()
        let engine = PositionEngine(lines: world.lines)
        var snapshot = Snapshot(time: PositionTime(seconds: 1000), frame: 0, modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, input: .idle,
                                overscrollPx: 0, isVisible: true)
        let opened = engine.apply(PositionTransaction(ops: [.replaceWindow(Array(world.loadedSpecs()[100..<200]))],
                                                      window: WindowEdges(containsOldest: false, containsNewest: false), lines: world.lines,
                                                      intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .oldest)))], cause: .opening),
                                  snapshot: snapshot)
        XCTAssertEqual(opened.requests.filter { $0 == .loadPage(.older) }.count, 1)
        snapshot.modelOffsetPx = opened.offsetPx
        snapshot.presentedOffsetPx = opened.offsetPx
        let quiet = engine.handle(.frame, snapshot: snapshot)
        XCTAssertFalse(quiet.requests.contains(.loadPage(.older)))
        let failed = engine.handle(.pageFailed(.older), snapshot: snapshot)
        XCTAssertEqual(failed.requests.filter { $0 == .loadPage(.older) }.count, 1)
    }

    func testC139ReducedMotionPlacesInstantlyAndStillHighlights() {
        var configuration = PositionConfiguration()
        configuration.motion = .reduced
        let run = EngineHarness.run(Scenario(name: "C139", start: .reading(row: 110, offsetPt: 0), frames: 40)
            .at(2, .jump(.r(104), JumpSpec()))
            .at(10, .grow(.r(103), byPt: 30, at: .end, byUser: false)), configuration: configuration)
        assertClean(run, "C139", evaluates: [.presence, .rest])
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [2])
        XCTAssertTrue(run.decisions.filter { $0.frame >= 2 }.allSatisfy { $0.motion == "instant" })
        XCTAssertEqual(run.decisions.first { $0.frame == 2 }?.instantReason, .reducedMotion)
    }
}

final class CoalescerTests: XCTestCase {
    private func spec(_ key: Int64) -> RowSpec {
        RowSpec(key: RowKey(key), heightPx: 100, order: HistoryOrder(major: key))
    }

    func testOpsIntentsAndResolutionsConcatenateInOrder() {
        var coalescer = TransactionCoalescer()
        XCTAssertTrue(coalescer.isEmpty)
        coalescer.append(PositionTransaction(ops: [.insert([spec(1)], at: .end)], intents: [Intent(id: IntentId(raw: 1), kind: .goDown)]))
        coalescer.append(PositionTransaction(ops: [.update(RowKey(1), heightPx: 50, location: .end, byUser: false)],
                                             intents: [Intent(id: IntentId(raw: 2), kind: .reselect)], resolutions: [.missing(IntentId(raw: 9))]))
        let merged = coalescer.drain()!
        XCTAssertEqual(merged.ops.count, 2)
        XCTAssertEqual(merged.intents.map { $0.id.raw }, [1, 2])
        XCTAssertEqual(merged.resolutions, [.missing(IntentId(raw: 9))])
        XCTAssertTrue(coalescer.isEmpty)
        XCTAssertNil(coalescer.drain())
    }

    func testAResetDiscardsEverythingQueuedBeforeIt() {
        var coalescer = TransactionCoalescer()
        coalescer.append(PositionTransaction(ops: [.insert([spec(1)], at: .end)]))
        coalescer.append(PositionTransaction(ops: [.insert([spec(2)], at: .end)], reset: .chat))
        coalescer.append(PositionTransaction(ops: [.insert([spec(3)], at: .end)]))
        let merged = coalescer.drain()!
        XCTAssertEqual(merged.reset, .chat)
        XCTAssertEqual(merged.ops, [.insert([spec(2)], at: .end), .insert([spec(3)], at: .end)])
    }

    func testLastLinesAndWindowWinAndAnimationIsInstantOnlyWhenEveryPartIs() {
        let a = Lines(viewportPx: 1600, topPx: 120, bottomPx: 1440, scale: .two)
        var b = a
        b.topPx = 200
        var coalescer = TransactionCoalescer()
        coalescer.append(PositionTransaction(window: .whole, lines: a, animation: .instant))
        coalescer.append(PositionTransaction(window: WindowEdges(containsOldest: false, containsNewest: true), lines: b, linesCurve: .rows, animation: .instant))
        var merged = coalescer.drain()!
        XCTAssertEqual(merged.lines, b)
        XCTAssertEqual(merged.linesCurve, .rows)
        XCTAssertEqual(merged.window, WindowEdges(containsOldest: false, containsNewest: true))
        XCTAssertEqual(merged.animation, .instant)
        coalescer.append(PositionTransaction(animation: .instant))
        coalescer.append(PositionTransaction(animation: .curve(.easeOut(duration: 0.3))))
        coalescer.append(PositionTransaction(animation: .curve(.easeOut(duration: 0.5))))
        merged = coalescer.drain()!
        XCTAssertEqual(merged.animation, .curve(.easeOut(duration: 0.3)))
    }

    func testScaleWinsAndALoadingPartIsDroppedWhenAnotherCarriesOps() {
        var coalescer = TransactionCoalescer()
        coalescer.append(PositionTransaction(cause: .loading))
        coalescer.append(PositionTransaction(ops: [.insert([spec(1)], at: .end)], cause: .history))
        XCTAssertEqual(coalescer.drain()!.cause, .history)
        coalescer.append(PositionTransaction(ops: [.insert([spec(1)], at: .end)], cause: .pageOlder))
        coalescer.append(PositionTransaction(cause: .scale))
        coalescer.append(PositionTransaction(cause: .width))
        XCTAssertEqual(coalescer.drain()!.cause, .scale)
    }

    func testC052ABurstInOneFrameReachesTheSameRestAsTheSameUpdatesSpread() {
        let burst = Scenario(name: "burst", start: .reading(row: 100, offsetPt: 0), frames: 80)
            .at(20, .grow(.r(98), byPt: 40, at: .end, byUser: false), .grow(.r(102), byPt: 60, at: .end, byUser: false),
                .insert(count: 2, heightPt: 50, at: .after(.r(104))), .delete([.r(96)]))
        var spread = burst
        spread.options.coalescesPerFrame = false
        let a = EngineHarness.run(burst)
        let b = EngineHarness.run(spread)
        assertClean(a, "burst")
        assertClean(b, "spread")
        XCTAssertEqual(a.engine.offsetPx, b.engine.offsetPx)
        XCTAssertEqual(a.engine.documentPx, b.engine.documentPx)
        XCTAssertEqual(a.result.sample(79)?.rows.map { $0.presentedTopPt }, b.result.sample(79)?.rows.map { $0.presentedTopPt })
    }
}
