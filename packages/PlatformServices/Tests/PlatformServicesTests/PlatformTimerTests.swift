import Dispatch
import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class PlatformTimerTests: XCTestCase {
    func testARunLoopTimerWaitsForItsDelay() {
        for repeats in [false, true] {
            let start = Date(), first = expectation(description: "first call")
            let timer = PlatformTimer.runLoop(after: 0.2, repeats: repeats) { timer in
                XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.19)
                timer.invalidate()
                first.fulfill()
            }
            XCTAssertGreaterThanOrEqual(timer.fireDate, start.addingTimeInterval(0.2))
            RunLoop.main.add(timer, forMode: .common)
            wait(for: [first], timeout: 5)
        }
    }

    private let queue = DispatchQueue(label: "test.timer", qos: .userInteractive)

    private func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    private func late(_ delay: TimeInterval, times count: Int) -> [TimeInterval] {
        let timer = PlatformTimer(queue: queue), rang = DispatchSemaphore(value: 0), log = Locked<[TimeInterval]>([])
        timer.onFire = {
            log.add(PlatformClock.now)
            rang.signal()
        }
        return (0 ..< count).map { index in
            let start = PlatformClock.now
            timer.schedule(after: delay)
            XCTAssertEqual(rang.wait(timeout: .now() + 5), .success)
            return log.value[index] - start - delay
        }.sorted()
    }

    func testShortWaitsEndOnTimeAndNeverEarly() {
        for delay in [0.001, 0.004, 0.0125] {
            let late = late(delay, times: 30)
            XCTAssertGreaterThanOrEqual(late[0], -0.000_001)
            XCTAssertLessThan(late[late.count / 2], 0.003, "after \(delay)")
        }
    }

    func testRepeatsKeepTheirPace() throws {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([]), start = PlatformClock.now
        timer.onFire = { log.add(PlatformClock.now) }
        timer.schedule(after: 0.01, repeating: 0.01)
        wait(0.6)
        timer.stop()
        let times = log.value
        XCTAssertGreaterThan(times.count, 40)
        XCTAssertLessThanOrEqual(times.count, 65)
        let off = times.map { ($0 - start - 0.01).truncatingRemainder(dividingBy: 0.01) }.sorted()
        XCTAssertLessThan(try XCTUnwrap(off.dropFirst(off.count / 2).first), 0.004)
    }

    func testRepeatsMissedByABusyQueueComeAsOne() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([])
        timer.onFire = { log.add(PlatformClock.now) }
        queue.sync {
            timer.schedule(after: 0.02, repeating: 0.02)
            wait(0.21)
        }
        wait(0.01)
        XCTAssertLessThanOrEqual(log.value.count, 2)
        wait(0.1)
        XCTAssertGreaterThanOrEqual(log.value.count, 3)
        timer.stop()
    }

    func testTheLastScheduleCounts() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([]), start = PlatformClock.now
        timer.onFire = { log.add(PlatformClock.now) }
        timer.schedule(after: 0.02)
        timer.schedule(after: 0.02, repeating: 0.01)
        timer.schedule(after: 0.12)
        wait(0.08)
        XCTAssertEqual(log.value, [])
        wait(0.2)
        XCTAssertEqual(log.value.count, 1)
        XCTAssertGreaterThanOrEqual(log.value[0] - start, 0.119)
        timer.schedule(after: 5)
        timer.schedule(after: 0.01)
        wait(0.1)
        XCTAssertEqual(log.value.count, 2)
    }

    func testStopsAndStartsAgain() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([])
        timer.stop()
        timer.onFire = { log.add(PlatformClock.now) }
        timer.schedule(after: 0.03)
        timer.stop()
        wait(0.1)
        XCTAssertEqual(log.value, [])
        timer.schedule(after: 0.01, repeating: 0.01)
        wait(0.1)
        queue.sync { timer.stop() }
        let count = log.value.count
        XCTAssertGreaterThan(count, 2)
        wait(0.06)
        XCTAssertEqual(log.value.count, count)
        timer.schedule(after: 0.01)
        wait(0.1)
        XCTAssertEqual(log.value.count, count + 1)
    }

    func testStoppedOnABusyQueueItDoesNotFireLater() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([])
        timer.onFire = { log.add(PlatformClock.now) }
        queue.sync {
            timer.schedule(after: 0.01)
            wait(0.05)
            timer.stop()
        }
        wait(0.05)
        XCTAssertEqual(log.value, [])
    }

    func testSetAgainOnABusyQueueItWaitsTheNewTime() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([])
        timer.onFire = { log.add(PlatformClock.now) }
        let start: TimeInterval = queue.sync {
            timer.schedule(after: 0.01)
            wait(0.05)
            timer.schedule(after: 0.1)
            return PlatformClock.now
        }
        wait(0.2)
        XCTAssertEqual(log.value.count, 1)
        XCTAssertGreaterThanOrEqual(log.value.first ?? 0, start + 0.099)
    }

    func testRunsOnItsQueueAndMaySetItselfAgain() {
        let queue = queue, timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([]), done = expectation(description: "Ten times")
        timer.onFire = { [weak timer] in
            dispatchPrecondition(condition: .onQueue(queue))
            log.add(PlatformClock.now)
            if log.value.count == 10 { done.fulfill() } else { timer?.schedule(after: 0.002) }
        }
        timer.schedule(after: 0)
        wait(for: [done], timeout: 5)
    }

    func testTakesAnyDelay() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([])
        timer.onFire = { log.add(PlatformClock.now) }
        for delay in [-1, -.infinity, .nan, 0] as [TimeInterval] {
            let count = log.value.count
            timer.schedule(after: delay)
            wait(0.05)
            XCTAssertEqual(log.value.count, count + 1, "\(delay)")
        }
        let count = log.value.count
        for delay in [.infinity, .greatestFiniteMagnitude, 1e12] as [TimeInterval] {
            timer.schedule(after: delay, repeating: delay)
            wait(0.02)
        }
        XCTAssertEqual(log.value.count, count)
        timer.schedule(after: 0, repeating: 0)
        wait(0.1)
        timer.stop()
        XCTAssertGreaterThan(log.value.count, count + 5)
        XCTAssertLessThan(log.value.count, count + 160)
    }

    func testOnMainFiresOnceUntilItIsCancelledOrDropped() {
        var fired: [String] = []
        let kept = PlatformTimer.onMain(after: 0.01) {
            XCTAssertTrue(Thread.isMainThread)
            fired.append("kept")
        }
        let cancelled = PlatformTimer.onMain(after: 0.01) { fired.append("cancelled") }
        cancelled.cancel()
        _ = PlatformTimer.onMain(after: 0.01) { fired.append("dropped") }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        XCTAssertEqual(fired, ["kept"])
        kept.cancel()
    }

    func testDroppedWhileFiringItGoesSilentAndFreesItsAction() {
        final class Owner { var calls = 0 }
        for round in 0 ..< 300 {
            weak var kept: Owner?
            autoreleasepool {
                let owner = Owner()
                kept = owner
                var timer: PlatformTimer? = PlatformTimer(queue: queue)
                timer?.onFire = { owner.calls += 1 }
                timer?.schedule(after: 0, repeating: 0.001)
                if round % 3 == 0 { wait(0.001) }
                if round % 3 == 1 { queue.sync {} }
                timer = nil
            }
            queue.sync {}
            XCTAssertNil(kept)
        }
    }

    func testManyThreadsSetAndStopOneTimer() {
        let timer = PlatformTimer(queue: queue), log = Locked<[TimeInterval]>([])
        timer.onFire = { log.add(PlatformClock.now) }
        DispatchQueue.concurrentPerform(iterations: 8) { thread in
            for turn in 0 ..< 500 {
                switch (thread + turn) % 3 {
                case 0: timer.schedule(after: 0.0001)
                case 1: timer.schedule(after: 0, repeating: 0.001)
                default: timer.stop()
                }
            }
        }
        queue.sync { timer.stop() }
        let count = log.value.count
        wait(0.05)
        XCTAssertEqual(log.value.count, count)
        timer.schedule(after: 0.01)
        wait(0.1)
        XCTAssertEqual(log.value.count, count + 1)
    }
}
