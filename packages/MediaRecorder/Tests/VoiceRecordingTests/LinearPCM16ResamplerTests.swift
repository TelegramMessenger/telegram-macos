@testable import VoiceRecording
import XCTest

final class LinearPCM16ResamplerTests: XCTestCase {
    func testOneSecondAt44100BecomesOneSecondAt48000AcrossUnevenBuffers() {
        let sine = { (rate: Int) in (0 ..< rate).map { Int16(10000 * sin(2 * .pi * 440 * Double($0) / Double(rate))) } }
        var input = sine(44100)[...]
        var resampler = LinearPCM16Resampler(inputRate: 44100, outputRate: 48000)
        var output: [Int16] = []
        while !input.isEmpty {
            for size in [512, 471, 1024, 3, 1, 256] {
                output += resampler.resample(Array(input.prefix(size)))
                input = input.dropFirst(size)
            }
        }
        XCTAssertEqual(output.count, 47999)
        XCTAssertTrue(zip(output, sine(48000)).allSatisfy { abs(Int($0) - Int($1)) <= 16 })
    }

    func testTwentyMillisecondsFillExactlyOneEncoderPacketAcrossCallbacks() {
        let input = (0 ... 882).map { Int16(($0 - 441) * 20) }
        let expected = (0 ..< 960).map { Int16((Double($0 - 480) * 147 / 8).rounded()) }
        for size in [1, 147, 441, 512, input.count] {
            var resampler = LinearPCM16Resampler(inputRate: 44100, outputRate: 48000)
            let output = stride(from: 0, to: input.count, by: size).flatMap { resampler.resample(Array(input[$0...].prefix(size))) }
            XCTAssertEqual(output.count * 2, recorderEncoderPacketByteCount, "size \(size)")
            XCTAssertTrue(output == expected, "size \(size)")
        }
    }

    func testBytesAreLittleEndianSigned16() {
        var resampler = LinearPCM16Resampler(inputRate: 48000, outputRate: 48000)
        let output = resampler.resample(pcm16Bytes: [0x10, 0x00, 0xF0, 0xFF, 0x00, 0x80])
        XCTAssertEqual(output, [0x10, 0x00, 0xF0, 0xFF])
    }
}
