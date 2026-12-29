import XCTest
import LocalAnimationsCore

final class RemoteAnimationsDownloadQueueTests: XCTestCase {
    func testAnAnimationSomebodyWaitsForGoesFirst() {
        var queue = RemoteAnimationsDownloadQueue()
        queue.request(["a", "b", "c"], urgent: false)
        queue.request(["c", "a", "c"], urgent: true)
        XCTAssertEqual(queue.pending, ["c", "a", "b"])
        queue.request(["d"], urgent: true)
        XCTAssertEqual(queue.pending, ["d", "c", "a", "b"])
        XCTAssertEqual(queue.nextIndex(at: 0), 0)
    }

    func testARepeatedPrefetchAddsOnlyWhatIsMissing() {
        var queue = RemoteAnimationsDownloadQueue()
        queue.request(["b"], urgent: true)
        queue.request(["a", "b", "c", "a"], urgent: false)
        queue.request(["a", "b", "c"], urgent: false)
        XCTAssertEqual(queue.pending, ["b", "a", "c"])
    }

    func testAStartedDownloadLeavesTheQueueAndAFailedOneComesBackLast() {
        var queue = RemoteAnimationsDownloadQueue()
        queue.request(["a", "b"], urgent: false)
        XCTAssertEqual(queue.start(at: 0), "a")
        XCTAssertEqual(queue.pending, ["b"])
        queue.fail(["a"], at: 100)
        XCTAssertEqual(queue.pending, ["b", "a"])
        queue.fail(["b"], at: 100)
        XCTAssertEqual(queue.pending, ["b", "a"])
    }

    func testThePauseDoublesWithEveryFailureUpToTenMinutes() {
        var queue = RemoteAnimationsDownloadQueue()
        var now = 1000.0
        for pause in [15.0, 30, 60, 120, 240, 480, 600, 600] {
            queue.fail(["a"], at: now)
            XCTAssertEqual(queue.retryDelay(at: now), pause)
            XCTAssertNil(queue.nextIndex(at: now + pause - 0.5))
            XCTAssertEqual(queue.nextIndex(at: now + pause), 0)
            now += pause
        }
    }

    func testAFailedAnimationDoesNotHoldBackTheOthers() {
        var queue = RemoteAnimationsDownloadQueue()
        queue.request(["a", "b"], urgent: false)
        queue.fail(["a"], at: 0)
        XCTAssertEqual(queue.nextIndex(at: 1), 1)
        XCTAssertEqual(queue.nextIndex(at: 15), 0)
    }

    func testTheRetryWaitsForTheEarliestPauseAndAtLeastOneSecond() {
        var queue = RemoteAnimationsDownloadQueue()
        XCTAssertNil(queue.retryDelay(at: 0))
        queue.request(["c"], urgent: false)
        XCTAssertNil(queue.retryDelay(at: 0))
        queue.fail(["a"], at: 0)
        queue.fail(["b"], at: 10)
        XCTAssertEqual(queue.retryDelay(at: 10), 5)
        XCTAssertEqual(queue.retryDelay(at: 14.5), 1)
        XCTAssertEqual(queue.retryDelay(at: 100), 1)
    }

    func testSuccessAndANewConnectionEndThePauses() {
        var queue = RemoteAnimationsDownloadQueue()
        queue.fail(["a"], at: 0)
        queue.fail(["a"], at: 0)
        queue.succeed("a")
        queue.fail(["a"], at: 0)
        XCTAssertEqual(queue.retryDelay(at: 0), 15)
        queue.forgetFailures()
        XCTAssertEqual(queue.nextIndex(at: 0), 0)
        XCTAssertNil(queue.retryDelay(at: 0))
    }

    func testAnimationsThatArrivedAreTakenOutInOrder() {
        var queue = RemoteAnimationsDownloadQueue()
        queue.request(["a", "b", "c", "d"], urgent: false)
        XCTAssertEqual(queue.takeAll(where: { ["d", "b"].contains($0) }), ["b", "d"])
        XCTAssertEqual(queue.pending, ["a", "c"])
        XCTAssertEqual(queue.takeAll(where: { _ in false }), [])
    }
}
