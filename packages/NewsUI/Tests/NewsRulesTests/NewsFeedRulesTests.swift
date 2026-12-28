import Foundation
import NewsRules
import XCTest

final class NewsFeedRulesTests: XCTestCase {
    private struct Entry: Equatable {
        let id: Int
        var text = 0
    }

    private func applied(_ left: [Entry], _ right: [Entry]) -> (result: [Entry], diff: NewsStableDiff<Entry>) {
        let diff = newsChanges(left: left, right: right, scroll: .initial, preservesPrepends: false) { .album(peer: 0, key: Int64($0.id)) }.diff
        var result = left
        for index in diff.deleted.sorted(by: >) { result.remove(at: index) }
        for (index, entry) in diff.inserted { result.insert(entry, at: index) }
        for (index, entry) in diff.updated { result[index] = entry }
        return (result, diff)
    }

    func testTheDifferenceTurnsOneFeedIntoTheOther() {
        var seed: UInt64 = 7
        func random(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % limit
        }
        for _ in 0 ..< 500 {
            let left = (0 ..< 12).filter { _ in random(3) > 0 }.map { Entry(id: $0) }
            var right = (0 ..< 12).filter { _ in random(3) > 0 }.map { Entry(id: $0, text: random(2)) }
            for _ in 0 ..< random(4) where right.count > 1 { right.swapAt(random(right.count), random(right.count)) }
            XCTAssertEqual(applied(left, right).result, right)
        }
    }

    func testAMovedPostKeepsTheOthersInPlace() {
        let left = (0 ..< 5).map { Entry(id: $0) }
        let (_, diff) = applied(left, [left[4], left[0], left[1], left[2], left[3]])
        XCTAssertEqual(diff.deleted, [4])
        XCTAssertEqual(diff.inserted.map(\.0), [0])
        XCTAssertTrue(diff.updated.isEmpty)
    }

    func testThePartitionIndexIsTheFirstRowThatIsNotBefore() {
        let rows = [1, 3, 3, 8]
        XCTAssertEqual([0, 1, 3, 4, 9].map { limit in newsPartitionIndex(count: rows.count) { rows[$0] < limit } }, [0, 0, 1, 3, 4])
        XCTAssertEqual(newsPartitionIndex(count: 0) { _ in true }, 0)
    }

    func testOpeningByTimeAwayAndReturningFromAnotherScreen() {
        for (last, expected) in [(Optional(10000.0), NewsForYouOpening.keep), (9401, .keep), (9400, .offer), (6401, .offer),
                                 (6400, .replace), (10001, .replace), (nil, .replace)] {
            XCTAssertEqual(NewsForYouOpening.action(lastShown: last, now: 10000, returning: false), expected)
            XCTAssertEqual(NewsForYouOpening.action(lastShown: last, now: 10000, returning: true), expected == .replace ? .offer : expected)
        }
    }

    func testVotesAreSentOneAtATimeInOrder() {
        var queue = NewsPostVoteQueue<Int>()
        XCTAssertEqual(queue.cast(.like, messageId: 1)?.messageId, 1)
        XCTAssertNil(queue.cast(.dislike, messageId: 1))
        XCTAssertNil(queue.cast(.like, messageId: 2))
        let second = queue.finished()
        XCTAssertEqual(second?.messageId, 1)
        XCTAssertEqual(second?.vote, .dislike)
        XCTAssertEqual(queue.finished()?.messageId, 2)
        XCTAssertNil(queue.finished())
        XCTAssertEqual(queue.cast(.like, messageId: 3)?.messageId, 3)
    }

    func testOnlyFreshAppearancesStay() {
        XCTAssertEqual(NewsFeedbackTiming.pruned(["old": 1, "edge": 9.5, "new": 9.9], now: 10), ["new": 9.9])
    }

    func testATimerFiresOnceAtTheLastDeadlineAndNeverAfterCancel() {
        var fired = 0
        let timer = NewsDeadlineTimer { fired += 1 }
        let start = ProcessInfo.processInfo.systemUptime
        timer.extend(until: start + 0.05)
        timer.extend(until: start + 0.2)
        timer.extend(until: start + 0.1)
        while fired == 0, ProcessInfo.processInfo.systemUptime < start + 5 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 0.198)
        XCTAssertFalse(timer.isArmed)
        timer.schedule(after: 0.05)
        timer.cancel()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(fired, 1)
    }
}
