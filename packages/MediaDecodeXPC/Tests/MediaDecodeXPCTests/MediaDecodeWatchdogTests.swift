import XCTest
import MediaDecodeTransport
@testable import MediaDecodeServer

final class MediaDecodeWatchdogTests: XCTestCase {
    func testWaitingForInputDoesNotConsumeTheDecodeDeadlineOrAttributePoison() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        var now: TimeInterval = 0
        var terminations = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            now = 0.25
            watchdog.suspend(marker: marker)
            now = 100
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            XCTAssertEqual(MDAtomicLoad32(marker), 0)
            watchdog.resume(marker: marker)
            XCTAssertEqual(MDAtomicLoad32(marker), 1)
            now = 100.5
            watchdog.check()
            XCTAssertEqual(terminations, 0)
        }
        XCTAssertEqual(MDAtomicLoad32(marker), 0)
    }

    func testWatchdogTimeoutIsNotDurableCrashEvidence() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        var now: TimeInterval = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: {})
        watchdog.guarded(marker: marker) {
            now = 2
            watchdog.check()
            XCTAssertNotEqual(MDAtomicLoad32(marker), 2)
        }
    }

    func testOnlyExpiredActiveItemGetsTransientTimeoutMarker() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        var now: TimeInterval = 0
        var terminations = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            XCTAssertEqual(MDAtomicLoad32(marker), 1)
            now = 0.5
            watchdog.check()
            XCTAssertEqual(terminations, 0)
            now = 2
            watchdog.check()
            XCTAssertEqual(terminations, 1)
            XCTAssertEqual(MDAtomicLoad32(marker), 3)
        }
        XCTAssertEqual(MDAtomicLoad32(marker), 3)
        watchdog.check()
        XCTAssertEqual(terminations, 1)
    }

    func testSuccessClearsBusyMarker() {
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let watchdog = MediaDecodeWatchdog(limit: 1, terminate: { XCTFail("success must not terminate") })
        watchdog.guarded(marker: marker) {}
        XCTAssertEqual(MDAtomicLoad32(marker), 0)
    }
}
