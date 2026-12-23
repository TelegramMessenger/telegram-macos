import XCTest
import LiveCaptions

func pseudoRandomBytes(count: Int, seed: UInt32) -> [UInt8] {
    var state = seed
    return (0 ..< count).map { _ in
        state = state &* 1_664_525 &+ 1_013_904_223
        return UInt8(truncatingIfNeeded: state >> 24)
    }
}

func speechLikeInt16(count: Int, rate: Int) -> Data {
    let noise = pseudoRandomBytes(count: count, seed: 7)
    var bytes: [UInt8] = []
    bytes.reserveCapacity(count * 2)
    for index in 0 ..< count {
        let time = Double(index) / Double(rate)
        let voice = 0.45 * sin(2 * Double.pi * 210 * time) + 0.2 * sin(2 * Double.pi * 1_330 * time) + 0.1 * sin(2 * Double.pi * 9_100 * time)
        let value = Int16(max(-32_768, min(32_767, (voice * 32_768).rounded() + Double(Int8(bitPattern: noise[index])) * 16)))
        let bits = UInt16(bitPattern: value)
        bytes += [UInt8(truncatingIfNeeded: bits), UInt8(bits >> 8)]
    }
    return Data(bytes)
}

func resampledPackets(_ input: Data, rate: Int, size: Int) throws -> [Float] {
    var resampler = try XCTUnwrap(CaptionResampler(inputRate: rate))
    return stride(from: 0, to: input.count, by: size).flatMap { start in
        resampler.process(int16: input[start ..< min(start + size, input.count)])
    }
}

final class CaptionResamplerReferenceTests: XCTestCase {
    func testRMSKeepsPrecisionForLongBuffers() {
        let signal = [Float](repeating: 0.1, count: 1_000_000)
        XCTAssertEqual(CaptionResampler.rms(signal), 0.1, accuracy: 0.000001)
    }

    private func reference(_ samples: [Double], rate: Int, count: Int) -> [Double] {
        let half = 8 * Int(ceil(Double(rate) / 16_000))
        let cutoff = 7_200 / Double(rate)
        let weights = (-half ... half).map { offset -> Double in
            let x = Double.pi * Double(offset)
            let sinc = offset == 0 ? 2 * cutoff : sin(2 * cutoff * x) / x
            let angle = x / Double(half)
            return sinc * (0.42 + 0.5 * cos(angle) + 0.08 * cos(2 * angle))
        }
        let gain = weights.reduce(0, +)
        func filtered(_ start: Int) -> Double {
            weights.indices.reduce(0.0) { $0 + samples[start + $1] * weights[$1] } / gain
        }
        return (0 ..< count).map { index in
            let position = Double(index * rate) / 16_000
            let start = Int(position)
            let fraction = position - Double(start)
            if fraction == 0 { return filtered(start) }
            return (1 - fraction) * filtered(start) + fraction * filtered(start + 1)
        }
    }

    func testRecordingPreservesBothEndsAndDurationAcrossPacketSizes() throws {
        for rate in [22_050, 44_100, 48_000, 192_000] {
            let padding = [Double](repeating: 0, count: 8 * Int(ceil(Double(rate) / 16_000)))
            for length in [1, 16, rate / 10, rate / 10 + 1] {
                let input = speechLikeInt16(count: length, rate: rate)
                let samples = CaptionResampler.floats(fromInt16: input).map(Double.init)
                let count = (length * 16_000 + rate - 1) / rate
                let expected = reference(padding + samples + padding + [0], rate: rate, count: count)
                for size in [1, 173, length] {
                    var recording = CaptionResampler.Recording()
                    var output: [Float] = []
                    for start in stride(from: 0, to: length, by: size) {
                        let end = min(start + size, length)
                        output += try XCTUnwrap(recording.append(int16: input[start * 2 ..< end * 2], sampleCount: end - start, channels: 1, sampleRate: rate))
                    }
                    output += recording.finish()
                    XCTAssertEqual(output.count, count, "\(rate) / \(length) / \(size)")
                    for (actual, value) in zip(output, expected) {
                        XCTAssertEqual(Double(actual), value, accuracy: 0.0000005, "\(rate) / \(length) / \(size)")
                    }
                    XCTAssertTrue(recording.finish().isEmpty)
                }
            }
        }
    }

    func testRecordingDownmixAndFrameValidation() {
        var recording = CaptionResampler.Recording()
        let stereo = Data([0, 128, 0, 64, 255, 127, 1, 128])
        XCTAssertEqual(recording.append(int16: stereo, sampleCount: 2, channels: 2, sampleRate: 16_000), [-0.25, 0])
        XCTAssertNil(recording.append(int16: stereo, sampleCount: 2, channels: 2, sampleRate: 48_000))
        XCTAssertNil(recording.append(int16: stereo.dropLast(), sampleCount: 2, channels: 2, sampleRate: 16_000))
        for (count, channels) in [(2, 0), (1, 2), (1, 3), (Int.max, 2)] {
            XCTAssertNil(recording.append(int16: stereo, sampleCount: count, channels: channels, sampleRate: 16_000))
        }
        XCTAssertTrue(recording.finish().isEmpty)
        XCTAssertEqual(recording.append(int16: Data([0, 64]), sampleCount: 1, channels: 1, sampleRate: 8_000), [])
        XCTAssertEqual(recording.finish(), [0.5, 0.25])
    }

    func testFilteredSpeechMatchesDoublePrecisionReferenceAcrossPacketSizes() throws {
        for (rate, count) in [(22_050, 3_203), (24_000, 3_203), (32_000, 3_203), (44_100, 3_196), (48_000, 3_197), (96_000, 3_191), (192_000, 3_188)] {
            let input = speechLikeInt16(count: rate / 5 + 37, rate: rate)
            let expected = reference(CaptionResampler.floats(fromInt16: input).map(Double.init), rate: rate, count: count)
            let output = try resampledPackets(input, rate: rate, size: input.count)
            XCTAssertEqual(output.count, count, "\(rate)")
            for (actual, value) in zip(output, expected) {
                XCTAssertEqual(Double(actual), value, accuracy: 0.0000005, "\(rate)")
            }
            let rms = sqrt(expected.reduce(0.0) { $0 + $1 * $1 } / Double(count))
            XCTAssertEqual(Double(CaptionResampler.rms(output)), rms, accuracy: 0.000001, "\(rate)")
            for size in [rate / 100 * 2, 6, 2_002] {
                let frames = try resampledPackets(input, rate: rate, size: size)
                XCTAssertTrue(frames.elementsEqual(output) { $0.bitPattern == $1.bitPattern }, "\(rate) / \(size)")
            }
        }
    }
}
