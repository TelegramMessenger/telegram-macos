import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class OpeningTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()

    func testC001OpenAtNewestIsPinnedAtFrameZeroAndTheRemainderMovesNothing() {
        var world = World.w300()
        world.loaded = 250..<300
        let scenario = Scenario(name: "C1", world: world, start: .open(.newest), frames: 40)
            .at(3, .replaceWindow(rows: 200..<300))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C1")
        XCTAssertEqual(run.result.mode(at: 0)?.kind, .pinned)
        XCTAssertEqual(run.decisions.first?.instantReason, .openingFrameZero)
        let newest = key(299)
        XCTAssertEqual(run.result.row(newest, at: 0).map { $0.presentedBottomPt } ?? .nan, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        assertNoFailures(Expectations.still(run.result, rows: [newest, key(298)], frames: 0...39), "C1 remainder")
    }

    func testC002ShortDocumentIsBottomAlignedOnThePinLineAndArrivalsPushOlderRowsUp() {
        let scenario = Scenario(name: "C2", world: .w5(), start: .open(.newest), frames: 50)
            .at(5, .incoming(heightPt: 60))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C2")
        XCTAssertEqual(run.result.row(key(4), at: 0)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        XCTAssertEqual(run.result.displacement(key(0), frames: 4...49) ?? .nan, -60, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 49)?.kind, .pinned)
    }

    func testC003UnreadDividerHoldsThroughBatchesAndArrivals() {
        var world = World.w300d()
        world.firstUnread = 200
        let divider = RowKey(600_192)
        world.history.insert(WorldRow(key: divider.raw, heightPt: 30, flags: [.unreadDivider, .notAnchorable],
                                      order: HistoryOrder(major: 1_700_000_000 + 192 * 60, minor: -2)), at: world.history.firstIndex { $0.key == 1_192 }!)
        world.loaded = 0..<world.history.count
        let dividerIndex = world.history.firstIndex { $0.key == divider.raw }!
        let scenario = Scenario(name: "C3", world: world, start: .open(.unread(row: dividerIndex)), frames: 70)
            .at(4, .grow(.r(world.history.count - 1), byPt: 50, at: .end, byUser: false))
            .at(6, .incoming(heightPt: 90))
            .at(8, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25)))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C3")
        XCTAssertEqual(run.result.mode(at: 0)?.kind, .held)
        XCTAssertEqual(run.result.mode(at: 0)?.hold, .openingUnread)
        XCTAssertEqual(run.result.row(divider, at: 0)!.presentedTopPt, viewport.topPt, accuracy: 0.5)
        assertNoFailures(Expectations.still(run.result, rows: [divider], frames: 0...7), "C3 holds before the panel")
        XCTAssertEqual(run.result.row(divider, at: 69)!.presentedTopPt, 104, accuracy: 0.5, "I-1: the covered divider moves to the new TOP")
    }

    func testC004DividerNearTheNewestEdgeYieldsToPinned() {
        let scenario = Scenario(name: "C4", start: .open(.unread(row: 298)), frames: 40)
            .at(4, .incoming(heightPt: 70))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C4")
        XCTAssertEqual(run.result.mode(at: 0)?.kind, .pinned)
        XCTAssertEqual(run.result.mode(at: 39)?.kind, .pinned)
    }

    func testC005SavedPositionHoldsAtItsDistance() {
        let scenario = Scenario(name: "C5 present", start: .open(.saved(row: 120, distancePt: 30)), frames: 40)
            .at(3, .grow(.r(119), byPt: 40, at: .end, byUser: false))
            .at(5, .grow(.r(125), byPt: 40, at: .end, byUser: false))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C5", evaluates: [.instant, .anchor, .side, .presence, .rest])
        XCTAssertEqual(run.result.mode(at: 0)?.hold, .openingSaved)
        assertNoFailures(Expectations.placed(run.result, row: key(120), linePt: viewport.topPt + 30, at: 0), "C5 placed")
        assertNoFailures(Expectations.still(run.result, rows: [key(120), key(121)], frames: 0...39), "C5 held")
    }

    func testC005MissingSavedRowFallsBackToTheLowerBoundOfItsOrder() {
        let world = World.w300()
        let engine = PositionEngine(lines: world.lines)
        let missing = RowKey(9_999)
        let order = world.history[140].order
        let decision = engine.apply(PositionTransaction(ops: [.replaceWindow(world.loadedSpecs())], window: .whole, lines: world.lines,
                                                        intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .saved(missing, distancePx: 300, order: order))))],
                                                        cause: .opening),
                                    snapshot: Snapshot(time: PositionTime(seconds: 1000), frame: 0, modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, input: .idle,
                                                       overscrollPx: 0, isVisible: true))
        XCTAssertEqual(decision.mode.anchor?.key, key(140))
        XCTAssertEqual(decision.mode.anchor?.distancePx, 0)
        XCTAssertEqual(engine.topPx(of: key(140))! - decision.offsetPx, world.lines.topPx)
    }

    func testC005SavedPositionClampedAtTheNewestEdgeIsPinned() {
        let scenario = Scenario(name: "C5 clamp", start: .open(.saved(row: 299, distancePt: 0)), frames: 10)
        let run = EngineHarness.run(scenario)
        assertClean(run, "C5 clamp", evaluates: [.presence, .rest])
        XCTAssertEqual(run.result.mode(at: 0)?.kind, .pinned)
    }

    func testC006FocusCentresOnMidHoldsStrictlyAndHighlightsAtFrameZero() {
        let scenario = Scenario(name: "C6", start: .open(.focus(row: 150, rect: nil)), frames: 30)
            .at(5, .incoming(heightPt: 80))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C6")
        XCTAssertEqual(run.result.mode(at: 0)?.hold, .openingFocus)
        let row = run.result.row(key(150), at: 0)!
        XCTAssertEqual(row.presentedTopPt + row.presentedHeightPt / 2, (viewport.topPt + viewport.bottomPt) / 2, accuracy: 0.5)
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [-1])
        XCTAssertEqual(run.result.highlightStarts.first?.key, key(150))
    }

    func testC006FocusNearTheNewestEdgeRebasesAndStaysHeld() {
        let scenario = Scenario(name: "C6 clamp", start: .open(.focus(row: 298, rect: nil)), frames: 30)
            .at(5, .incoming(heightPt: 80))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C6 clamp")
        XCTAssertEqual(run.result.mode(at: 29)?.kind, .held)
        assertNoFailures(Expectations.still(run.result, rows: [key(298)], frames: 0...29), "C6 strict hold")
    }

    func testC007TallFocusPutsTheTopOnTopPlusClearanceAndAQuoteRectOnMid() {
        var world = World.w300()
        world.history[150].heightPt = 1500
        let plain = EngineHarness.run(Scenario(name: "C7", world: world, start: .open(.focus(row: 150, rect: nil)), frames: 10))
        assertClean(plain, "C7", evaluates: [.rest])
        assertNoFailures(Expectations.placed(plain.result, row: key(150), linePt: viewport.topPt + viewport.topClearancePt, at: 0), "C7 top")
        let rect = FocusRect(minPx: 1600, maxPx: 1800)
        let quoted = EngineHarness.run(Scenario(name: "C7 quote", world: world, start: .open(.focus(row: 150, rect: rect)), frames: 10))
        assertClean(quoted, "C7 quote", evaluates: [.rest])
        let row = quoted.result.row(key(150), at: 0)!
        XCTAssertEqual(row.presentedTopPt + 850, (viewport.topPt + viewport.bottomPt) / 2, accuracy: 0.5)
    }

    func testC008AnchorOnlyBottomAlignsAndKeepInPlaceContinuesTheHold() {
        let scenario = Scenario(name: "C8", start: .open(.anchorOnly(row: 150)), frames: 40)
            .at(4, .keepInPlace(.r(150)), .insert(count: 2, heightPt: 70, at: .after(.r(150))))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C8")
        XCTAssertEqual(run.result.mode(at: 0)?.hold, .openingAnchorOnly)
        XCTAssertEqual(run.result.row(key(150), at: 0)!.presentedBottomPt, viewport.bottomPt, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 39)?.hold, .openingAnchorOnly)
        assertNoFailures(Expectations.still(run.result, rows: [key(150)], frames: 0...39), "C8 hold")
    }

    func testC009OldestOpensAtTheStartAndHolds() {
        let scenario = Scenario(name: "C9", start: .open(.oldest), frames: 30)
            .at(3, .grow(.r(3), byPt: 50, at: .end, byUser: false))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C9", evaluates: [.instant, .anchor, .side, .presence, .rest])
        XCTAssertEqual(run.result.mode(at: 0)?.hold, .openingOldest)
        assertNoFailures(Expectations.placed(run.result, row: key(0), linePt: viewport.topPt, at: 29), "C9")
    }

    func testC012LoadingProjectionWithRowsIsANoOp() {
        let world = World.w300()
        let engine = PositionEngine(lines: world.lines)
        let snapshot = Snapshot(time: PositionTime(seconds: 1000), frame: 0, modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, input: .idle,
                                overscrollPx: 0, isVisible: true)
        let opened = engine.apply(PositionTransaction(ops: [.replaceWindow(world.loadedSpecs())], window: .whole, lines: world.lines,
                                                      intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .newest)))], cause: .opening),
                                  snapshot: snapshot)
        var later = snapshot
        later.modelOffsetPx = opened.offsetPx
        later.presentedOffsetPx = opened.offsetPx
        let loading = engine.apply(PositionTransaction(ops: [.replaceWindow([])], cause: .loading), snapshot: later)
        XCTAssertEqual(loading.offsetPx, opened.offsetPx)
        XCTAssertEqual(engine.rowCount, 300)
        XCTAssertEqual(loading.mode.kind, .pinned)
    }

    func testC013OpeningHoldKeepsItsPlaceThroughEveryBatch() {
        let scenario = Scenario(name: "C13", start: .open(.saved(row: 100, distancePt: 0)), frames: 50)
            .at(2, .insert(count: 5, heightPt: 64, at: .before(.r(90))))
            .at(4, .grow(.r(100), byPt: 30, at: .end, byUser: false))
            .at(6, .insert(count: 3, heightPt: 50, at: .after(.r(104))))
        let run = EngineHarness.run(scenario)
        assertClean(run, "C13", evaluates: [.instant, .anchor, .side, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [key(100)], frames: 0...49), "C13")
        XCTAssertEqual(run.result.mode(at: 49)?.hold, .openingSaved)
    }

    func testC016DecisionsWhileHiddenAreInstantAndShowingMovesNothing() {
        let scenario = Scenario(name: "C16", start: .pinned, frames: 60)
            .at(2, .hide)
            .at(4, .incoming(heightPt: 120))
            .at(6, .jump(.r(150), JumpSpec()))
            .at(8, .incoming(heightPt: 60))
            .at(20, .show)
        let run = EngineHarness.run(scenario)
        assertClean(run, "C16", evaluates: [.presence, .rest])
        let hidden = run.decisions.filter { $0.frame >= 2 && $0.frame < 20 }
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertTrue(hidden.allSatisfy { $0.motion == "instant" }, hidden.map { $0.motion }.joined(separator: ","))
        assertNoFailures(Expectations.still(run.result, rows: [key(150)], frames: 20...59), "C16 shown")
        XCTAssertEqual(run.result.highlightStarts.first?.frame, 20, "SA-5: the landing while hidden highlights when shown")
    }
}
