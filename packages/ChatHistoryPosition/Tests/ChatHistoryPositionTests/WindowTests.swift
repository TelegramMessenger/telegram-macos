import XCTest
import ChatHistoryPosition

final class WindowTests: XCTestCase {
    private let lines = Viewport().lines

    private func row(_ key: Int64, height: Px = 80, location: ChangeLocation = .end) -> RowSpec {
        RowSpec(key: RowKey(key), heightPx: height, order: HistoryOrder(major: key), location: location)
    }

    func testSparseEditsAndUnsortedRunsAgreeWithTheWindow() {
        let engine = PositionEngine(lines: lines)
        let opening = engine.openFixture([row(1), row(2), row(4), row(6)])
        let changes = PositionRows.changes(count: 6, removed: [RowKey(2)],
            inserted: [(5, row(7)), (2, row(3)), (0, row(0))],
            updated: [(RowKey(4), 170, .at(20)), (RowKey(6), 40, .reflow)])
        let result = engine.apply(PositionTransaction(rows: changes), snapshot: .testSnapshot(offset: opening.offsetPx)) {
            XCTFail("A valid sparse change requested the whole window")
            return []
        }
        XCTAssertEqual(result.removedKeys, [RowKey(2)])
        XCTAssertNil(engine.topPx(of: RowKey(2)))
        XCTAssertEqual(engine.rows.map { $0.key.raw }, [0, 1, 3, 4, 6, 7])
        XCTAssertEqual(engine.rows.map { $0.heightPx }, [80, 80, 80, 170, 40, 80])
        let rows = [row(0), row(1), row(3), row(4, height: 170), row(6, height: 40), row(7)]
        let same = engine.apply(PositionTransaction(rows: .window(rows)), snapshot: .testSnapshot(offset: result.offsetPx))
        XCTAssertEqual(result.offsetPx, same.offsetPx)
        XCTAssertTrue(same.removedKeys.isEmpty)
        XCTAssertFalse(same.changesGeometry)
    }

    func testStaleChangesRetryOnceBeforeApplyingTheOpeningIntent() {
        let invalid: [PositionRows] = [
            .changes(count: 2, removed: [RowKey(1)], inserted: [(3, row(3))], updated: []),
            .changes(count: 2, removed: [RowKey(1)], inserted: [(-1, row(3))], updated: []),
            .changes(count: -1, removed: [], inserted: [], updated: []),
            .changes(count: 2, removed: [RowKey(1)], inserted: [(1, row(3))], updated: [(RowKey(1), 300, .end)])
        ]
        for stale in invalid {
            let engine = PositionEngine(lines: lines)
            let first = engine.openFixture([row(1), row(2)])
            let intent = Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .oldest)))
            var calls = 0
            let result = engine.apply(PositionTransaction(rows: stale, intents: [intent]), snapshot: .testSnapshot()) {
                calls += 1
                return [self.row(2), self.row(3)]
            }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(result.sequence, first.sequence + 1)
            XCTAssertEqual(result.appliedIntents, [intent.id])
            XCTAssertEqual(result.removedKeys, [RowKey(1)])
            XCTAssertEqual(engine.rows.map { $0.key.raw }, [2, 3])
        }
    }

    func testReplacementReturnsEveryForgottenKeyThroughOverflow() {
        let engine = PositionEngine(lines: lines)
        let initial = (1...500).map { row(Int64($0)) }
        _ = engine.openFixture(initial)
        let next = [row(700), row(600), row(800)]
        let result = engine.apply(PositionTransaction(rows: .window(next)), snapshot: .testSnapshot())
        XCTAssertEqual(result.removedKeys, initial.map { $0.key })
        XCTAssertEqual(engine.rows.map { $0.key }, next.map { $0.key })
        XCTAssertTrue(engine.handle(.inputBegan(.trackpad), snapshot: .testSnapshot()).removedKeys.isEmpty)
    }

    func testReorderedRowsMissingIndicesAndScaleChanges() {
        let engine = PositionEngine(lines: lines)
        let synthetic = RowSpec(key: RowKey(2), heightPx: 15, order: nil)
        _ = engine.openFixture([row(1), synthetic, row(3)])
        XCTAssertEqual(engine.rows[1].order, HistoryOrder(major: 1, minor: 1))
        var taller = lines
        taller.scale = PixelScale(factor: 4)
        let rows = [row(3, height: 160), synthetic, row(1, height: 200, location: .at(-10))]
        let result = engine.apply(PositionTransaction(rows: .window(rows), lines: taller, animated: false), snapshot: .testSnapshot())
        XCTAssertTrue(result.removedKeys.isEmpty)
        XCTAssertEqual(engine.lines, taller)
        XCTAssertEqual(engine.rows.map { $0.key.raw }, [3, 2, 1])
        XCTAssertEqual(engine.rows.map { $0.heightPx }, [160, 15, 200])
        XCTAssertEqual(engine.rows[1].order, HistoryOrder(major: 3, minor: 1))
    }

    func testIgnoredDuplicateDoesNotMoveTheFocusedRowOnWindowReplacement() {
        let engine = PositionEngine(lines: lines)
        let heights: [Px] = [88, 124, 176, 240, 72, 400, 108, 600, 144, 280]
        var rows = (0..<300).map { i in
            RowSpec(key: RowKey(1000 + Int64(i)), heightPx: heights[i % 10], order: HistoryOrder(major: 1_700_000_000 + Int64(i) * 60))
        }
        let target = rows[150]
        let before = engine.openFixture(rows, at: .focus(target.key, nil), initialLines: lines)
        XCTAssertEqual(before.mode.anchor?.key, target.key)
        XCTAssertGreaterThan(before.mode.anchor?.pointPx ?? 0, 1)
        var duplicate = target
        duplicate.heightPx = 1
        rows.insert(duplicate, at: 151)
        let after = engine.apply(PositionTransaction(rows: .window(rows)), snapshot: .testSnapshot(offset: before.offsetPx))
        XCTAssertEqual(after.sequence, before.sequence + 1)
        XCTAssertEqual(engine.rowCount, rows.count - 1)
        XCTAssertEqual(engine.rows.first { $0.key == target.key }?.heightPx, target.heightPx)
        XCTAssertEqual(after.mode.anchor, before.mode.anchor)
        XCTAssertEqual(after.offsetPx, before.offsetPx)
        rows.remove(at: 151)
        rows[150].key = rows[100].key
        let changed = engine.apply(PositionTransaction(rows: .window(rows)), snapshot: .testSnapshot(offset: after.offsetPx))
        XCTAssertEqual(changed.mode.anchor?.key, rows[151].key)
        XCTAssertEqual(changed.removedKeys, [target.key])
        XCTAssertNil(engine.topPx(of: target.key))
    }

    func testLoadingKeepsRowsAndRevisedOrdersUntilAnIntentApplies() {
        let engine = PositionEngine(lines: lines)
        engine.openFixture([row(1), row(2)])
        var second = row(2)
        second.order = HistoryOrder(major: 99)
        _ = engine.apply(PositionTransaction(rows: .window([row(1), second])), snapshot: .testSnapshot())
        let ignored = engine.apply(PositionTransaction(rows: .window([]), cause: .loading), snapshot: .testSnapshot())
        XCTAssertTrue(ignored.removedKeys.isEmpty)
        XCTAssertEqual(engine.rows.map { $0.key.raw }, [1, 2])
        let third = RowSpec(key: RowKey(3), heightPx: 40, order: nil)
        let edit = PositionRows.changes(count: 3, removed: [], inserted: [(2, third)], updated: [])
        _ = engine.apply(PositionTransaction(rows: edit), snapshot: .testSnapshot())
        XCTAssertEqual(engine.rows.last?.order, HistoryOrder(major: 99, minor: 1))
        let intent = Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .newest)))
        let loaded = engine.apply(PositionTransaction(rows: .window([second]), intents: [intent], cause: .loading), snapshot: .testSnapshot())
        XCTAssertEqual(loaded.removedKeys, [RowKey(1), RowKey(3)])
        XCTAssertEqual(engine.rows.map { $0.key.raw }, [2])
    }

    func testPinFollowRequiresAVisibleArrivalAtTheNewestEdge() throws {
        for sparse in [false, true] {
            for (visible, allowed, newest) in [(true, true, true), (true, false, true), (false, true, true), (true, true, false)] {
                let engine = PositionEngine(lines: lines)
                let rows = (1...60).map { row(Int64($0), height: 100) }
                let first = engine.openFixture(rows)
                XCTAssertEqual(first.mode.kind, .pinned)
                let last = row(61, height: 100)
                let update = sparse ? PositionRows.changes(count: 61, removed: [], inserted: [(60, last)], updated: []) : .window(rows + [last])
                let edges = WindowEdges(containsOldest: true, containsNewest: newest)
                var snap = Snapshot.testSnapshot(time: 1000.02, offset: first.offsetPx)
                snap.isVisible = visible
                let result = engine.apply(PositionTransaction(rows: update, window: edges, allowArrivals: allowed), snapshot: snap)
                XCTAssertEqual(engine.rowCount, 61)
                if visible && allowed && newest {
                    let follow = try XCTUnwrap(result.pinFollow)
                    XCTAssertEqual(result.mode.kind, .pinned)
                    XCTAssertEqual(result.offsetPx, first.offsetPx + 100)
                    XCTAssertEqual(follow.fromOffsetPx, first.offsetPx)
                    XCTAssertEqual(follow.curve, .rows)
                    XCTAssertEqual(follow.held.rowTopScreenYPx, engine.topPx(of: follow.held.key).map { $0 - follow.fromOffsetPx })
                } else {
                    XCTAssertNil(result.pinFollow)
                }
            }
        }
    }
}
