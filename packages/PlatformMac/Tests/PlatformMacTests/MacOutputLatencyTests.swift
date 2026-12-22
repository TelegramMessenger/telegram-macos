import XCTest
@testable import PlatformMac

final class MacOutputLatencyTests: XCTestCase {
    func testLatencyIncludesTheSafetyOffsetInSeconds() {
        XCTAssertEqual(MacFeedback.outputLatency(sampleRate: 48_000, latency: 480, safetyOffset: 240), 0.015, accuracy: 1e-12)
        XCTAssertEqual(MacFeedback.outputLatency(sampleRate: 44_100, latency: 0, safetyOffset: 441), 0.01, accuracy: 1e-12)
        XCTAssertEqual(MacFeedback.outputLatency(sampleRate: 48_000, latency: .max, safetyOffset: 1), 4_294_967_296 / 48_000.0, accuracy: 1e-9)
    }

    func testUnavailableSampleRateDoesNotDelayPlayback() {
        for rate: Double in [0, -1, .nan, .infinity] {
            XCTAssertEqual(MacFeedback.outputLatency(sampleRate: rate, latency: 480, safetyOffset: 240), 0)
        }
    }

    func testReadingTheCurrentOutputThroughPlatformSounds() {
        let sounds: PlatformSounds = MacFeedback()
        let delay = sounds.outputLatency
        XCTAssertTrue(delay.isFinite)
        XCTAssertGreaterThanOrEqual(delay, 0)
    }
}
