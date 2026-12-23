import GIFTiming
import XCTest

final class GIFLoopClockTests: XCTestCase {
    func testTimerAndDecoderCanFinishInEitherOrder() {
        for timerFirst in [true, false] {
            let clock = GIFLoopClock(duration: 1)
            var removals = 0
            XCTAssertTrue(clock.install(attach: { true }, arm: { true }, remove: { removals += 1 }))
            XCTAssertFalse(clock.needsTimer)
            XCTAssertNil(clock.nextCheck(position: 2, rate: 1))
            if timerFirst { clock.timerFired() } else { clock.finishDecoding() }
            XCTAssertFalse(clock.readyToLoop)
            if timerFirst { clock.finishDecoding() } else { clock.timerFired() }
            XCTAssertTrue(clock.readyToLoop)
            clock.stop()
            clock.stop()
            clock.timerFired()
            XCTAssertFalse(clock.readyToLoop)
            XCTAssertEqual(removals, 1)
        }
    }

    func testFailedAttachmentNeverArmsOrRemovesAndUsesMediaPosition() {
        let clock = GIFLoopClock(duration: 1)
        XCTAssertFalse(clock.install(attach: { false }, arm: { XCTFail(); return true }, remove: { XCTFail() }))
        clock.finishDecoding()
        XCTAssertEqual(clock.nextCheck(position: 0.75, rate: 2), 0.125)
        XCTAssertEqual(clock.nextCheck(position: 0.75, rate: 0), 0.25)
        XCTAssertEqual(clock.nextCheck(position: 0, rate: 1), 0.25)
        XCTAssertFalse(clock.readyToLoop)
        XCTAssertNil(clock.nextCheck(position: 1, rate: 1))
        XCTAssertTrue(clock.readyToLoop)
        clock.stop()
    }

    func testFailedDeadlineDetachesBeforeFallbackAndWaitsForDecoder() {
        let clock = GIFLoopClock(duration: 2)
        var calls: [String] = []
        XCTAssertFalse(clock.install(attach: { calls.append("attach"); return true }, arm: { calls.append("arm"); return false }, remove: { calls.append("remove") }))
        XCTAssertEqual(calls, ["attach", "arm", "remove"])
        clock.timerFired()
        XCTAssertTrue(clock.needsTimer)
        XCTAssertEqual(clock.nextCheck(position: .nan, rate: 1), 0.25)
        XCTAssertEqual(clock.nextCheck(position: 1.999, rate: 1), 0.005)
        XCTAssertNil(clock.nextCheck(position: 3, rate: 1))
        XCTAssertFalse(clock.readyToLoop)
        clock.finishDecoding()
        XCTAssertTrue(clock.readyToLoop)
        clock.stop()
        XCTAssertEqual(calls.count, 3)
    }

    func testPausedSeekPastDeadlineCanBeReversedBeforeResume() {
        for attached in [false, true] {
            let clock = GIFLoopClock(duration: 2)
            var removals = 0
            XCTAssertFalse(clock.install(attach: { attached }, arm: { false }, remove: { removals += 1 }))
            clock.finishDecoding()
            XCTAssertEqual(clock.nextCheck(position: 2, rate: 0), 0.25)
            XCTAssertEqual(clock.nextCheck(position: 3, rate: .nan), 0.25)
            XCTAssertFalse(clock.readyToLoop)
            XCTAssertEqual(clock.nextCheck(position: 1.75, rate: 2), 0.125)
            XCTAssertNil(clock.nextCheck(position: 2, rate: 1))
            XCTAssertTrue(clock.readyToLoop)
            clock.stop()
            clock.stop()
            XCTAssertEqual(removals, attached ? 1 : 0)
        }
    }

    func testCancellationIgnoresLateDecoderAndTimerCallbacks() {
        let clock = GIFLoopClock(duration: 1)
        var removals = 0
        XCTAssertTrue(clock.install(attach: { true }, arm: { true }, remove: { removals += 1 }))
        clock.stop()
        clock.finishDecoding()
        clock.timerFired()
        clock.stop()
        XCTAssertFalse(clock.ended)
        XCTAssertFalse(clock.readyToLoop)
        XCTAssertEqual(removals, 1)
    }

    func testStopInvalidatesOutstandingFallback() {
        let clock = GIFLoopClock(duration: 2)
        clock.finishDecoding()
        clock.stop()
        XCTAssertNil(clock.nextCheck(position: 3, rate: 1))
        XCTAssertFalse(clock.readyToLoop)
        XCTAssertFalse(clock.install(attach: { XCTFail(); return true }, arm: { true }, remove: {}))
    }

    func testUnknownDurationLoopsOnlyAtEndOfStream() {
        for duration in [0, -1, .infinity, Double.nan] {
            let clock = GIFLoopClock(duration: duration)
            XCTAssertFalse(clock.needsTimer)
            XCTAssertFalse(clock.readyToLoop)
            clock.finishDecoding()
            XCTAssertTrue(clock.readyToLoop)
        }
    }
}
