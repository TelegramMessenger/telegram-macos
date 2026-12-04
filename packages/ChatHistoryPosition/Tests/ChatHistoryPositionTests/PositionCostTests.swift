import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class PositionCostTests: XCTestCase {
    private let lines = Viewport().lines

    private func rows(_ count: Int) -> [RowSpec] {
        (0..<count).map { i in
            RowSpec(key: RowKey(Int64(i)), heightPx: Px(60 + (i * 37) % 400), order: HistoryOrder(major: Int64(i)))
        }
    }

    private final class Driver {
        let engine: PositionEngine
        var time = 1000.0
        var offset: Px = 0

        init(lines: Lines, rows: [RowSpec]) {
            engine = PositionEngine(lines: lines, expectedRows: rows.count)
            let decision = engine.apply(PositionTransaction(ops: [.replaceWindow(rows)], window: .whole, lines: lines,
                                                            intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .newest)))],
                                                            cause: .opening),
                                        snapshot: snapshot())
            offset = decision.offsetPx
        }

        func snapshot(input: InputPhase = .idle) -> Snapshot {
            time += 1.0 / 120
            return Snapshot(time: PositionTime(seconds: time), frame: 0, modelOffsetPx: offset, presentedOffsetPx: offset, top: nil, input: input,
                            overscrollPx: 0, isVisible: true)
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

    private func workload(_ driver: Driver, count n: Int, record: (String) -> Void) {
        let middle = Int64(n / 2)
        driver.apply(PositionTransaction(ops: [.insert([RowSpec(key: RowKey(10_000_001), heightPx: 120, order: HistoryOrder(major: Int64(n) + 1), isArrival: true)], at: .end)]))
        record("arrival while pinned")
        driver.apply(PositionTransaction(ops: [.update(RowKey(Int64(n - 3)), heightPx: 500, location: .end, byUser: false)]))
        record("growth while pinned")
        driver.apply(PositionTransaction(intents: [Intent(id: driver.engine.mintIntentId(),
                                                          kind: .jump(Jump(target: .loaded(RowKey(middle)), animated: false, highlight: HighlightRequest(kind: .message))))]))
        record("instant jump")
        driver.apply(PositionTransaction(ops: [.update(RowKey(middle - 2), heightPx: 300, location: .end, byUser: false),
                                               .update(RowKey(middle + 3), heightPx: 90, location: .start, byUser: false)]))
        record("updates around the hold")
        driver.apply(PositionTransaction(ops: [.delete([RowKey(middle + 1)])]))
        record("delete below the hold")
        driver.handle(.inputStep(.wheel, settleAfter: 0.1), input: .tracking(.wheel))
        record("input step")
        driver.offset -= 48
        driver.handle(.frame, input: .tracking(.wheel))
        record("input frame")
        driver.apply(PositionTransaction(ops: [.insert([RowSpec(key: RowKey(10_000_002), heightPx: 80, order: HistoryOrder(major: middle, minor: 1))],
                                                       at: .after(RowKey(middle - 5)))]))
        record("insert while tracking")
        driver.handle(.inputEnded(.wheel))
        record("input ended")
        driver.apply(PositionTransaction(ops: [.rename(RowKey(middle), to: RowKey(10_000_003))]))
        record("rename")
        driver.apply(PositionTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .jump(Jump(target: .loaded(RowKey(middle - 40)))))]))
        record("animated jump start")
        driver.apply(PositionTransaction(ops: [.update(RowKey(middle - 38), heightPx: 200, location: .whole, byUser: false)]))
        record("re-aim")
        driver.apply(PositionTransaction(intents: [Intent(id: driver.engine.mintIntentId(), kind: .toNewest(ToNewest(animated: false, reason: .other)))]))
        record("to newest")
    }

    func testNodeVisitsPerInputStayLogarithmicOnATenThousandRowWindow() {
        let n = 10_000
        let driver = Driver(lines: lines, rows: rows(n))
        driver.engine.resetCounters()
        let bound = Int(40 * log2(Double(n)))
        var worst = (name: "", visits: 0)
        workload(driver, count: n) { name in
            let visits = driver.engine.counters.lastInputNodeVisits
            XCTAssertLessThan(visits, bound, "\(name) visited \(visits) nodes")
            if visits > worst.visits { worst = (name, visits) }
        }
        XCTAssertEqual(driver.engine.counters.storageCopies, 0)
        XCTAssertEqual(driver.engine.counters.fullWalks, 0)
        print("POSITION-COST: n \(n), bound \(bound), worst \(worst.name) \(worst.visits) visits")
    }

    func testTransactionCostIsIndependentOfRowCount() {
        var maxima: [Int] = []
        for n in [1_000, 10_000, 50_000] {
            let driver = Driver(lines: lines, rows: rows(n))
            driver.engine.resetCounters()
            var worst = 0
            workload(driver, count: n) { _ in worst = max(worst, driver.engine.counters.lastInputNodeVisits) }
            maxima.append(worst)
            XCTAssertEqual(driver.engine.counters.storageCopies, 0)
        }
        XCTAssertLessThan(Double(maxima[2]), Double(maxima[0]) * 3, "visits grew faster than log n: \(maxima)")
    }
}
