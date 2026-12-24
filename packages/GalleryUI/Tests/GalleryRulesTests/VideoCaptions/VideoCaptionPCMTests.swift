import XCTest
@testable import GalleryRules

final class VideoCaptionPCMTests: XCTestCase {
    func testHLSAndLocalFramesUseTheSameSampleGrid() throws {
        let request = try XCTUnwrap(VideoCaptionAudioWindow(0 ..< 4))
        func check(segmentStart: Double, rate: Int, pts: Double, count: Int, firstSample: Int) throws {
            let part = try XCTUnwrap(request.segment(start: segmentStart, end: 3))
            let frame = Data(Array(repeating: [UInt8(0), 64], count: count).flatMap { $0 })
            func mix(_ window: VideoCaptionAudioWindow) -> [Float] {
                var samples = [Float](repeating: 0, count: window.sampleRange.count)
                var mixer = VideoCaptionPCM(window: window)
                XCTAssertTrue(mixer.mix(frame, channels: 1, sampleCount: count, sampleRate: rate, pts: pts,
                                        start: window.origin, into: &samples))
                return samples
            }
            let local = mix(request)
            XCTAssertEqual(local.firstIndex(of: 0.5), firstSample)
            XCTAssertTrue(local[part.sampleRange].elementsEqual(mix(part)))
        }
        try check(segmentStart: 2.005333, rate: 48000, pts: 97280.0 / 48000, count: 480, firstSample: 32427)
        try check(segmentStart: 2.000007, rate: 96000, pts: 2 + 1031.0 / 96000, count: 1024, firstSample: 32172)
    }

    func testCaptionWindowsClipPaddingAndUseOneOriginForBothEnds() throws {
        let request = try XCTUnwrap(VideoCaptionAudioWindow(10 ..< 16))
        XCTAssertEqual(request.sampleRange, 0 ..< 96000)
        let part = try XCTUnwrap(request.segment(start: 12.00002, end: 13.00004))
        XCTAssertEqual(part.sampleRange, 16000 ..< 64001)
        XCTAssertEqual(try XCTUnwrap(part.seekSeconds), 10.80002, accuracy: 1e-10)
        XCTAssertEqual(request.segment(start: 9, end: 17)?.sampleRange, request.sampleRange)
        XCTAssertNil(request.segment(start: 16, end: 18))
        XCTAssertNil(request.segment(start: 1, end: 10))
        XCTAssertNil(VideoCaptionAudioWindow(0.2 ..< 2)?.seekSeconds)
        XCTAssertNil(VideoCaptionAudioWindow(0 ..< 0))
        XCTAssertNil(VideoCaptionAudioWindow(0 ..< 92))
        XCTAssertNil(VideoCaptionAudioWindow(0 ..< .infinity))
    }

    func testFrameBoundaryPreservesTheLastSampleAt44100Hz() {
        var mixer = VideoCaptionPCM()
        var first = Data(repeating: 0, count: 2048)
        first[2047] = 64
        let second = Data(repeating: 0, count: 2048)
        var samples = [Float](repeating: 0, count: 744)
        XCTAssertTrue(mixer.mix(first, channels: 1, sampleCount: 1024, sampleRate: 44100, pts: 0, start: 0, into: &samples))
        XCTAssertTrue(mixer.mix(second, channels: 1, sampleCount: 1024, sampleRate: 44100, pts: 1024.0 / 44100, start: 0, into: &samples))
        XCTAssertEqual(samples[371], 0.25)
    }

    func testEightKHzRepeatsBothSamplesEqually() {
        var mixer = VideoCaptionPCM()
        var samples = [Float](repeating: 0, count: 4)
        XCTAssertTrue(mixer.mix(Data([0, 64, 0, 192]), channels: 1, sampleCount: 2, sampleRate: 8000, pts: 0, start: 0, into: &samples))
        XCTAssertEqual(samples, [0.5, 0.5, -0.5, -0.5])
    }

    func testSplittingFramesDoesNotChangeTheMix() {
        let data = Data((0 ..< 8192).map { UInt8(truncatingIfNeeded: $0 * 37) })
        for rate in [8000, 11025, 12000, 16000, 22050, 44100, 48000, 96000, 192000] {
            func mix(_ lengths: [Int]) -> [Float] {
                var mixer = VideoCaptionPCM()
                var samples = [Float](repeating: 0, count: 4096)
                var offset = 0
                for length in lengths {
                    let bytes = data[offset * 4 ..< (offset + length) * 4]
                    let pts = 10 + Double(offset - 3) / Double(rate)
                    _ = mixer.mix(bytes, channels: 2, sampleCount: length, sampleRate: rate, pts: pts, start: 10, into: &samples)
                    offset += length
                }
                return samples
            }
            let whole = mix([2048])
            let split = mix([1, 2, 1, 3, 73, 944, 1024])
            XCTAssertNil(whole.indices.first { whole[$0] != split[$0] }, "first mismatch at \(rate) Hz")
        }
    }

    func testGapOrFormatChangeDiscardsThePartialAverage() {
        for (rate, channels, pts, target) in [(48000, 1, 3.0 / 48000, 1), (48000, 2, 1.0 / 48000, 0), (44100, 1, 1.0 / 48000, 0)] {
            var mixer = VideoCaptionPCM()
            var samples: [Float] = [0, 0]
            XCTAssertFalse(mixer.mix(Data([0, 64]), channels: 1, sampleCount: 1, sampleRate: 48000, pts: 0, start: 0, into: &samples))
            let data = Data(Array(repeating: [UInt8(0), 128], count: 3 * channels).flatMap { $0 })
            XCTAssertTrue(mixer.mix(data, channels: channels, sampleCount: 3, sampleRate: rate, pts: pts, start: 0, into: &samples))
            XCTAssertEqual(samples[target], -1)
            XCTAssertEqual(samples[1 - target], 0)
        }
    }

    func testStereoAt48kAndTimestampOffset() {
        var mixer = VideoCaptionPCM()
        var samples = [Float](repeating: 0, count: 5)
        let data = Data([0, 64, 0, 0, 0, 64, 0, 0, 0, 64, 0, 0, 0, 128, 0, 128, 0, 128, 0, 128, 0, 128, 0, 128])
        XCTAssertTrue(mixer.mix(data, channels: 2, sampleCount: 6, sampleRate: 48000, pts: 30 + 2.0 / 16000, start: 30, into: &samples))
        XCTAssertEqual(samples, [0, 0, 0.25, -1, 0])
    }

    func testClipsPrerollAndRejectsInvalidAudio() {
        var mixer = VideoCaptionPCM()
        var samples: [Float] = [0, 0]
        let data = Data([0, 0, 0, 64, 0, 192, 0, 0])
        XCTAssertTrue(mixer.mix(data, channels: 1, sampleCount: 4, sampleRate: 16000, pts: 1 - 1.0 / 16000, start: 1, into: &samples))
        XCTAssertEqual(samples, [0.5, -0.5])
        XCTAssertFalse(mixer.mix(data, channels: 2, sampleCount: 4, sampleRate: 16000, pts: 1, start: 1, into: &samples))
        XCTAssertFalse(mixer.mix(data, channels: 1, sampleCount: 4, sampleRate: 16000, pts: .nan, start: 1, into: &samples))
    }
}
