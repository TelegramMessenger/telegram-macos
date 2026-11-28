import XCTest
@testable import CodeHighlightServer
import CodeHighlightXPC

final class CodeHighlightWatchdogTests: XCTestCase {
    func testBudgetMarksOnlyActiveRequestAndExpiresOnce() {
        var time: TimeInterval = 0
        var terminations = 0
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = CodeHighlightWatchdog(limit: 0.2, clock: { time }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            XCTAssertEqual(marker.pointee, CodeHighlightLimits.boardSlotBusy)
            time = 0.199
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            time = 0.2
            watchdog.check()
            XCTAssertEqual(terminations, 1)
            XCTAssertEqual(marker.pointee, CodeHighlightLimits.boardSlotCulprit)
            watchdog.check()
            XCTAssertEqual(terminations, 1)
        }
        XCTAssertEqual(marker.pointee, CodeHighlightLimits.boardSlotCulprit)
        time = 10
        watchdog.check()
        XCTAssertEqual(terminations, 1)
    }

    func testCompletedRequestDoesNotExpireNextRequest() {
        var time: TimeInterval = 0
        var terminations = 0
        let watchdog = CodeHighlightWatchdog(limit: 0.2, clock: { time }, terminate: { terminations += 1 })
        watchdog.guarded(marker: nil) { time = 0.1 }
        time = 0.25
        watchdog.guarded(marker: nil) {
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            time = 0.4
            watchdog.check()
            XCTAssertEqual(terminations, 0)
        }
        time = 1
        watchdog.check()
        XCTAssertEqual(terminations, 0)
    }

    func testSuccessfulRequestClearsBoard() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = CodeHighlightWatchdog(limit: 0.2, terminate: { XCTFail("unexpected expiration") })
        watchdog.guarded(marker: marker) { XCTAssertEqual(marker.pointee, 1) }
        XCTAssertEqual(marker.pointee, 0)
    }

    func testIndependentWatchdogFiresWhileTokenizerThreadIsBlocked() {
        let expired = expectation(description: "watchdog runs independently")
        let done = DispatchSemaphore(value: 0)
        let started = DispatchTime.now().uptimeNanoseconds
        let watchdog = CodeHighlightWatchdog(limit: 0.2, terminate: {
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            XCTAssertGreaterThanOrEqual(milliseconds, 195)
            XCTAssertLessThan(milliseconds, 500)
            expired.fulfill()
            done.signal()
        })
        watchdog.start()
        DispatchQueue.global().async {
            watchdog.guarded(marker: nil) { XCTAssertEqual(done.wait(timeout: .now() + 1), .success) }
        }
        wait(for: [expired], timeout: 1)
    }

    func testCrashMarkerTargetsCurrentRequestAndRestoresPreviousSlot() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 2)
        marker.initialize(repeating: 0, count: 2)
        defer { marker.deinitialize(count: 2); marker.deallocate() }
        let previous = CodeHighlightCrashMarker.enter(marker)
        CodeHighlightCrashMarker.markCurrentAsCulprit()
        XCTAssertEqual(marker[0], 2)
        XCTAssertEqual(marker[1], 0)
        let nested = CodeHighlightCrashMarker.enter(marker + 1)
        CodeHighlightCrashMarker.markCurrentAsCulprit()
        XCTAssertEqual(marker[1], 2)
        CodeHighlightCrashMarker.leave(nested)
        marker[0] = 0
        CodeHighlightCrashMarker.markCurrentAsCulprit()
        XCTAssertEqual(marker[0], 2)
        CodeHighlightCrashMarker.leave(previous)
    }
}
