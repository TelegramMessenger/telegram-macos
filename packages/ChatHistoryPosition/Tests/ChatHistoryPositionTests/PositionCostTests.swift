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

        func snapshot() -> Snapshot {
            time += 1.0 / 120
            return Snapshot.testSnapshot(time: time, offset: offset)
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
                _ = driver.engine.apply([.delete(members), .insert([merged], at: first)], snapshot: driver.snapshot())
                var expected = original.filter { !members.contains($0.key) }
                expected.insert(merged, at: 21)
                assertRowLayout(expected, in: driver.engine)
                for key in members where key != survivor { XCTAssertNil(driver.engine.topPx(of: key)) }
            }
        }
    }

    func testSparseRunDeletionMatchesTheWindow() {
        let window = rows(400), middle = window[200].key
        func run(_ rows: PositionRows, animated: Bool, retry: (() -> [RowSpec])? = nil) -> (Decision, Driver) {
            let driver = Driver(lines: lines, rows: window)
            _ = driver.engine.apply(PositionTransaction(rows: .window(window), intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(middle), animated: animated, highlight: HighlightRequest(kind: .message))))], allowArrivals: false), snapshot: driver.snapshot())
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
}
