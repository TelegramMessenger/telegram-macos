import SwiftSignalKit
import XCTest
@testable import MediaPlayerCore

final class MediaPlayerTickTimerTests: XCTestCase {
    func testReplacementDeadlineAndRearmingInsideCallback() {
        let completed = expectation(description: "Two playback deadlines")
        var ticks = 0
        var timer: MediaPlayerTickTimer?
        timer = MediaPlayerTickTimer(queue: .mainQueue(), after: 60) {
            ticks += 1
            if ticks == 1 {
                timer?.schedule(after: 60)
                timer?.schedule(after: 0)
            } else {
                completed.fulfill()
            }
        }
        defer { timer = nil }
        for _ in 0 ..< 100 {
            timer?.schedule(after: 60)
        }
        timer?.schedule(after: 0)
        wait(for: [completed], timeout: 2)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(ticks, 2)
    }

    func testPauseOrSeekDiscardsPendingTick() {
        var timer: MediaPlayerTickTimer? = MediaPlayerTickTimer(queue: .mainQueue(), after: 60) {
            XCTFail("Playback tick survived cancellation")
        }
        let released = { [weak timer] in timer == nil }
        timer?.schedule(after: 0)
        timer = nil
        XCTAssertTrue(released())
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }
}
