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
    private func noise(_ count: Int) -> [Float] {
        var state: UInt64 = 11
        return (0 ..< count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 44) / 524288 - 1
        }
    }

    func testMatchesADirectTransformAtEverySampleRate() throws {
        let length = AudioFeatureExtractor.frameLength, samples = noise(length)
        let windowed = samples.indices.map { index -> Double in
            let angle = 2 * .pi * Double(index) / Double(length)
            return Double(samples[index]) * (2.0 / 3).squareRoot() * (1 - cos(angle))
        }
        let powers = (0 ..< length / 2).map { bin -> Double in
            var real = 0.0, imaginary = 0.0
            for index in windowed.indices {
                let angle = 2 * .pi * Double(bin * index % length) / Double(length)
                real += windowed[index] * cos(angle)
                imaginary += windowed[index] * sin(angle)
            }
            return 4 * (real * real + imaginary * imaginary)
        }
        for rate in [8000.0, 22050, 44100, 96000, 192000] {
            let frames = try XCTUnwrap(AudioFeatureExtractor(sampleRate: rate)).append(samples)
            XCTAssertEqual(frames.count, 1)
            let hertz = rate / Double(length), top = min(Int(9000 / hertz), length / 2 - 1)
            let bass = powers[max(Int(30 / hertz), 1) ... max(Int(160 / hertz), 2)].reduce(0, +), level = powers[1 ... top].reduce(0, +)
            let flux = powers[1 ... top].reduce(0) { $0 + log1p($1.squareRoot()) }
            XCTAssertEqual(Double(frames[0].bassDB), 10 * log10(bass), accuracy: 0.001)
            XCTAssertEqual(Double(frames[0].levelDB), 10 * log10(level), accuracy: 0.001)
            XCTAssertEqual(Double(frames[0].flux), flux, accuracy: flux * 0.00001)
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
