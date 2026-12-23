import XCTest
@testable import ContentDigest

final class AES256Tests: XCTestCase {
    func testAES256FIPS197Vector() throws {
        let key = [UInt8](0 ..< 32)
        let block = (0 ..< 16).map { UInt8($0 * 0x11) }
        var output = [UInt8](repeating: 0, count: 16)
        AES256(key: key).applyCounterMode(counter: block, input: output, output: &output)
        XCTAssertEqual(SHA256Digest.hexadecimal(output), "8ea2b7ca516745bfeafc49904b496089")
    }

    func testByteSubstitutionMatchesItsDefinition() {
        func multiply(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 {
            var lhs = lhs, product: UInt8 = 0
            for bit in 0 ..< 8 {
                if rhs >> UInt8(bit) & 1 == 1 { product ^= lhs }
                lhs = (lhs << 1) ^ (lhs >> 7 == 1 ? 0x1b : 0)
            }
            return product
        }
        for start in stride(from: 0, to: 256, by: BitSlicedBlocks.byteCount) {
            let input = (start ..< start + BitSlicedBlocks.byteCount).map { UInt8($0) }
            var output = input
            var blocks = BitSlicedBlocks(bytes: input)
            blocks.substituteBytes()
            blocks.write(to: &output)
            let expected = input.map { byte -> UInt8 in
                let inverse = (1 ... 255).map { UInt8($0) }.first { multiply(byte, $0) == 1 } ?? 0
                return (0 ..< 5).reduce(0x63) { $0 ^ (inverse << UInt8($1) | UInt8(truncatingIfNeeded: UInt16(inverse) >> UInt16(8 - $1))) }
            }
            XCTAssertEqual(output, expected)
        }
    }

    func testCounterCarriesThroughItsLastEightBytes() {
        let cipher = AES256(key: [UInt8](0 ..< 32))
        let zeros = [UInt8](repeating: 0, count: 96)
        var stream = zeros
        cipher.applyCounterMode(counter: [UInt8](repeating: 0xff, count: 15) + [0xfe], input: zeros, output: &stream)
        var wrapped = [UInt8](repeating: 0, count: 64)
        cipher.applyCounterMode(counter: [UInt8](repeating: 0xff, count: 8) + [UInt8](repeating: 0, count: 8), input: Array(zeros.prefix(64)), output: &wrapped)
        XCTAssertEqual(Array(stream.suffix(64)), wrapped)
    }

    func testSharedEntryMatchesThePortableCipherAndRejectsWrongSizes() {
        let key = (0 ..< 32).map { UInt8($0 * 7) }, counter = [UInt8](repeating: 0xff, count: 15) + [0xfd]
        for count in Array(0 ... 130) + [4_099] {
            let input = (0 ..< count + 5).map { UInt8(truncatingIfNeeded: $0 &* 31) }
            var portable = [UInt8](repeating: 0, count: count), shared = portable
            AES256(key: key).applyCounterMode(counter: counter, input: Array(input[0 ..< count]), output: &portable)
            XCTAssertTrue(AES256.applyCounterMode(key: key, counter: counter, input: input, count: count, output: &shared))
            XCTAssertEqual(shared, portable, "count \(count)")
        }
        var output = [UInt8](repeating: 0, count: 4)
        XCTAssertFalse(AES256.applyCounterMode(key: Array(key.dropLast()), counter: counter, input: [1], count: 1, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: [1], input: [1], count: 1, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: counter, input: [1], count: 2, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: counter, input: [1, 2, 3, 4, 5], count: 5, output: &output))
        XCTAssertFalse(AES256.applyCounterMode(key: key, counter: counter, input: [1], count: -1, output: &output))
    }
}
