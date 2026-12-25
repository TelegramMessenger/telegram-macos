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

    func testEveryBlockOfALongStreamBelongsToItsCounter() {
        let cipher = AES256(key: (0 ..< 32).map { UInt8($0 * 5 + 1) }), zeros = [UInt8](repeating: 0, count: 16)
        for last in [0, 3, 250] as [UInt8] {
            let head = (0 ..< 8).map { UInt8($0 * 17) }
            var stream = [UInt8](repeating: 0, count: 40 * 16)
            cipher.applyCounterMode(counter: head + [UInt8](repeating: 0xff, count: 7) + [last], input: stream, output: &stream)
            for block in 0 ..< 40 {
                let low = (UInt64.max - 0xff + UInt64(last)) &+ UInt64(block)
                let tail = (0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: low >> UInt64($0 * 8)) }
                var single = zeros
                cipher.applyCounterMode(counter: head + tail, input: zeros, output: &single)
                XCTAssertEqual(Array(stream[block * 16 ..< block * 16 + 16]), single, "block \(block) after \(last)")
            }
        }
    }

    func testEveryLengthIsAPrefixAndLeavesTheRestOfTheOutput() {
        let cipher = AES256(key: [UInt8](32 ..< 64)), counter = [UInt8](100 ..< 116)
        let input = (0 ..< 600).map { UInt8(truncatingIfNeeded: $0 &* 13) }
        var whole = input
        cipher.applyCounterMode(counter: counter, input: input, output: &whole)
        for count in Array(0 ... 40) + Array(250 ... 262) + [511, 512, 513, 599] {
            var output = [UInt8](repeating: 0xa5, count: 600)
            cipher.applyCounterMode(counter: counter, input: Array(input.prefix(count)), output: &output)
            XCTAssertEqual(output, Array(whole.prefix(count)) + [UInt8](repeating: 0xa5, count: 600 - count), "count \(count)")
        }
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

    func testBitSlicedInverseRoundOperations() {
        let input = (0 ..< BitSlicedBlocks.byteCount).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 13) }
        var output = [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount)

        var shifted = BitSlicedBlocks(bytes: input)
        shifted.shiftRows()
        shifted.invertShiftRows()
        shifted.write(to: &output)
        XCTAssertEqual(output, input)

        var mixed = BitSlicedBlocks(bytes: input)
        mixed.mixColumns()
        mixed.invertMixColumns()
        mixed.write(to: &output)
        XCTAssertEqual(output, input)

        var substituted = BitSlicedBlocks(bytes: input)
        substituted.substituteBytes()
        substituted.invertSubstituteBytes()
        substituted.write(to: &output)
        XCTAssertEqual(output, input)
    }

    func testBitSlicedSingleMatchesMultiBlockLaneZero() {
        let patterns: [[UInt8]] = [
            [UInt8](repeating: 0x00, count: 16),
            [UInt8](repeating: 0xff, count: 16),
            (0 ..< 16).map { UInt8($0 * 0x11) },
            (0 ..< 16).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 13) },
        ]
        let cipher = AES256(key: (0 ..< 32).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 5) })
        let singleKeys = cipher.roundKeys.map(\.lane0)
        for pattern in patterns {
            let padded = pattern + [UInt8](repeating: 0xa5, count: BitSlicedBlocks.byteCount - 16)
            func roundTrip(_ applySingle: (inout BitSlicedSingle) -> Void, _ applyBlocks: (inout BitSlicedBlocks) -> Void) {
                var single = BitSlicedSingle(singleBlock: AES256.word(pattern, at: 0), AES256.word(pattern, at: 8))
                var blocks = BitSlicedBlocks(bytes: padded)
                applySingle(&single)
                applyBlocks(&blocks)
                let (w0, w1) = single.finishSingleBlock()
                var singleBytes = [UInt8](repeating: 0, count: 16)
                AES256.storeWord(w0, to: &singleBytes, at: 0)
                AES256.storeWord(w1, to: &singleBytes, at: 8)
                var multiBytes = [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount)
                blocks.write(to: &multiBytes)
                XCTAssertEqual(singleBytes, Array(multiBytes.prefix(16)))
            }
            roundTrip({ $0.substituteBytes() }, { $0.substituteBytes() })
            roundTrip({ $0.substituteBytes(); $0.shiftRows() }, { $0.substituteBytes(); $0.shiftRows() })
            roundTrip({ $0.substituteBytes(); $0.shiftRows(); $0.mixColumns() }, { $0.substituteBytes(); $0.shiftRows(); $0.mixColumns() })
            roundTrip(
                { AES256.encrypt(&$0, roundKeys: singleKeys) },
                { AES256.encrypt(&$0, roundKeys: cipher.roundKeys) }
            )
        }
    }
}
