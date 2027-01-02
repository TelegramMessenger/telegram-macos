import XCTest
import ChatHistoryPosition

final class WindowTests: XCTestCase {
    private let lines: Lines = {
        let scale = PixelScale(factor: 2)
        return Lines(viewportPx: scale.px(800), topPx: scale.px(60), bottomPx: scale.px(720), restGapPx: scale.px(20), topClearancePx: scale.px(40), scale: scale)
    }()

    private func row(_ key: Int64, height: Px = 80, location: ChangeLocation = .end) -> RowSpec {
        RowSpec(key: RowKey(key), heightPx: height, order: HistoryOrder(major: key), location: location)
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
}
