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

    func testMatchesTheAccelerateImplementation() throws {
        let extractor = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)), frames = extractor.append(tone(8192))
        XCTAssertEqual(frames.count, 13)
        let expected: [(Int, Float, Float, Float)] = [(0, 60.20567, 61.175034, 70.88157), (1, 60.2058, 61.17515, 0.76823574), (7, 60.205784, 61.175137, 0.8577221), (12, 60.205635, 61.175003, 0.33742282)]
        for (index, bass, level, flux) in expected {
            XCTAssertEqual(frames[index].time, Double(index * AudioFeatureExtractor.hop) / rate, accuracy: 1e-9)
            XCTAssertEqual(frames[index].bassDB, bass, accuracy: 0.001)
            XCTAssertEqual(frames[index].levelDB, level, accuracy: 0.001)
            XCTAssertEqual(frames[index].flux, flux, accuracy: 0.01)
        }
        XCTAssertEqual(extractor.nextSampleTime, 8192 / rate, accuracy: 1e-9)
    }

    func testMixesChannelsAndDoesNotDependOnTheChunks() throws {
        let mono = tone(20000), stereo = mono.flatMap { sample in [Int16(sample * 32000), Int16(0)] }
        let whole = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)), split = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate))
        let frames = whole.append(int16: stereo, channels: 2)
        let parts = stride(from: 0, to: stereo.count, by: 1234).flatMap { split.append(int16: stereo[$0 ..< min(stereo.count, $0 + 1234)], channels: 2) }
        XCTAssertEqual(frames, parts)
        XCTAssertEqual(frames.count, 36)
        XCTAssertEqual(frames[3].bassDB, 60.2058 + 20 * log10(32000 / 65536), accuracy: 0.01)
    }

    func testKeepsNoMoreThanItNeedsAndStartsOver() throws {
        let extractor = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate))
        for _ in 0 ..< 40 { _ = extractor.append(tone(8192)) }
        XCTAssertLessThan(extractor.bufferedSampleCount, 65536 + AudioFeatureExtractor.frameLength + 8192)
        XCTAssertEqual(extractor.nextSampleTime, 40 * 8192 / rate, accuracy: 1e-6)
        extractor.reset(at: 3)
        XCTAssertEqual(extractor.bufferedSampleCount, 0)
        XCTAssertEqual(extractor.append(tone(2048)).map(\.time), [3])
        XCTAssertNil(AudioFeatureExtractor(sampleRate: 0))
    }
}
