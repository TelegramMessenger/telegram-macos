#if os(Linux)
import XCTest
@testable import MediaDecodeServer

final class PortableMediaDecoderTests: XCTestCase {
    private func reference(_ samples: [UInt8]) -> [UInt8] {
        stride(from: 0, to: samples.count, by: 2).map { UInt8(min(255, Int(samples[$0 + 1]) + Int(samples[$0] >> 7))) }
    }

    func testEverySampleOfTwoBytesIsRoundedToEightBits() {
        let samples = (0 ... UInt16.max).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }
        XCTAssertEqual(PortableMediaDecoder.eightBits(samples), reference(samples))
        XCTAssertEqual(PortableMediaDecoder.eightBits([0x7F, 0x10, 0x80, 0x10, 0xC0, 0xFF, 0, 0]), [0x10, 0x11, 0xFF, 0])
    }

    func testEveryLengthKeepsItsLastSamples() {
        for count in 0 ... 200 {
            let samples = (0 ..< count * 2).map { UInt8(truncatingIfNeeded: ($0 + count) * 167) }
            XCTAssertEqual(PortableMediaDecoder.eightBits(samples), reference(samples), "\(count)")
        }
    }
}
#endif
