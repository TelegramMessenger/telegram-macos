import XCTest
import ChatHistoryPosition

final class PinFollowTests: XCTestCase {
    private let lines = Lines(viewportPx: 1600, topPx: 120, bottomPx: 1440, scale: .two)
    private var nextKey: Int64 = 0
    private var time = 1000.0

    private func spec(_ heightPx: Px = 100, arrival: Bool = false) -> RowSpec {
        nextKey += 1
        return RowSpec(key: RowKey(nextKey), heightPx: heightPx, order: HistoryOrder(major: nextKey), isArrival: arrival)
    }

    private func snapshot(_ engine: PositionEngine, presented: Px? = nil, visible: Bool = true) -> Snapshot {
        time += 1.0 / 60.0
        return Snapshot(time: PositionTime(seconds: time), frame: 0, modelOffsetPx: engine.offsetPx, presentedOffsetPx: presented ?? engine.offsetPx,
                        top: nil, input: .idle, overscrollPx: 0, isVisible: visible)
    }

    private func pinnedEngine(rows: Int = 60, configuration: PositionConfiguration = PositionConfiguration()) -> PositionEngine {
        let engine = PositionEngine(lines: lines, configuration: configuration)
        let specs = (0 ..< rows).map { _ in spec() }
        _ = engine.apply(PositionTransaction(ops: [.replaceWindow(specs)], window: .whole, lines: lines,
                                             intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .newest)))],
                                             animation: .instant, cause: .opening),
                         snapshot: snapshot(engine))
        XCTAssertEqual(engine.summary.kind, .pinned)
        return engine
    }

    private func arrive(_ engine: PositionEngine, heightPx: Px = 80, removingOldest: Bool = false, animation: TransactionAnimation = .structural,
                        cause: TransactionCause = .history, presented: Px? = nil) -> Decision {
        var ops: [RowOp] = []
        if removingOldest { ops.append(.delete([RowKey(nextKey - Int64(engine.rowCount) + 1)])) }
        ops.append(.insert([spec(heightPx, arrival: true)], at: .end))
        return engine.apply(PositionTransaction(ops: ops, animation: animation, cause: cause), snapshot: snapshot(engine, presented: presented))
    }

    private func assertHeldOnScreen(_ follow: PinFollow, _ engine: PositionEngine, file: StaticString = #filePath, line: UInt = #line) {
        guard let top = engine.topPx(of: follow.held.key) else {
            XCTFail("the held row is gone", file: file, line: line)
            return
        }
        XCTAssertEqual(follow.held.rowTopScreenYPx, top - follow.fromOffsetPx, file: file, line: line)
    }

    func testAnAnimatedArrivalWhilePinnedFollowsFromTheOldViewportToTheNewEdge() throws {
        let engine = pinnedEngine()
        let before = engine.offsetPx
        let decision = arrive(engine)
        let follow = try XCTUnwrap(decision.pinFollow)
        XCTAssertEqual(decision.mode.kind, .pinned)
        XCTAssertEqual(decision.offsetPx, before + 80)
        XCTAssertEqual(follow.fromOffsetPx, before)
        XCTAssertEqual(follow.curve, .rows)
        assertHeldOnScreen(follow, engine)
        XCTAssertEqual(engine.offsetPx, decision.offsetPx)
    }

    func testAnArrivalThatSlidesTheWindowFollowsOnlyByTheArrivalAndKeepsTheVisibleRowsOnScreen() throws {
        let engine = pinnedEngine()
        let before = engine.offsetPx
        let decision = arrive(engine, heightPx: 60, removingOldest: true)
        let follow = try XCTUnwrap(decision.pinFollow)
        XCTAssertEqual(follow.fromOffsetPx, before - 100)
        XCTAssertEqual(decision.offsetPx, before - 100 + 60)
        assertHeldOnScreen(follow, engine)
    }

    func testRapidArrivalsFollowFromTheModelOffsetWhileThePreviousFollowIsStillPresented() throws {
        let engine = pinnedEngine()
        let start = engine.offsetPx
        let first = try XCTUnwrap(arrive(engine).pinFollow)
        XCTAssertEqual(first.fromOffsetPx, start)
        let firstTarget = engine.offsetPx
        let second = arrive(engine, heightPx: 120, presented: start + 30)
        let follow = try XCTUnwrap(second.pinFollow)
        XCTAssertEqual(follow.fromOffsetPx, firstTarget)
        XCTAssertEqual(second.offsetPx, firstTarget + 120)
        assertHeldOnScreen(follow, engine)
    }

    func testInstantTransactionsOpeningsAndPagesNeverFollow() {
        let engine = pinnedEngine()
        XCTAssertNil(arrive(engine, animation: .instant).pinFollow)
        XCTAssertEqual(engine.summary.kind, .pinned)
        XCTAssertNil(arrive(engine, cause: .opening).pinFollow)
        XCTAssertNil(arrive(engine, cause: .remainder).pinFollow)
        XCTAssertNil(arrive(engine, cause: .pageNewer).pinFollow)
        XCTAssertNil(arrive(engine, cause: .width).pinFollow)
    }

    func testRowsThatAreNotArrivalsAndGrowthOfTheNewestRowDoNotFollow() {
        let engine = pinnedEngine()
        let older = engine.apply(PositionTransaction(ops: [.insert([spec()], at: .start)]), snapshot: snapshot(engine))
        XCTAssertNil(older.pinFollow)
        let newest = RowKey(nextKey - 1)
        let growth = engine.apply(PositionTransaction(ops: [.update(newest, heightPx: 300, location: .end, byUser: false)]), snapshot: snapshot(engine))
        XCTAssertNil(growth.pinFollow)
        let plain = engine.apply(PositionTransaction(ops: [.insert([spec(80)], at: .end)]), snapshot: snapshot(engine))
        XCTAssertNil(plain.pinFollow)
        XCTAssertEqual(engine.summary.kind, .pinned)
    }

    func testAWindowReplacementNeverFollows() {
        let engine = pinnedEngine()
        let rows = (0 ..< 40).map { _ in spec() } + [spec(80, arrival: true)]
        let decision = engine.apply(PositionTransaction(ops: [.replaceWindow(rows)]), snapshot: snapshot(engine))
        XCTAssertNil(decision.pinFollow)
    }

    func testAnArrivalTallerThanTheViewportDoesNotFollow() {
        let engine = pinnedEngine()
        XCTAssertNil(arrive(engine, heightPx: 2000).pinFollow)
        XCTAssertEqual(engine.summary.kind, .pinned)
    }

    func testAnArrivalWhileReadingHoldsAndDoesNotFollow() {
        let engine = pinnedEngine()
        let reading = engine.offsetPx - 1500
        _ = engine.handle(.inputBegan(.trackpad), snapshot: Snapshot(time: PositionTime(seconds: time), frame: 0, modelOffsetPx: reading,
                                                                      presentedOffsetPx: reading, top: nil, input: .tracking(.trackpad),
                                                                      overscrollPx: 0, isVisible: true))
        let tracked = arrive(engine)
        XCTAssertNil(tracked.pinFollow)
        _ = engine.handle(.inputEnded(.trackpad), snapshot: snapshot(engine))
        XCTAssertEqual(engine.summary.kind, .reading)
        let held = engine.offsetPx
        let decision = arrive(engine)
        XCTAssertNil(decision.pinFollow)
        XCTAssertEqual(decision.offsetPx, held)
        XCTAssertEqual(decision.goDown.hiddenArrivals, 2)
    }

    func testAnArrivalDuringANavigationGlideDoesNotFollow() {
        let engine = pinnedEngine()
        let reading = engine.offsetPx - 1500
        _ = engine.handle(.inputBegan(.trackpad), snapshot: Snapshot(time: PositionTime(seconds: time), frame: 0, modelOffsetPx: reading,
                                                                      presentedOffsetPx: reading, top: nil, input: .tracking(.trackpad),
                                                                      overscrollPx: 0, isVisible: true))
        _ = engine.handle(.inputEnded(.trackpad), snapshot: snapshot(engine))
        let toNewest = Intent(id: engine.mintIntentId(), kind: .toNewest(ToNewest(animated: true, reason: .other)))
        let start = engine.apply(PositionTransaction(intents: [toNewest]), snapshot: snapshot(engine))
        guard case .start = start.navigation else {
            XCTFail("the jump to the newest row does not glide")
            return
        }
        XCTAssertNil(arrive(engine, presented: reading + 200).pinFollow)
    }

    func testHiddenOrReducedMotionDoesNotFollow() {
        let engine = pinnedEngine()
        let hidden = engine.apply(PositionTransaction(ops: [.insert([spec(80, arrival: true)], at: .end)]), snapshot: snapshot(engine, visible: false))
        XCTAssertNil(hidden.pinFollow)
        var configuration = PositionConfiguration()
        configuration.motion = .reduced
        let reduced = pinnedEngine(configuration: configuration)
        XCTAssertNil(arrive(reduced).pinFollow)
    }

    func testAShortHistoryThatCannotScrollDoesNotFollow() {
        let engine = pinnedEngine(rows: 3)
        let decision = arrive(engine)
        XCTAssertNil(decision.pinFollow)
        XCTAssertEqual(decision.mode.kind, .pinned)
    }

    func testAnArrivalThatOverflowsThePromptHoldFollowsAsItPins() throws {
        let engine = pinnedEngine()
        let prompt = spec(100)
        let hold = Intent(id: engine.mintIntentId(), kind: .promptHold(prompt.key, gapPx: 20))
        let lift = engine.apply(PositionTransaction(ops: [.insert([prompt], at: .end)], intents: [hold]), snapshot: snapshot(engine))
        XCTAssertNil(lift.pinFollow)
        guard case .start(let start) = lift.navigation else {
            XCTFail("the prompt does not lift")
            return
        }
        _ = engine.handle(.navigationMotionEnded(start.id), snapshot: snapshot(engine))
        XCTAssertEqual(engine.summary.hold, .prompt)
        let slack = engine.bottomSlackPx
        XCTAssertGreaterThan(slack, 0)
        let fits = arrive(engine, heightPx: slack / 2)
        XCTAssertNil(fits.pinFollow)
        XCTAssertEqual(engine.summary.hold, .prompt)
        let before = engine.offsetPx
        let overflow = arrive(engine, heightPx: engine.bottomSlackPx + 200)
        let follow = try XCTUnwrap(overflow.pinFollow)
        XCTAssertEqual(overflow.mode.kind, .pinned)
        XCTAssertEqual(follow.fromOffsetPx, before)
        XCTAssertEqual(overflow.offsetPx, before + 200)
        assertHeldOnScreen(follow, engine)
    }
}
