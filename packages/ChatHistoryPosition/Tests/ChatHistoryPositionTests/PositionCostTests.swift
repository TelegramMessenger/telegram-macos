import XCTest
@testable import ChatHistoryPosition

final class PositionCostTests: XCTestCase {
    private let lines = Viewport().lines

    private func rows(_ count: Int) -> [RowSpec] {
        (0..<count).map { RowSpec(key: RowKey(Int64($0)), heightPx: Px(60 + ($0 * 37) % 400), order: HistoryOrder(major: Int64($0))) }
    }

    private func assertRowLayout(_ rows: [RowSpec], in engine: PositionEngine, file: StaticString = #filePath, line: UInt = #line) -> Px {
        XCTAssertEqual(engine.rowCount, rows.count, file: file, line: line)
        var top: Px = 0
        for (index, row) in rows.enumerated() {
            XCTAssertEqual(engine.geometry.index(of: row.key), index, file: file, line: line)
            XCTAssertEqual(engine.topPx(of: row.key), top, file: file, line: line)
            XCTAssertEqual(engine.geometry.heightPx(of: row.key), row.heightPx, file: file, line: line)
            top += row.heightPx
        }
        XCTAssertEqual(engine.geometry.totalPx, top, file: file, line: line)
        return top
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
            apply(PositionTransaction(intents: [Intent(id: id, kind: .jump(Jump(target: .loaded(key), animated: false, highlight: HighlightRequest(kind: .message))))]))
            return id
        }

        func snapshot(input: InputPhase = .idle) -> Snapshot {
            time += 1.0 / 120
            return Snapshot.testSnapshot(time: time, offset: offset, input: input)
        }

        @discardableResult
        func apply(_ transaction: PositionTransaction) -> Decision {
            let decision = engine.apply(transaction, snapshot: snapshot())
            offset = decision.offsetPx
            return decision
        }

        @discardableResult
        func handle(_ event: PositionEvent, input: InputPhase = .idle) -> Decision {
            let decision = engine.handle(event, snapshot: snapshot(input: input))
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
                driver.apply(PositionTransaction(ops: [.regroup(members, into: merged, location: .whole)]))
                var expected = original.filter { !members.contains($0.key) }
                expected.insert(merged, at: 21)
                _ = assertRowLayout(expected, in: driver.engine)
                for key in members where key != survivor { XCTAssertNil(driver.engine.geometry.index(of: key)) }
            }
        }
    }

    func testMovesResolveTheirDestinationAfterRemovingTheSource() {
        let original = rows(20), key = original[7].key
        let destinations: [(InsertPoint, Int)] = [
            (.start, 0), (.end, 19), (.index(-1), 0), (.index(7), 7), (.index(27), 19),
            (.before(RowKey(2)), 2), (.after(RowKey(2)), 3), (.before(RowKey(8)), 7), (.after(RowKey(8)), 8),
            (.before(key), 0), (.after(key), 19), (.before(RowKey(30)), 0), (.after(RowKey(30)), 19),
        ]
        for (point, target) in destinations {
            let driver = Driver(lines: lines, rows: original), order = HistoryOrder(major: 99, minor: 5)
            driver.apply(PositionTransaction(ops: [.move(key, to: point, order: order), .move(RowKey(30), to: .start)]))
            var expected = original
            let moved = expected.remove(at: 7)
            expected.insert(moved, at: target)
            let top = assertRowLayout(expected, in: driver.engine)
            let hit = driver.engine.firstRow(inScreenRange: -driver.offset..<(top - driver.offset)) { $0.key == key }
            XCTAssertEqual(hit?.order, order)
            XCTAssertEqual(hit?.heightPx, moved.heightPx)
        }
    }

    func testWheelIdleCannotSettleANewTrackpadGestureOverAnIncomingRow() throws {
        let driver = Driver(lines: lines, rows: rows(80))
        let idle = try XCTUnwrap(driver.handle(.inputStep(.wheel, settleAfter: 0.12)).timers.first)
        XCTAssertTrue(driver.handle(.inputBegan(.trackpad), input: .tracking(.trackpad)).cancelledTimers.contains(idle.kind))
        let arrival = RowSpec(key: RowKey(80), heightPx: 120, order: HistoryOrder(major: 80), isArrival: true)
        let before = driver.apply(PositionTransaction(ops: [.insert([arrival], at: .end)]))
        XCTAssertEqual(before.mode.tracking, .trackpad)
        driver.time = idle.at.seconds
        let stale = driver.handle(.timer(idle), input: .tracking(.trackpad))
        XCTAssertEqual(stale.mode.tracking, .trackpad)
        XCTAssertEqual(stale.offsetPx, before.offsetPx)
        let end = driver.handle(.inputEnded(.trackpad))
        XCTAssertNil(end.mode.tracking)
        XCTAssertEqual(end.offsetPx, before.offsetPx + arrival.heightPx)
    }

    func testReflowAppliesRepeatedUpdatesInOrderAcrossMissingKeysAndRenames() {
        let window = rows(400), driver = Driver(lines: lines, rows: window)
        let middle = window[200].key, replacement = RowKey(910)
        driver.apply(PositionTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(middle), animated: false)))]))
        let before = driver.offset
        var changes = [RowOp](), expected = window
        for index in window.indices.reversed() {
            let height: Px = index.isMultiple(of: 3) ? 0 : window[index].heightPx + 64
            changes.append(.update(window[index].key, heightPx: height, location: .start, byUser: false))
            expected[index].heightPx = height
        }
        changes += [.rename(middle, to: replacement), .update(middle, heightPx: 0, location: .start, byUser: true),
                    .update(replacement, heightPx: 940, location: .end, byUser: false), .update(replacement, heightPx: 980, location: .start, byUser: false)]
        expected[200].key = replacement; expected[200].heightPx = 980
        let decision = driver.apply(PositionTransaction(ops: changes, cause: .width))
        let shift = expected.prefix(200).reduce(Px(0)) { $0 + $1.heightPx } - window.prefix(200).reduce(Px(0)) { $0 + $1.heightPx }
        XCTAssertEqual(decision.offsetPx, before + shift + 104)
        XCTAssertNil(driver.engine.topPx(of: middle))
        _ = assertRowLayout(expected, in: driver.engine)
    }

    func testDeletingRunsMatchesIndividualDeletionsInTheSameTransaction() {
        let window = rows(400), middle = window[200].key
        func run(_ operations: [RowOp], animated: Bool) -> (Decision, Driver) {
            let driver = Driver(lines: lines, rows: window)
            driver.apply(PositionTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(middle), animated: animated, highlight: HighlightRequest(kind: .message))))]))
            return (driver.apply(PositionTransaction(ops: operations)), driver)
        }
        let cases: [[RowKey]] = [0..<80, 188..<214, 200..<400, 350..<400, 0..<400].map { window[$0].map(\.key) }
            + [[210, 211, 209, 209, 900, 199, 200, 201, 214, 1, 2, 0].map { RowKey(Int64($0)) }]
        for keys in cases {
            for animated in [false, true] {
                let (ref, old) = run(keys.map { .delete([$0]) }, animated: animated)
                let (res, new) = run([.delete(keys)], animated: animated)
                XCTAssertEqual(res.offsetPx, ref.offsetPx); XCTAssertEqual(res.anchor, ref.anchor)
                XCTAssertEqual(res.mode, ref.mode); XCTAssertEqual(res.navigation, ref.navigation)
                XCTAssertEqual(res.highlights, ref.highlights); XCTAssertEqual(res.cancelledTimers, ref.cancelledTimers)
                XCTAssertEqual(res.holdRelease, ref.holdRelease); XCTAssertEqual(new.engine.rowCount, old.engine.rowCount)
                XCTAssertEqual(new.engine.geometry.totalPx, old.engine.geometry.totalPx)
            }
        }
    }

    func testWindowReplacementAndRunDeleteClearDisplacedHighlights() {
        let window = rows(80)
        for keepLive in [false, true] {
            let driver = Driver(lines: lines, rows: window)
            let lost = driver.highlight(window[20].key), kept = driver.highlight(window[40].key), live = driver.highlight(window[60].key)
            let result = driver.apply(PositionTransaction(ops: [.replaceWindow(Array(window[30..<(keepLive ? 70 : 50)]))]))
            XCTAssertEqual(result.highlights.count, keepLive ? 1 : 2)
            XCTAssertTrue(result.highlights.contains(.clear(key: window[20].key, id: lost)))
            XCTAssertTrue(result.cancelledTimers.contains(.highlightFadeEnd(lost)))
            XCTAssertEqual(result.cancelledTimers.contains(.highlightEnd(live)), !keepLive)
            XCTAssertFalse(result.cancelledTimers.contains(.highlightFadeEnd(kept)))
            driver.apply(PositionTransaction(ops: [.replaceWindow(window)]))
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
            let decision = driver.apply(PositionTransaction(ops: [.delete(keys)]))
            XCTAssertEqual(decision.highlights, [.clear(key: keys[1], id: reverse ? live : fading), .clear(key: keys[4], id: reverse ? fading : live)])
            let cancelled: [TimerKind] = [.highlightFadeEnd(fading), .highlightEnd(live)]
            XCTAssertEqual(decision.cancelledTimers, reverse ? Array(cancelled.reversed()) : cancelled)
            XCTAssertEqual(driver.engine.geometry.index(of: window[35].key), 29)
        }
    }

    func testLoadingOverlappingPagesKeepsTheReadingPosition() {
        let history = rows(1_000)
        for overlap in [0, 20] {
            let driver = Driver(lines: lines, rows: Array(history.suffix(200)))
            let target = history[900].key
            let before = driver.apply(PositionTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(target), animated: false)))]))
            let screenY = driver.engine.topPx(of: target)! - before.offsetPx
            for index in stride(from: 700, through: 0, by: -100) {
                let page = Array(history[index..<(index + 100 + overlap)])
                let result = driver.apply(PositionTransaction(ops: [.insert(page, at: .start)], cause: .pageOlder))
                XCTAssertEqual(driver.engine.rowCount, history.count - index)
                XCTAssertEqual(driver.engine.topPx(of: target)! - result.offsetPx, screenY)
                XCTAssertEqual(driver.engine.geometry.index(of: history[index].key), 0)
            }
        }
    }
}
