import NewsRules
import XCTest

final class NewsFeedRulesTests: XCTestCase {
    private struct Entry: Equatable {
        let id: Int
        var text = 0
    }

    func testFeedChangesBridgeAppliesMoveAndUpdate() {
        let left = [Entry(id: 0), Entry(id: 1), Entry(id: 2)]
        let result = newsChanges(left: left, right: [left[2], left[0], Entry(id: 1, text: 1)], scroll: .keep, preservesPrepends: true) { .album(peer: 0, key: Int64($0.id)) }
        XCTAssertEqual(result.diff.deleted, [2])
        XCTAssertEqual(result.diff.inserted.map(\.0), [0])
        XCTAssertEqual(result.diff.updated.map(\.0), [2])
        XCTAssertEqual(result.diff.updated.map(\.1), [Entry(id: 1, text: 1)])
        guard case .saveVisible = result.scroll else { return XCTFail("expected saveVisible") }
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
