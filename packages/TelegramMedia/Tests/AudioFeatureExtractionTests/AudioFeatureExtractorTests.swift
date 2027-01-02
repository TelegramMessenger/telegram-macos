import AudioFeatureExtraction
import XCTest

final class AudioFeatureExtractorTests: XCTestCase {
    private let rate = 44100.0

    private func tone(_ count: Int) -> [Float] {
        (0 ..< count).map { index in
            let time = Double(index) / rate
            return Float(0.5 * sin(2 * .pi * 100 * time) + 0.25 * sin(2 * .pi * 3000 * time))
        }
    }

    func testBridgeDecodesFramesAndStatus() throws {
        let extractor = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)), frames = extractor.append(tone(8192))
        XCTAssertEqual(frames.count, 13)
        XCTAssertEqual(frames[7].time, Double(7 * AudioFeatureExtractor.hop) / rate, accuracy: 1e-9)
        XCTAssertEqual(frames[7].bassDB, 60.205784, accuracy: 0.001)
        XCTAssertEqual(frames[7].levelDB, 61.175137, accuracy: 0.001)
        XCTAssertEqual(frames[7].flux, 0.8577221, accuracy: 0.01)
        XCTAssertEqual(extractor.bufferedSampleCount, 8192)
        XCTAssertEqual(extractor.nextSampleTime, 8192 / rate, accuracy: 1e-9)
        extractor.reset(at: 3)
        XCTAssertEqual(extractor.bufferedSampleCount, 0)
        XCTAssertEqual(extractor.nextSampleTime, 3)
        XCTAssertEqual(extractor.append(tone(2048)).map(\.time), [3])
        XCTAssertNil(AudioFeatureExtractor(sampleRate: 0))
    }

    private func noise(_ count: Int) -> [Float] {
        var state: UInt64 = 11
        return (0 ..< count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 44) / 524288 - 1
        }
    }

    func testReadsChannelsFromAnyCollection() throws {
        let sound = noise(12000).map { Int16($0 * 32000) }
        let scale: Float = 1 / (32768 * 3)
        let mixed = stride(from: 0, to: sound.count, by: 3).map { index -> Float in
            sound[index ..< index + 3].reduce(Float(0)) { $0 + Float($1) } * scale
        }
        let expected = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(mixed)
        XCTAssertEqual(expected.count, 4)
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(int16: sound, channels: 3), expected)
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(int16: sound.lazy.map { $0 }, channels: 3), expected)
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(int16: ([Int16(0)] + sound).dropFirst(), channels: 3), expected)
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(([Float(0)] + mixed).dropFirst()), expected)
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(mixed.lazy.map { $0 }), expected)
        let split = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate))
        XCTAssertEqual(split.append(int16: sound[..<1233], channels: 3) + split.append(int16: sound[1233...], channels: 3), expected)
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(int16: sound[...], channels: 0), [])
    }
}
