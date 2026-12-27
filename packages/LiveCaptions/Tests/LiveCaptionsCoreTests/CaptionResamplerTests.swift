import XCTest
@testable import LiveCaptions

private func tone(frequency: Double, rate: Int, seconds: Double, amplitude: Double) -> [Float] {
    let count = Int(Double(rate) * seconds)
    return (0 ..< count).map { Float(amplitude * sin(2 * Double.pi * frequency * Double($0) / Double(rate))) }
}

private func int16(_ samples: [Float]) -> Data {
    var values = samples.map { Int16(max(-32_768, min(32_767, ($0 * 32_768).rounded()))) }
    return Data(bytes: &values, count: values.count * 2)
}

extension CaptionResampler {
    static func floats(fromInt16 data: Data) -> [Float] { CaptionResampler(inputRate: outputRate)!.process(int16: data) }
    func process(_ samples: [Float]) -> [Float] { process(int16: int16(samples)) }
}

func loudness(_ samples: ArraySlice<Float>) -> Double {
    (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
}

final class CaptionResamplerTests: XCTestCase {
    func testUnevenChunksPreserveFilterHistoryAndPhase() throws {
        for rate in [8_000, 16_000, 44_100, 48_000, 192_000] {
            let input = tone(frequency: 700, rate: rate, seconds: 0.1, amplitude: 0.3)
            let whole = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let expected = whole.process(input)
            let chunked = try XCTUnwrap(CaptionResampler(inputRate: rate))
            var output: [Float] = []
            var offset = 0
            for size in [1, 7, 45, 193, 479, input.count] {
                let end = min(offset + size, input.count)
                output += chunked.process(Array(input[offset ..< end]))
                offset = end
            }
            XCTAssertEqual(output.count, expected.count, "\(rate)")
            for (a, b) in zip(output, expected) {
                XCTAssertEqual(a, b, accuracy: 0.00001, "\(rate)")
            }
        }
    }

    func testFractionalRatesWaitForTheNextInterpolationWindow() throws {
        for (rate, lookahead, expected) in [(44_100, 49, 480), (22_050, 33, 960), (11_025, 1, 1_920)] {
            let input = [Float](repeating: 0.25, count: 3 * 441 + lookahead)
            let whole = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let chunked = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let reference = whole.process(input)
            var output: [Float] = []
            for start in stride(from: 0, to: input.count, by: 441) {
                output += chunked.process(Array(input[start...].prefix(441)))
            }
            XCTAssertEqual(reference.count, expected, "\(rate)")
            XCTAssertEqual(output.count, expected, "\(rate)")
            let nextCount = rate < CaptionResampler.outputRate ? 2 : 1
            XCTAssertEqual(whole.process([0]).count, nextCount, "\(rate)")
            XCTAssertEqual(chunked.process([0]).count, nextCount, "\(rate)")
        }
    }

    func testDecimationKeepsSpeechBandAndRemovesAliases() {
        for rate in [48_000, 32_000, 44_100, 24_000] {
            let speech = self.resample(tone(frequency: 1_000, rate: rate, seconds: 1, amplitude: 0.5), rate: rate)
            XCTAssertEqual(Double(speech.count), 16_000, accuracy: 120, "\(rate)")
            XCTAssertEqual(loudness(speech.dropFirst(400)), 0.5 / 2.0.squareRoot(), accuracy: 0.02, "\(rate)")
            let crossings = zip(speech.dropFirst(400), speech.dropFirst(401)).filter { $0.0 < 0 && $0.1 >= 0 }.count
            XCTAssertEqual(Double(crossings), 1_000 * Double(speech.count - 400) / 16_000, accuracy: 4, "\(rate)")
            if rate >= 32_000 {
                let alias = self.resample(tone(frequency: 11_000, rate: rate, seconds: 1, amplitude: 0.5), rate: rate)
                XCTAssertLessThan(loudness(alias.dropFirst(400)), 0.354 * 0.03, "\(rate)")
            }
        }
    }

    func testChunkedInputMatchesOneShot() {
        let input = tone(frequency: 700, rate: 48_000, seconds: 0.5, amplitude: 0.3)
        let whole = CaptionResampler(inputRate: 48_000)!
        let reference = whole.process(input)
        let chunked = CaptionResampler(inputRate: 48_000)!
        var output: [Float] = []
        var offset = 0
        while offset < input.count {
            let end = min(input.count, offset + 480)
            output.append(contentsOf: chunked.process(Array(input[offset ..< end])))
            offset = end
        }
        XCTAssertEqual(output.count, reference.count)
        XCTAssertEqual(output, reference)
    }

    func testInt16Conversion() {
        XCTAssertEqual(CaptionResampler.floats(fromInt16: int16([0, 0.5, -0.5, -1])), [0, 0.5, -0.5, -1])
    }

    private func resample(_ input: [Float], rate: Int) -> [Float] {
        let resampler = CaptionResampler(inputRate: rate)!, step = rate / 100
        return stride(from: 0, to: input.count, by: step).flatMap { resampler.process(Array(input[$0 ..< min($0 + step, input.count)])) }
    }
}
