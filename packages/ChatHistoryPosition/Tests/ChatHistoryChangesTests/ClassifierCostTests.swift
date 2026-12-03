import XCTest
import ChatHistoryChanges

final class ClassifierCostTests: XCTestCase {
    private func median(_ samples: [Double]) -> Double {
        let sorted = samples.sorted()
        return sorted[sorted.count / 2]
    }

    func testTenThousandRowsClassifyInLinearTime() {
        let rows = 10_000
        let previous = history(20_000, count: rows)
        var next = [incoming(20_001), outgoing(90_000, .sending)] + previous
        next.removeAll { $0.id == 19_500 || $0.id == 15_000 }
        next[100] = incoming(next[100].id, height: 80, content: 1)
        next[4_000] = incoming(next[4_000].id, attributes: 2)
        let visible = Set(previous[0 ..< 20].map(\.id))
        let viewport = HistoryChangeViewport(visible: visible, following: true)
        var samples: [Double] = []
        var changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
        for _ in 0 ..< 9 {
            let start = CFAbsoluteTimeGetCurrent()
            changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        XCTAssertEqual(changes.arrivals, [90_000, 20_001])
        XCTAssertTrue(changes.events.contains(.deleted([19_500, 15_000], .above)))
        XCTAssertTrue(changes.events.contains(.edited(next[100].id, .above)))
        let tenThousand = median(samples)

        let small = Array(previous.prefix(1_000))
        let smallNext = [incoming(20_001)] + small
        var smallSamples: [Double] = []
        for _ in 0 ..< 9 {
            let start = CFAbsoluteTimeGetCurrent()
            _ = HistoryChangeClassifier.classify(previous: small, next: smallNext, viewport: viewport)
            smallSamples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        let thousand = median(smallSamples)
        print("historyChanges classify rows=10000 medianMs=\(String(format: "%.3f", tenThousand)) rows=1000 medianMs=\(String(format: "%.3f", thousand))")
        XCTAssertLessThan(tenThousand, max(thousand, 0.05) * 30, "10k rows should cost about ten times 1k rows")
        XCTAssertLessThan(tenThousand, 250)
    }

    func testAPlanForTenThousandRowsStaysCheap() {
        let previous = history(20_000, count: 10_000)
        let next = [incoming(20_001)] + previous.filter { $0.id != 19_990 }
        let visible = Set(previous[0 ..< 20].map(\.id))
        let viewport = HistoryChangeViewport(visible: visible, following: true)
        let changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
        let context = HistoryMotionContext<Int>(engineFollows: true, visibleAfter: { visible.contains($0) || $0 == 20_001 }, height: { _ in 40 })
        let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context)
        XCTAssertTrue(plan.follows)
        XCTAssertEqual(plan.exit, [19_990])
    }
}
