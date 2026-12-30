import XCTest
import ChatHistoryPosition

final class PinFollowTests: XCTestCase {
    private let lines = Lines(viewportPx: 1600, topPx: 120, bottomPx: 1440, scale: .two)
    private var nextKey: Int64 = 0
    private var time = 1000.0

    private func spec(_ heightPx: Px = 100) -> RowSpec {
        nextKey += 1
        return RowSpec(key: RowKey(nextKey), heightPx: heightPx, order: HistoryOrder(major: nextKey))
    }

    private func snapshot(_ engine: PositionEngine, presented: Px? = nil, visible: Bool = true) -> Snapshot {
        time += 1.0 / 60.0
        return Snapshot.testSnapshot(time: time, offset: engine.offsetPx, presented: presented, visible: visible)
    }

    private func pinnedEngine(rows: Int = 60, configuration: PositionConfiguration = PositionConfiguration()) -> PositionEngine {
        let engine = PositionEngine(lines: lines, configuration: configuration)
        _ = engine.openFixture((0..<rows).map { _ in spec() }, initialLines: lines, animated: false, snapshot: snapshot(engine))
        XCTAssertEqual(engine.summary.kind, .pinned)
        return engine
    }

    private func arrive(_ engine: PositionEngine, heightPx: Px = 80, removingOldest: Bool = false, animated: Bool = true,
                        cause: TransactionCause = .history, presented: Px? = nil, visible: Bool = true) -> Decision {
        var ops: [RowOp] = removingOldest ? [.delete([RowKey(nextKey - Int64(engine.rowCount) + 1)])] : []
        ops.append(.insert([spec(heightPx)], at: .end))
        return engine.apply(FixtureTransaction(ops: ops, animated: animated, allowArrivals: true, cause: cause), snapshot: snapshot(engine, presented: presented, visible: visible))
    }

    private func assertHeldOnScreen(_ follow: PinFollow, _ engine: PositionEngine, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(follow.held.rowTopScreenYPx, engine.topPx(of: follow.held.key).map { $0 - follow.fromOffsetPx }, file: file, line: line)
    }

    func testAnimatedSlidingAndRapidArrivalsFollowCorrectly() throws {
        let engine = pinnedEngine(), start = engine.offsetPx
        let first = arrive(engine)
        let f1 = try XCTUnwrap(first.pinFollow)
        XCTAssertEqual(first.mode.kind, .pinned)
        XCTAssertEqual(first.offsetPx, start + 80)
        XCTAssertEqual(f1.fromOffsetPx, start)
        XCTAssertEqual(f1.curve, .rows)
        assertHeldOnScreen(f1, engine)

        let second = arrive(engine, heightPx: 120, presented: start + 30)
        let f2 = try XCTUnwrap(second.pinFollow)
        XCTAssertEqual(f2.fromOffsetPx, first.offsetPx)
        XCTAssertEqual(second.offsetPx, first.offsetPx + 120)
        assertHeldOnScreen(f2, engine)

        let beforeSlide = engine.offsetPx
        let slid = arrive(engine, heightPx: 60, removingOldest: true)
        let f3 = try XCTUnwrap(slid.pinFollow)
        XCTAssertEqual(f3.fromOffsetPx, beforeSlide - 100)
        XCTAssertEqual(slid.offsetPx, beforeSlide - 40)
        assertHeldOnScreen(f3, engine)
    }

    func testNonFollowingCausesMutationsAndStatesSuppressPinFollow() {
        let engine = pinnedEngine()
        XCTAssertNil(arrive(engine, animated: false).pinFollow)
        for cause: TransactionCause in [.opening, .remainder, .pageNewer, .width] { XCTAssertNil(arrive(engine, cause: cause).pinFollow) }
        XCTAssertNil(engine.apply(FixtureTransaction(ops: [.insert([spec()], at: .start)]), snapshot: snapshot(engine)).pinFollow)
        XCTAssertNil(engine.apply(FixtureTransaction(ops: [.update(RowKey(nextKey - 1), heightPx: 300, location: .end, byUser: false)]), snapshot: snapshot(engine)).pinFollow)
        XCTAssertNil(engine.apply(FixtureTransaction(ops: [.insert([spec(80)], at: .end)]), snapshot: snapshot(engine)).pinFollow)
        XCTAssertNil(engine.apply(FixtureTransaction(ops: [.replaceWindow((0..<40).map { _ in spec() } + [spec(80)])], allowArrivals: true), snapshot: snapshot(engine)).pinFollow)
        XCTAssertNil(arrive(engine, heightPx: 2000).pinFollow)
        XCTAssertNil(arrive(engine, visible: false).pinFollow)
        let deleted = spec(80)
        XCTAssertNil(engine.apply(FixtureTransaction(ops: [.insert([deleted], at: .end), .delete([deleted.key]), .insert([spec(80)], at: .end)]), snapshot: snapshot(engine)).pinFollow)

        var reduced = PositionConfiguration(); reduced.motion = .reduced
        XCTAssertNil(arrive(pinnedEngine(configuration: reduced)).pinFollow)
        let short = pinnedEngine(rows: 3)
        let shortDecision = arrive(short)
        XCTAssertNil(shortDecision.pinFollow)
        XCTAssertEqual(shortDecision.mode.kind, .pinned)
    }

    func testReadingTrackingGlidingAndDuplicateBatchesDoNotFollow() {
        let engine = pinnedEngine(), reading = engine.offsetPx - 1500
        _ = engine.handle(.inputBegan(.trackpad), snapshot: Snapshot.testSnapshot(time: time, offset: reading))
        XCTAssertNil(arrive(engine).pinFollow)
        _ = engine.handle(.inputEnded(.trackpad), snapshot: snapshot(engine))
        XCTAssertEqual(engine.summary.kind, .reading)
        let held = engine.offsetPx
        let whileReading = arrive(engine)
        XCTAssertNil(whileReading.pinFollow)
        XCTAssertEqual(whileReading.offsetPx, held)

        let toNewest = Intent(id: engine.mintIntentId(), kind: .toNewest(ToNewest(animated: true, reason: .other)))
        let glide = engine.apply(FixtureTransaction(intents: [toNewest]), snapshot: snapshot(engine))
        guard case .start = glide.navigation else { return XCTFail("did not glide") }
        XCTAssertNil(arrive(engine, presented: reading + 200).pinFollow)

        let dup = pinnedEngine()
        let before = dup.apply(FixtureTransaction(intents: [Intent(id: dup.mintIntentId(), kind: .jump(Jump(target: .loaded(RowKey(nextKey - 40)), animated: false)))]), snapshot: snapshot(dup))
        let arrival = spec(80)
        let older = spec(70)
        let duplicate = older
        let batch = [arrival, arrival, older, duplicate]
        XCTAssertEqual(dup.apply(FixtureTransaction(ops: [.insert(batch, at: .end)], allowArrivals: true), snapshot: snapshot(dup)).offsetPx, before.offsetPx)
        XCTAssertEqual(dup.rowCount, 62)
        XCTAssertEqual(dup.apply(FixtureTransaction(ops: [.insert(batch, at: .end)], allowArrivals: true), snapshot: snapshot(dup)).offsetPx, before.offsetPx)
    }

    func testAnArrivalThatOverflowsThePromptHoldFollowsAsItPins() throws {
        let engine = pinnedEngine(), prompt = spec(100)
        let hold = Intent(id: engine.mintIntentId(), kind: .promptHold(prompt.key, gapPx: 20))
        let lift = engine.apply(FixtureTransaction(ops: [.insert([prompt], at: .end)], intents: [hold]), snapshot: snapshot(engine))
        XCTAssertNil(lift.pinFollow)
        guard case .start(let start) = lift.navigation else { return XCTFail("prompt did not lift") }
        _ = engine.handle(.navigationMotionEnded(start.id), snapshot: snapshot(engine))
        XCTAssertEqual(engine.summary.hold, .prompt)
        let fits = arrive(engine, heightPx: engine.summary.bottomSlackPx / 2)
        XCTAssertNil(fits.pinFollow)
        XCTAssertEqual(engine.summary.hold, .prompt)
        let before = engine.offsetPx
        let overflow = arrive(engine, heightPx: engine.summary.bottomSlackPx + 200)
        let follow = try XCTUnwrap(overflow.pinFollow)
        XCTAssertEqual(overflow.mode.kind, .pinned)
        XCTAssertEqual(follow.fromOffsetPx, before)
        XCTAssertEqual(overflow.offsetPx, before + 200)
        assertHeldOnScreen(follow, engine)
    }
}
