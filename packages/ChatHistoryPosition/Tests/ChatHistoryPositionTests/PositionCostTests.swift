import XCTest
@testable import ChatHistoryPosition

final class PositionCostTests: XCTestCase {
    private let lines = Viewport().lines

    private func rows(_ count: Int) -> [RowSpec] {
        (0..<Int64(count)).map { RowSpec(key: RowKey($0), heightPx: 60 + ($0 * 37) % 400, order: HistoryOrder(major: $0)) }
    }

    private func assertRowLayout(_ rows: [RowSpec], in engine: PositionEngine, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(engine.rowCount, rows.count, file: file, line: line)
        var top: Px = 0, layout: [[Px]] = []
        for (index, row) in rows.enumerated() {
            XCTAssertEqual(engine.topPx(of: row.key), top, file: file, line: line)
            if top + row.heightPx > 0 { layout.append([row.key.raw, Px(index), top, row.heightPx]) }
            top += row.heightPx
        }
        XCTAssertEqual(engine.rows.map { [$0.key.raw, Px($0.index), $0.topPx, $0.heightPx] }, layout, file: file, line: line)
    }

    private final class Driver {
        let engine: PositionEngine
        var time = 1000.0
        var offset: Px = 0

        init(lines: Lines, rows: [RowSpec]) {
            engine = PositionEngine(lines: lines, expectedRows: rows.count)
            offset = engine.openFixture(rows, initialLines: lines, snapshot: snapshot()).offsetPx
        }

        func highlight(_ key: RowKey) -> IntentId {
            let id = engine.mintIntentId()
            apply(FixtureTransaction(intents: [Intent(id: id, kind: .jump(Jump(target: .loaded(key), animated: false, highlight: HighlightRequest(kind: .message))))]))
            return id
        }

        func snapshot() -> Snapshot {
            time += 1.0 / 120
            return Snapshot.testSnapshot(time: time, offset: offset)
        }

        @discardableResult
        func apply(_ transaction: FixtureTransaction) -> Decision {
            let decision = engine.apply(transaction, snapshot: snapshot())
            offset = decision.offsetPx
            return decision
        }

        @discardableResult
        func handle(_ event: PositionEvent) -> Decision {
            let decision = engine.handle(event, snapshot: snapshot())
            offset = decision.offsetPx
            return decision
        }
    }

    func testRegroupKeepsTheEarliestSlotAcrossMissingAndReorderedMembers() {
        let original = rows(80)
        for indices in [[21, 22], [25, 24, 23, 22, 21], [28, 21, 26, 22]] {
            for survivor in [original[indices[0]].key, RowKey(100)] {
                let driver = Driver(lines: lines, rows: original)
                let merged = RowSpec(key: survivor, heightPx: 320, order: original[21].order)
                let members = [RowKey(101)] + indices.map { original[$0].key }
                let first = original.firstIndex { members.contains($0.key) }!
                driver.apply(FixtureTransaction(ops: [.delete(members), .insert([merged], at: .index(first))]))
                var expected = original.filter { !members.contains($0.key) }
                expected.insert(merged, at: 21)
                assertRowLayout(expected, in: driver.engine)
                for key in members where key != survivor { XCTAssertNil(driver.engine.topPx(of: key)) }
            }
        }
    }

    func testWheelIdleCannotSettleANewTrackpadGestureOverAnIncomingRow() throws {
        let driver = Driver(lines: lines, rows: rows(80))
        let idle = try XCTUnwrap(driver.handle(.inputStep(.wheel, settleAfter: 0.12)).timers.first)
        XCTAssertTrue(driver.handle(.inputBegan(.trackpad)).cancelledTimers.contains(idle.kind))
        let arrival = RowSpec(key: RowKey(80), heightPx: 120, order: HistoryOrder(major: 80))
        let before = driver.apply(FixtureTransaction(ops: [.insert([arrival], at: .end)], allowArrivals: true))
        XCTAssertEqual(before.mode.tracking, .trackpad)
        driver.time = idle.at.seconds
        let stale = driver.handle(.timer(idle))
        XCTAssertEqual(stale.mode.tracking, .trackpad)
        XCTAssertEqual(stale.offsetPx, before.offsetPx)
        let end = driver.handle(.inputEnded(.trackpad))
        XCTAssertNil(end.mode.tracking)
        XCTAssertEqual(end.offsetPx, before.offsetPx + arrival.heightPx)
    }

    func testSparseRunDeletionMatchesTheWindow() {
        let window = rows(400), middle = window[200].key
        func run(_ rows: PositionRows, animated: Bool, retry: (() -> [RowSpec])? = nil) -> (Decision, Driver) {
            let driver = Driver(lines: lines, rows: window)
            driver.apply(FixtureTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(middle), animated: animated, highlight: HighlightRequest(kind: .message))))]))
            return (driver.engine.apply(PositionTransaction(rows: rows), snapshot: driver.snapshot(), retryWithWindow: retry), driver)
        }
        let cases: [[RowKey]] = [0..<80, 188..<214, 200..<400, 350..<400, 0..<400].map { window[$0].map(\.key) }
            + [[210, 211, 209, 209, 900, 199, 200, 201, 214, 1, 2, 0].map { RowKey(Int64($0)) }]
        for keys in cases {
            for animated in [false, true] {
                let removed = Set(keys)
                let kept = window.filter { !removed.contains($0.key) }
                let (ref, old) = run(.window(kept), animated: animated)
                var retries = 0
                let changes = PositionRows.changes(count: kept.count, removed: keys, inserted: [], updated: [])
                let (res, new) = run(changes, animated: animated) {
                    retries += 1
                    return kept
                }
                XCTAssertEqual(retries, keys.count == window.count - kept.count ? 0 : 1)
                XCTAssertEqual(res.offsetPx, ref.offsetPx); XCTAssertEqual(res.anchor, ref.anchor)
                XCTAssertEqual(res.mode, ref.mode); XCTAssertEqual(res.navigation, ref.navigation)
                XCTAssertEqual(res.highlights, ref.highlights); XCTAssertEqual(res.cancelledTimers, ref.cancelledTimers)
                XCTAssertEqual(res.holdRelease, ref.holdRelease); XCTAssertEqual(new.engine.rowCount, old.engine.rowCount)
                XCTAssertEqual(new.engine.rows, old.engine.rows)
            }
        }
    }

    func testWindowReplacementAndRunDeleteClearDisplacedHighlights() {
        let window = rows(80)
        for keepLive in [false, true] {
            let driver = Driver(lines: lines, rows: window)
            let lost = driver.highlight(window[20].key), kept = driver.highlight(window[40].key), live = driver.highlight(window[60].key)
            let result = driver.apply(FixtureTransaction(ops: [.replaceWindow(Array(window[30..<(keepLive ? 70 : 50)]))]))
            XCTAssertEqual(result.highlights.count, keepLive ? 1 : 2)
            XCTAssertTrue(result.highlights.contains(.clear(key: window[20].key, id: lost)))
            XCTAssertTrue(result.cancelledTimers.contains(.highlightFadeEnd(lost)))
            XCTAssertEqual(result.cancelledTimers.contains(.highlightEnd(live)), !keepLive)
            XCTAssertFalse(result.cancelledTimers.contains(.highlightFadeEnd(kept)))
            driver.apply(FixtureTransaction(ops: [.replaceWindow(window)]))
            driver.time += 0.2
            func fire(_ id: IntentId) -> [HighlightCommand] {
                driver.handle(.timer(TimerRequest(kind: .highlightFadeEnd(id), at: PositionTime(seconds: driver.time)))).highlights
            }
            XCTAssertTrue(fire(lost).isEmpty)
            XCTAssertEqual(fire(kept), [.clear(key: window[40].key, id: kept)])
        }
        let keys = window[29...34].map(\.key)
        for reverse in [false, true] {
            let driver = Driver(lines: lines, rows: window)
            let fading = driver.highlight(reverse ? keys[4] : keys[1]), live = driver.highlight(reverse ? keys[1] : keys[4])
            let decision = driver.apply(FixtureTransaction(ops: [.delete(keys)]))
            XCTAssertEqual(decision.highlights, [.clear(key: keys[1], id: reverse ? live : fading), .clear(key: keys[4], id: reverse ? fading : live)])
            let cancelled: [TimerKind] = [.highlightFadeEnd(fading), .highlightEnd(live)]
            XCTAssertEqual(decision.cancelledTimers, reverse ? Array(cancelled.reversed()) : cancelled)
            XCTAssertEqual(driver.engine.rows.first { $0.key == window[35].key }?.index, 29)
        }
    }

    func testLoadingOverlappingPagesKeepsTheReadingPosition() {
        let history = rows(1_000)
        for overlap in [0, 20] {
            let driver = Driver(lines: lines, rows: Array(history.suffix(200)))
            let target = history[900].key
            let before = driver.apply(FixtureTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(target), animated: false)))]))
            let screenY = driver.engine.topPx(of: target)! - before.offsetPx
            for index in stride(from: 700, through: 0, by: -100) {
                let page = Array(history[index..<(index + 100 + overlap)])
                let result = driver.apply(FixtureTransaction(ops: [.insert(page, at: .start)], cause: .pageOlder))
                XCTAssertEqual(driver.engine.rowCount, history.count - index)
                XCTAssertEqual(driver.engine.topPx(of: target)! - result.offsetPx, screenY)
                XCTAssertEqual(driver.engine.rows.first { $0.key == history[index].key }?.index, 0)
            }
        }
    }
}
