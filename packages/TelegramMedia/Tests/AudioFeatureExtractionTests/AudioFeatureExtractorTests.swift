import AudioFeatureExtraction
import XCTest

final class AudioFeatureExtractorTests: XCTestCase {
    private let rate = 44100.0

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
        XCTAssertEqual(try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(int16: sound[...], channels: 0), [])
    }
}
