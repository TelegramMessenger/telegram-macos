import Dispatch
import XCTest
@testable import LottieFrameStorage

final class LottieFrameBufferPoolTests: XCTestCase {
    func testPoolHandsOutExactSizesAndIgnoresMismatchedReturns() throws {
        let pool = LottieFrameBufferPool(byteLimit: 64 * 1024, idleTrim: 10)
        let buffer = try XCTUnwrap(pool.take(1000))
        XCTAssertEqual(buffer.count, 1000)
        XCTAssertEqual(try XCTUnwrap(pool.take(0)).count, 1)
        pool.give([UInt8](repeating: 0, count: 999), size: 1000)
        XCTAssertEqual(pool.pooled, 0)
        pool.give(buffer, size: 1000)
        XCTAssertEqual(pool.pooled, 1000)
        XCTAssertEqual(try XCTUnwrap(pool.take(1000)).count, 1000)
        XCTAssertEqual(pool.pooled, 0)
        pool.give([UInt8](repeating: 0, count: 128 * 1024), size: 128 * 1024)
        XCTAssertEqual(pool.pooled, 0)
    }

    func testIdleTimerFollowsLatestAcceptedReturn() throws {
        let start = DispatchTime(uptimeNanoseconds: 1_000_000_000)
        var time = start
        var scheduled: [(DispatchTime, DispatchWorkItem)] = []
        let pool = LottieFrameBufferPool(byteLimit: 4, idleTrim: 1, now: { time }, schedule: { scheduled.append(($0, $1)) })
        pool.give([1, 2], size: 2)
        time = start + .milliseconds(500)
        pool.give([3, 4], size: 2)
        XCTAssertEqual(scheduled.map { $0.0 }, [start + .seconds(1)])
        time = start + .seconds(1)
        try XCTUnwrap(scheduled.first).1.perform()
        XCTAssertEqual(pool.pooled, 4)
        XCTAssertEqual(scheduled.map { $0.0 }, [time, start + .milliseconds(1500)])
        XCTAssertEqual(pool.take(2), [3, 4])
        pool.give([0, 0, 0], size: 3)
        time = start + .milliseconds(1500)
        try XCTUnwrap(scheduled.last).1.perform()
        XCTAssertEqual(pool.pooled, 0)
        XCTAssertEqual(pool.take(2), [0, 0])
        pool.give([5], size: 1)
        XCTAssertEqual(scheduled.count, 3)
    }

    func testConcurrentReturnsRespectBudgetAndDrainOnce() {
        let pool = LottieFrameBufferPool(byteLimit: 64, idleTrim: 60)
        DispatchQueue.concurrentPerform(iterations: 128) { _ in
            pool.give([1], size: 1)
        }
        XCTAssertEqual(pool.pooled, 64)
        XCTAssertEqual((0..<64).compactMap { _ in pool.take(1)?.first }, Array(repeating: 1, count: 64))
        XCTAssertEqual(pool.take(1), [0])
        XCTAssertEqual(pool.pooled, 0)
    }
}
