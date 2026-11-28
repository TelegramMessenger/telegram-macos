import XCTest
@testable import DocumentServer
import DocumentXPC

final class DocumentWatchdogTests: XCTestCase {
    func testBudgetMarksOnlyActiveRequestAndExpiresOnce() {
        var time: TimeInterval = 0
        var terminations = 0
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = DocumentWatchdog(limit: 0.2, clock: { time }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            XCTAssertEqual(marker.pointee, DocumentLimits.boardSlotBusy)
            time = 0.199
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            time = 0.2
            watchdog.check()
            XCTAssertEqual(terminations, 1)
            XCTAssertEqual(marker.pointee, DocumentLimits.boardSlotCulprit)
            watchdog.check()
            XCTAssertEqual(terminations, 1)
        }
        XCTAssertEqual(marker.pointee, DocumentLimits.boardSlotCulprit)
        time = 10
        watchdog.check()
        XCTAssertEqual(terminations, 1)
    }

    func testSuccessfulRequestClearsBoardAndCannotExpireNextRequest() {
        var time: TimeInterval = 0
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = DocumentWatchdog(limit: 0.2, clock: { time }, terminate: { XCTFail("unexpected expiration") })
        watchdog.guarded(marker: marker) { time = 0.1 }
        XCTAssertEqual(marker.pointee, 0)
        time = 0.25
        watchdog.guarded(marker: marker) {
            watchdog.check()
            time = 0.4
            watchdog.check()
        }
        XCTAssertEqual(marker.pointee, 0)
    }

    func testIndependentWatchdogFiresWhileParserIsBlocked() {
        let expired = expectation(description: "watchdog runs independently")
        let done = DispatchSemaphore(value: 0)
        let watchdog = DocumentWatchdog(limit: 0.05, terminate: { expired.fulfill(); done.signal() })
        DispatchQueue.global().async {
            watchdog.guarded(marker: nil) { XCTAssertEqual(done.wait(timeout: .now() + 1), .success) }
        }
        wait(for: [expired], timeout: 1)
    }

    func testIdleWatchdogDoesNotPoll() {
        let lock = NSLock()
        var reads = 0
        let watchdog = DocumentWatchdog(limit: 0.01, clock: {
            lock.lock()
            reads += 1
            lock.unlock()
            return ProcessInfo.processInfo.systemUptime
        }, terminate: { XCTFail("idle watchdog fired") })
        watchdog.start()
        let quiet = expectation(description: "idle interval")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { quiet.fulfill() }
        wait(for: [quiet], timeout: 1)
        lock.lock()
        XCTAssertEqual(reads, 0)
        lock.unlock()
    }
}
