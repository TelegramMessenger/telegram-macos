import GIFTiming
import XCTest

final class GIFPlaybackClockTests: XCTestCase {
    func testCountsOnlyPlayingIntervals() {
        var time = 10.0
        let clock = GIFPlaybackClock { time }
        XCTAssertEqual(clock.seconds, 0)
        clock.resume()
        time += 0.25
        clock.resume()
        XCTAssertEqual(clock.seconds, 0.25)
        time += 0.5
        clock.pause()
        time += 30
        clock.pause()
        XCTAssertEqual(clock.seconds, 0.75)
        clock.resume()
        time += 1
        XCTAssertEqual(clock.seconds, 1.75)
    }

    func testIgnoresInvalidSamplesWithoutRewinding() {
        var time = 10.0
        let clock = GIFPlaybackClock { time }
        clock.resume()
        time = 12
        XCTAssertEqual(clock.seconds, 2)
        for sample: Double in [11, .nan, .infinity, -.infinity] {
            time = sample
            XCTAssertEqual(clock.seconds, 2)
        }
        time = 13
        XCTAssertEqual(clock.seconds, 3)
    }
}
