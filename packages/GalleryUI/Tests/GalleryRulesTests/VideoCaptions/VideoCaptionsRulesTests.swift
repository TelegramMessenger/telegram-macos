import XCTest
@testable import GalleryRules

final class VideoCaptionsRulesTests: XCTestCase {
    func testLinesAnswerWithTheirWordsAndTimes() {
        let words = ["彼は", "言った", "「またね。」", "👩🏽‍🔬", "is", "here"].enumerated().map { index, text in
            CaptionWord(text: text, start: Double(index) * 0.5, end: Double(index) * 0.5 + 0.25)
        }
        func lines(_ widths: [CGFloat], maxWidth: CGFloat) -> [CaptionsPhrase] {
            captionsLinePhrases(words: words, widths: widths, spaceWidth: 5, maxWidth: maxWidth)
        }
        let widths: [CGFloat] = [10, 10, 20, 20, 10, 10]
        XCTAssertEqual(lines(widths, maxWidth: 200), [
            CaptionsPhrase(words: 0 ..< 3, start: 0, end: 1.5),
            CaptionsPhrase(words: 3 ..< 6, start: 1.5, end: 2.75 + 0.3),
        ])
        XCTAssertEqual(lines(widths, maxWidth: 44).map(\.words), [0 ..< 2, 2 ..< 3, 3 ..< 4, 4 ..< 6])
        XCTAssertEqual(lines(Array(widths.dropLast()), maxWidth: 200), [])
        XCTAssertEqual(captionsLinePhrases(words: [], widths: [], spaceWidth: 5, maxWidth: 200), [])
    }

    func testAWindowAndItsPartShareTheOrigin() throws {
        let request = try XCTUnwrap(VideoCaptionAudioWindow(10 ..< 16))
        XCTAssertEqual(request.sampleRange, 0 ..< 96000)
        let part = try XCTUnwrap(request.segment(start: 12.00002, end: 13.00004))
        XCTAssertEqual(part.range, 11.00002 ..< 14.00004)
        XCTAssertEqual(part.origin, 10)
        XCTAssertEqual(part.sampleRange, 16000 ..< 64001)
        XCTAssertEqual(try XCTUnwrap(part.seekSeconds), 10.80002, accuracy: 1e-10)
        XCTAssertNil(VideoCaptionAudioWindow(0.2 ..< 2)?.seekSeconds)
        XCTAssertNil(request.segment(start: 16, end: 18))
        XCTAssertNil(VideoCaptionAudioWindow(0 ..< 0))
    }

    func testFramesLandAtTheirPlaceAndBadOnesAreRefused() throws {
        let part = try XCTUnwrap(VideoCaptionAudioWindow(11 ..< 14, origin: 10))
        var mixer = VideoCaptionPCM(window: part)
        var samples = [Float](repeating: 0, count: part.sampleRange.count)
        let short = Data([9, 9] + (0 ..< 12).flatMap { $0 < 6 ? [0, 64, 0, 0] : [0, 192, 0, 192] as [UInt8] }).dropFirst(2)
        XCTAssertTrue(mixer.mix(short, channels: 2, sampleCount: 12, sampleRate: 96000, pts: 12, start: 10, into: &samples))
        XCTAssertEqual(samples[15999 ..< 16003], [0, 0.25, -0.5, 0])
        let long = Data((0 ..< 800).flatMap { _ in [UInt8(0), 64] })
        XCTAssertTrue(mixer.mix(long, channels: 1, sampleCount: 800, sampleRate: 8000, pts: 12 + 1.0 / 8000, start: 10, into: &samples))
        XCTAssertEqual(samples[16000 ..< 17603], [0.25, -0.5] + ArraySlice(repeating: 0.5, count: 1600) + [0])
        let before = samples
        for (channels, count, rate) in [(-1, 12, 96000), (2, -1, 96000), (2, 12, 0), (1, 12, 96000)] {
            XCTAssertFalse(mixer.mix(short, channels: channels, sampleCount: count, sampleRate: rate, pts: 13, start: 10, into: &samples), "\((channels, count, rate))")
        }
        XCTAssertEqual(samples, before)
    }

    func testACopiedMixerContinuesOnItsOwn() {
        var mixer = VideoCaptionPCM()
        var samples: [Float] = [0]
        XCTAssertFalse(mixer.mix(Data([0, 96]), channels: 1, sampleCount: 1, sampleRate: 48000, pts: 0, start: 0, into: &samples))
        var copy = mixer
        XCTAssertTrue(mixer.mix(Data([0, 160, 0, 160]), channels: 1, sampleCount: 2, sampleRate: 48000, pts: 1.0 / 48000, start: 0, into: &samples))
        XCTAssertEqual(samples, [-0.25])
        XCTAssertTrue(copy.mix(Data(count: 4), channels: 1, sampleCount: 2, sampleRate: 48000, pts: 1.0 / 48000, start: 0, into: &samples))
        XCTAssertEqual(samples, [0.25])
    }

    func testChunksHandOverTheSamplesAndWordsOfTheirPart() {
        let chunks = VideoCaptionsChunks(duration: 100)
        XCTAssertEqual(chunks.duration, 100)
        XCTAssertEqual(chunks.count, 4)
        XCTAssertEqual(chunks.index(at: 30), 1)
        XCTAssertEqual([-1, 2].map(chunks.boundary), [0, 60])
        XCTAssertEqual(chunks.audioRange(1), 26.5 ..< 63.5)

        var sound = [Float](repeating: 0.5, count: 160_000)
        for index in 88000 ..< 90400 { sound[index] = 0.01 }
        XCTAssertEqual(VideoCaptionsChunks.cut(boundary: 30, samples: sound, start: 24.5), 30.05, accuracy: 1e-9)
        XCTAssertEqual(VideoCaptionsChunks.cut(boundary: 30, samples: [], start: 24.5), 30)

        let samples = (0 ..< 64000).map(Float.init)
        let part = VideoCaptionsChunks.recognized(samples: samples, start: 26.5, lowerCut: 28.5, upperCut: 28.75)
        XCTAssertEqual(part.start, 27)
        XCTAssertEqual(part.samples, Array(samples[8000 ..< 60000]))

        let words = ["a", "b", "c"].enumerated().map { CaptionWord(text: $1, start: 29 + Double($0), end: 29.5 + Double($0)) }
        XCTAssertEqual(VideoCaptionsChunks.kept(words, lowerCut: 29.5, upperCut: 31), [words[1]])
        XCTAssertEqual(VideoCaptionsChunks.kept(words, lowerCut: nil, upperCut: 31), Array(words[...1]))
        XCTAssertEqual(VideoCaptionsChunks.kept(words, lowerCut: 29.5, upperCut: nil), Array(words[1...]))
        XCTAssertEqual(VideoCaptionsChunks.kept([], lowerCut: nil, upperCut: nil), [])
    }
}
