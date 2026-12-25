#if !canImport(MacVideoPixels)
import Foundation
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeSampleTests: XCTestCase {
    func testAVideoSampleKeepsItsPictureAndMovesByTheOffset() throws {
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 1, height: 1, bytes: [1, 2, 3, 4]))
        let frame = MediaDecodeVideoFrame(pixels: buffer, pts: MediaTime(value: 3, timescale: 30), duration: MediaTime(value: 1, timescale: 30))
        XCTAssertEqual(frame.presentationTimestamp, MediaDecodeTimestamp(value: 3, timescale: 30))
        let sample = try XCTUnwrap(frame.displaySample(pixelBuffer: buffer, offset: XCTUnwrap(MediaDecodeTimestamp(value: 1, timescale: 1))))
        guard case let .video(picture) = sample.content else { return XCTFail("the sample holds no picture") }
        XCTAssertTrue(picture === buffer)
        let timing = MediaDecodeVideoSampleTiming(sample)
        XCTAssertEqual(timing.position, MediaDecodeTimestamp(value: 33, timescale: 30))
        XCTAssertEqual(timing.endSeconds, 34.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(try timing.position?.adding(XCTUnwrap(timing.duration)), MediaDecodeTimestamp(value: 34, timescale: 30))
        XCTAssertNil(MediaDecodeTimestamp(MediaTime.invalid))
    }

    func testAnAudioSampleKeepsItsBytes() throws {
        let frame = MediaDecodeAudioFrame(data: Data([1, 2, 3, 4]), sampleCount: 1, sampleRate: 44100, channels: 2, pts: .zero, duration: MediaTime(value: 1, timescale: 44100))
        let sample = try XCTUnwrap(frame.playbackSample())
        guard case let .audio(data, count) = sample.content else { return XCTFail("the sample holds no sound") }
        XCTAssertEqual(data, frame.data)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sample.duration, frame.duration)
    }
}
#endif
