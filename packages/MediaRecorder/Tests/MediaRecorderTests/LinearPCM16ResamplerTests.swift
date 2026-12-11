import Foundation
@testable import MediaRecorder
import XCTest

final class LinearPCM16ResamplerTests: XCTestCase {
    private func sine(rate: Int, seconds: Double) -> [Int16] {
        let count = Int(Double(rate) * seconds)
        return (0 ..< count).map { Int16(10000 * sin(2 * .pi * 440 * Double($0) / Double(rate))) }
    }

    func testOneSecondAt44100BecomesOneSecondAt48000AcrossUnevenBuffers() {
        let input = sine(rate: 44100, seconds: 1)
        var resampler = LinearPCM16Resampler(inputRate: 44100, outputRate: 48000)
        let sizes = [512, 471, 1024, 3, 1, 256]
        var output: [Int16] = []
        var offset = 0
        var chunk = 0
        while offset < input.count {
            let count = min(sizes[chunk % sizes.count], input.count - offset)
            output += resampler.resample(Array(input[offset ..< offset + count]))
            offset += count
            chunk += 1
        }
        XCTAssertEqual(output.count, 48000, accuracy: 2)
        let expected = sine(rate: 48000, seconds: 1)
        for index in 0 ..< min(output.count, expected.count) {
            XCTAssertLessThanOrEqual(abs(Int(output[index]) - Int(expected[index])), 16)
        }
    }

    func testBytesAreLittleEndianSigned16() {
        var resampler = LinearPCM16Resampler(inputRate: 48000, outputRate: 48000)
        let output = resampler.resample(pcm16: Data([0x10, 0x00, 0xF0, 0xFF, 0x00, 0x80]))
        XCTAssertEqual([UInt8](output), [0x10, 0x00, 0xF0, 0xFF])
    }
}
