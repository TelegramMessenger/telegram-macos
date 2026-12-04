import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

private final class TopRowKeeper: PositionDecider {
    private var geometry = ReferenceGeometry()
    private var lines: Lines
    private var offset: Px = 0
    private var sequence: UInt64 = 0
    private var minted: UInt64 = 0
    private var anchor: Anchor?
    private let driftPx: Px

    init(lines: Lines, driftPx: Px = 0) {
        self.lines = lines
        self.driftPx = driftPx
    }

    func mintIntentId() -> IntentId {
        minted += 1
        return IntentId(raw: minted)
    }

    func mintLockId() -> LockId {
        minted += 1
        return LockId(raw: minted)
    }

    private func index(_ point: InsertPoint) -> Int {
        switch point {
        case .start: return 0
        case .end: return geometry.count
        case .index(let i): return i
        case .after(let key): return (geometry.index(of: key) ?? geometry.count - 1) + 1
        case .before(let key): return geometry.index(of: key) ?? 0
        }
    }

    private var range: ClosedRange<Px> {
        let newest = geometry.totalPx - lines.pinLinePx
        return min(-lines.topPx, newest)...newest
    }

    private func decision(anchor screen: ScreenAnchor?, motion: Motion) -> Decision {
        sequence += 1
        let mode = ModeSummary(kind: .reading, anchor: anchor)
        let expected = ExpectedGeometry(offsetPx: offset, documentPx: geometry.totalPx, bottomSlackPx: 0, rowCount: geometry.count,
                                        firstKey: geometry.first()?.key, lastKey: geometry.last()?.key, anchorRowTopScreenPx: nil)
        return Decision(sequence: sequence, offsetPx: offset, anchor: screen.map { .point($0) } ?? .none, motion: motion, mode: mode, expected: expected)
    }

    func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> Decision {
        if let newLines = transaction.lines { lines = newLines }
        let opening = geometry.count == 0
        let top = snapshot.top
        for op in transaction.ops {
            switch op {
            case .replaceWindow(let rows): geometry.replaceAll(rows)
            case .insert(let rows, let point): geometry.insert(rows, at: index(point))
            case .delete(let keys): keys.forEach { _ = geometry.remove($0) }
            case .update(let key, let height, _, _): geometry.setHeight(key, height)
            default: XCTFail("TopRowKeeper does not support \(op)")
            }
        }
        if opening {
            offset = -lines.topPx
            return decision(anchor: nil, motion: .instant)
        }
        guard let top = top, let rowTop = geometry.topPx(of: top.key) else { return decision(anchor: nil, motion: .instant) }
        offset = min(max(rowTop + top.pointPx - top.screenYPx + driftPx, range.lowerBound), range.upperBound)
        anchor = Anchor(key: top.key, pointPx: top.pointPx, line: .top, distancePx: top.screenYPx - lines.topPx)
        let index = geometry.index(of: top.key) ?? 0
        return decision(anchor: ScreenAnchor(key: top.key, index: index, pointPx: top.pointPx, screenYPx: top.screenYPx - driftPx), motion: .animated(.rows))
    }

    func handle(_ event: PositionEvent, snapshot: Snapshot) -> Decision {
        decision(anchor: nil, motion: .instant)
    }
}

final class ScenarioRunnerTests: XCTestCase {
    private func scenario() -> Scenario {
        Scenario(name: "reading through overlapping updates", start: .open(.oldest), frames: 70)
            .at(2, .grow(.r(3), byPt: 60, at: .end, byUser: false))
            .at(5, .grow(.r(1), byPt: 40, at: .end, byUser: false), .delete([.r(5)]))
            .at(8, .insert(count: 2, heightPt: 50, at: .after(.r(6))))
            .at(12, .grow(.r(2), byPt: -20, at: .end, byUser: false))
    }

    func testAnAnchorKeepingDeciderRunsClean() {
        let world = World.w300()
        let runner = ScenarioRunner(scenario(), decider: TopRowKeeper(lines: world.lines))
        let result = runner.run()
        XCTAssertEqual(result.violations.map { $0.description }, [])
        for invariant in [InvariantId.instant, .anchor, .side, .presence, .rest] {
            XCTAssertGreaterThan(result.checksByInvariant[invariant, default: 0], 0, invariant.rawValue)
        }
        XCTAssertEqual(result.frameSamples.count, 70)
        XCTAssertEqual(result.records.count, 5)
        XCTAssertEqual(result.worstBlankPt, 0)
        XCTAssertTrue(result.frameSamples.last!.isAtRest)
        XCTAssertTrue(result.samples.contains { !$0.departing.isEmpty }, "the deleted visible row leaves as a ghost")
        XCTAssertEqual(Expectations.still(result, rows: [RowKey(1_000)], frames: 0...69), [])
    }

    func testADriftingDeciderIsCaught() {
        let world = World.w300()
        let result = ScenarioRunner(scenario(), decider: TopRowKeeper(lines: world.lines, driftPx: 2)).run()
        let fired = Set(result.violations.map { $0.invariant })
        XCTAssertTrue(fired.contains(.anchor), "\(fired)")
        XCTAssertFalse(Expectations.still(result, rows: [RowKey(1_000)], frames: 0...69).isEmpty)
    }

    func testHistoryServerAnswersPagesWindowsAndArrivals() {
        var world = World.w300()
        world.loaded = 100..<200
        let server = HistoryServer(world: world, pageAnswerFrames: 3, preloadAnswerFrames: 12)
        server.handle(.loadPage(.older), frame: 0)
        server.handle(.loadPage(.older), frame: 1)
        XCTAssertEqual(server.outstandingPages, [.older])
        XCTAssertTrue(server.deliverDue(frame: 2).isEmpty)
        let page = server.deliverDue(frame: 3)
        XCTAssertEqual(page.count, 1)
        XCTAssertEqual(server.loaded, 50..<200)
        if case .insert(let rows, at: .start) = page[0].ops.first {
            XCTAssertEqual(rows.map { $0.key.raw }, (50..<100).map { 1_000 + Int64($0) })
        } else {
            XCTFail("expected an insert at the start")
        }
        XCTAssertNil(server.incoming(key: 9_000, heightPt: 44), "the window does not hold the newest message")
        let id = IntentId(raw: 3)
        server.handle(.loadWindow(.around(HistoryRef(raw: 280)), for: id), frame: 4)
        server.handle(.loadWindow(.around(HistoryRef(raw: 900)), for: IntentId(raw: 4)), frame: 4)
        server.handle(.cancelWindow(IntentId(raw: 4)), frame: 5)
        let window = server.deliverDue(frame: 16)
        XCTAssertEqual(window.count, 1)
        XCTAssertEqual(window[0].resolutions, [.found(id, RowKey(1_280), nil)])
        XCTAssertEqual(server.loaded, 240..<301)
        XCTAssertEqual(server.windowEdges, WindowEdges(containsOldest: false, containsNewest: true))
        let arrival = server.incoming(key: 9_001, heightPt: 44)
        XCTAssertEqual(arrival?.ops.count, 1)
        XCTAssertEqual(server.loaded, 240..<302)
        server.handle(.loadWindow(.around(HistoryRef(raw: 5_000)), for: IntentId(raw: 5)), frame: 20)
        XCTAssertEqual(server.deliverDue(frame: 40).first?.resolutions, [.missing(IntentId(raw: 5))])
    }

    func testTheServerShiftsItsWindowForEditsBeforeIt() {
        var world = World.w300()
        world.loaded = 100..<200
        let server = HistoryServer(world: world)
        let spec = RowSpec(key: RowKey(9_000), heightPx: 88, order: HistoryOrder(major: 1))
        server.record([.insert([spec], at: .before(RowKey(1_050)))])
        XCTAssertEqual(server.loaded, 101..<201)
        XCTAssertEqual(server.setLoaded(server.loaded).map { $0.key.raw }, (100..<200).map { 1_000 + Int64($0) })
        server.record([.delete([RowKey(1_020)])])
        XCTAssertEqual(server.loaded, 100..<200)
        server.record([.move(RowKey(1_120), to: .after(RowKey(1_150))), .rename(RowKey(1_130), to: RowKey(7_000)),
                       .regroup([RowKey(1_140), RowKey(1_141)], into: RowSpec(key: RowKey(1_140), heightPx: 100, order: HistoryOrder(major: 2)), location: .whole)])
        let keys = server.setLoaded(server.loaded).map { $0.key.raw }
        XCTAssertEqual(keys.count, 99)
        XCTAssertEqual(keys.firstIndex(of: 1_120), keys.firstIndex(of: 1_150).map { $0 + 1 })
        XCTAssertTrue(keys.contains(7_000))
        XCTAssertFalse(keys.contains(1_130))
        XCTAssertFalse(keys.contains(1_141))
        XCTAssertEqual(server.history.first { $0.key == 1_140 }?.heightPt, 50)
    }

    func testTheServerClampsARangePastItsHistory() {
        let server = HistoryServer(world: World.w300())
        XCTAssertEqual(server.setLoaded(400..<500), [])
        XCTAssertEqual(server.loaded, 300..<300)
        XCTAssertEqual(server.setLoaded(-5..<10).count, 10)
        XCTAssertEqual(server.loaded, 0..<10)
        XCTAssertEqual(server.setLoaded(295..<400).count, 5)
        XCTAssertEqual(server.loaded, 295..<300)
    }
}
