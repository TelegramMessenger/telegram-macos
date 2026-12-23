import LottieFrameStorage
import XCTest

final class LottieChromaTests: XCTestCase {
    func testByteTableKeepsNeutralAndRoundsHalfAwayFromZero() {
        let lookup = LottieChroma.byteTable(saturation: 0.5)
        XCTAssertEqual(lookup.count, 256)
        XCTAssertEqual([lookup[0], lookup[1], lookup[127], lookup[128], lookup[129], lookup[255]], [64, 65, 128, 128, 129, 192])
        XCTAssertEqual(LottieChroma.byteTable(saturation: 0), [UInt8](repeating: 128, count: 256))
        XCTAssertEqual(LottieChroma.byteTable(saturation: 1), Array(UInt8.min...UInt8.max))
    }

    func testTablesMatchTheOriginalRoundingForEveryStorageValue() {
        for saturation in [0.0, 0.125, 0.3, 0.5, 0.99, 1.0, 1.2, 2.0] {
            let bytes = LottieChroma.byteTable(saturation: saturation)
            for value in 0 ..< 256 {
                let scaled = 128 + (Double(value) - 128) * saturation
                XCTAssertEqual(bytes[value], UInt8(clamping: Int(scaled.rounded())))
            }
            let lookup = LottieChroma(saturation: saturation)
            for sample in UInt16.min...UInt16.max {
                let centered = (Double(sample) - 32768) * saturation
                let expected = UInt16(max(0, min(65535, (32768 + centered).rounded()))) & 0xFFC0
                XCTAssertEqual(lookup.wide(sample), expected)
            }
        }
    }

    func testPaddingBitsMayAffectRoundingBeforeMasking() {
        let lookup = LottieChroma(saturation: 0.5)
        XCTAssertEqual(lookup.wide(0x8040), 0x8000)
        XCTAssertEqual(lookup.wide(0x807F), 0x8040)
        XCTAssertEqual(lookup.wide(0x8000), 0x8000)
    }
}
