import XCTest
@testable import GalleryUI

final class VideoCaptionPCMTests: XCTestCase {
    func testStereoAt48kAndTimestampOffset() {
        var samples = [Float](repeating: 0, count: 5)
        let data = Data([0, 64, 0, 0, 0, 64, 0, 0, 0, 64, 0, 0, 0, 128, 0, 128, 0, 128, 0, 128, 0, 128, 0, 128])
        XCTAssertTrue(VideoCaptionPCM.mix(data, channels: 2, sampleCount: 6, sampleRate: 48000, pts: 30 + 2.0 / 16000, start: 30, into: &samples))
        XCTAssertEqual(samples, [0, 0, 0.25, -1, 0])
    }

    func testClipsPrerollAndRejectsInvalidAudio() {
        var samples: [Float] = [0, 0]
        let data = Data([0, 0, 0, 64, 0, 192, 0, 0])
        XCTAssertTrue(VideoCaptionPCM.mix(data, channels: 1, sampleCount: 4, sampleRate: 16000, pts: 1 - 1.0 / 16000, start: 1, into: &samples))
        XCTAssertEqual(samples, [0.5, -0.5])
        XCTAssertFalse(VideoCaptionPCM.mix(data, channels: 2, sampleCount: 4, sampleRate: 16000, pts: 1, start: 1, into: &samples))
        XCTAssertFalse(VideoCaptionPCM.mix(data, channels: 1, sampleCount: 4, sampleRate: 16000, pts: .nan, start: 1, into: &samples))
    }
}
