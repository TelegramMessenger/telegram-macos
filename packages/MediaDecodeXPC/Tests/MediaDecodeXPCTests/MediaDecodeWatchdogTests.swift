import XCTest
import MediaDecodeTransport
import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeWatchdogTests: XCTestCase {
    private func makeMarker() throws -> MediaDecodeLimits.Marker {
        try XCTUnwrap(MediaDecodeLimits.marker(try requireBoard(), slot: 0))
    }

    func testWaitingForInputDoesNotConsumeTheDecodeDeadlineOrAttributePoison() throws {
        let marker = try makeMarker()
        var now: TimeInterval = 0, terminations = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            now = 0.25; watchdog.suspend(marker: marker)
            now = 100; watchdog.check()
            XCTAssertEqual(terminations, 0); XCTAssertEqual(marker.state, 0)
            watchdog.resume(marker: marker)
            XCTAssertEqual(marker.state, 1)
            now = 100.5; watchdog.check()
            XCTAssertEqual(terminations, 0)
        }
        XCTAssertEqual(marker.state, 0)
    }

    func testTimeoutMarkerIsTransientAndSuccessClearsBusyMarker() throws {
        let marker = try makeMarker()
        var now: TimeInterval = 0, terminations = 0
        let watchdog = MediaDecodeWatchdog(limit: 1, clock: { now }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            XCTAssertEqual(marker.state, 1)
            now = 0.5; watchdog.check()
            XCTAssertEqual(terminations, 0)
            now = 2; watchdog.check()
            XCTAssertEqual(terminations, 1)
            XCTAssertNotEqual(marker.state, 2)
            XCTAssertEqual(marker.state, 3)
        }
        XCTAssertEqual(marker.state, 3)
        watchdog.check()
        XCTAssertEqual(terminations, 1)

        let clean = try makeMarker()
        MediaDecodeWatchdog(limit: 1, terminate: { XCTFail("success must not terminate") }).guarded(marker: clean) {}
        XCTAssertEqual(clean.state, 0)
    }

    func testIdleWatchdogDoesNotWakeTimerAndFiresWhenBlocked() throws {
        let marker = try makeMarker()
        let expired = expectation(description: "blocked request expires")
        let done = DispatchSemaphore(value: 0)
        let watchdog = MediaDecodeWatchdog(limit: 0.05, terminate: { expired.fulfill(); done.signal() })
        watchdog.start()
        Thread.sleep(forTimeInterval: 0.08)
        XCTAssertEqual(watchdog.timerFireCount, 0)
        watchdog.guarded(marker: marker) {}
        Thread.sleep(forTimeInterval: 0.08)
        XCTAssertEqual(watchdog.timerFireCount, 0)
        DispatchQueue.global().async { watchdog.guarded(marker: marker) { _ = done.wait(timeout: .now() + 1) } }
        wait(for: [expired], timeout: 1)
    }
}
