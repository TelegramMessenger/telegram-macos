import XCTest
@testable import PlatformMac

final class MacMediaClockTests: XCTestCase {
    func testTicksKeepAFrameTimeAndATimerFiresAtItsTimeUnlessRemoved() throws {
        for removed in [false, true] {
            let clock = MacAudio().makeHostClock(), fired = expectation(description: "fired"), timer = DispatchSource.makeTimerSource(queue: .main)
            clock.setTime(1.0 / 30)
            XCTAssertEqual([7_056_000, 30, 1].map { clock.ticks(timescale: $0) }, [235_200, 1, 0])
            fired.isInverted = removed
            timer.setEventHandler { fired.fulfill() }
            let remove = try XCTUnwrap(clock.schedule(timer, atSeconds: 0.08))
            timer.resume()
            if removed { remove() }
            clock.setRate(1)
            wait(for: [fired], timeout: removed ? 0.3 : 5)
            timer.cancel()
        }
    }
}
