#if !canImport(MacVideoPixels) || LOOM_PORTABLE
import Foundation
import XCTest
#if canImport(MacVideoPixels)
import MacVideoPixels
#endif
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

    #if canImport(MacVideoPixels)
    func testAPictureOfTheMacHelperBecomesBytes() throws {
        let colors: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]
        let image = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 2, height: 2, bytes: colors)?.image)
        let surface = try XCTUnwrap(MacVideoImages.thumbnailSurface(image)).surface
        let pixels = try XCTUnwrap(MediaDecodeFrames.pixels(surface, color: MediaPlaneBuffer.Color(), chromaLeft: false, lease: NSObject()) as? MediaPlaneBuffer)
        XCTAssertEqual([pixels.width, pixels.height], [2, 2])
        XCTAssertEqual(pixels.bgra(), colors)
    }
    #endif
}
#endif
