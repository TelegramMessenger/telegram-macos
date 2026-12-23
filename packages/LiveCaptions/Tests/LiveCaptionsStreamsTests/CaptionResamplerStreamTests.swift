import XCTest
import LiveCaptions

final class CaptionResamplerStreamTests: XCTestCase {
    private func tone(frequency: Double, rate: Double, count: Int) -> [Float] {
        (0 ..< count).map { Float(0.8 * sin(2 * Double.pi * frequency * Double($0) / rate)) }
    }

    private func crossings(_ samples: [Float]) -> Int {
        zip(samples, samples.dropFirst()).count { ($0.0 <= 0 && $0.1 > 0) || ($0.0 >= 0 && $0.1 < 0) }
    }

    func testChunkedProcessingMatchesWholeProcessing() {
        let input = tone(frequency: 440, rate: 48_000, count: 4_800)
        var whole = CaptionResampler(inputRate: 48_000)!
        let reference = whole.process(input)
        var chunked = CaptionResampler(inputRate: 48_000)!
        var output: [Float] = []
        var start = 0
        for size in [1, 7, 300, 113, 1_024, 2_048, 1] where start < input.count {
            let end = min(start + size, input.count)
            output.append(contentsOf: chunked.process(Array(input[start ..< end])))
            start = end
        }
        if start < input.count {
            output.append(contentsOf: chunked.process(Array(input[start...])))
        }
        XCTAssertEqual(output, reference)
    }

    func testDownsamplingKeepsTheTone() {
        var resampler = CaptionResampler(inputRate: 48_000)!
        let output = resampler.process(tone(frequency: 440, rate: 48_000, count: 48_000))
        XCTAssertTrue(abs(output.count - 15_984) <= 16)
        XCTAssertTrue((864 ... 896).contains(crossings(output)))
    }

    func testUpsamplingDoublesTheCount() {
        var resampler = CaptionResampler(inputRate: 8_000)!
        let output = resampler.process(tone(frequency: 440, rate: 8_000, count: 8_000))
        XCTAssertTrue(abs(output.count - 15_999) <= 16)
    }

    func testPassthroughAtTheOutputRate() {
        var resampler = CaptionResampler(inputRate: 16_000)!
        let input = tone(frequency: 440, rate: 16_000, count: 1_600)
        XCTAssertEqual(resampler.process(input), input)
    }

    func testRateLimits() {
        XCTAssertNil(CaptionResampler(inputRate: 7_999))
        XCTAssertNil(CaptionResampler(inputRate: 192_001))
        XCTAssertNotNil(CaptionResampler(inputRate: 8_000))
        XCTAssertNotNil(CaptionResampler(inputRate: 192_000))
    }
}
