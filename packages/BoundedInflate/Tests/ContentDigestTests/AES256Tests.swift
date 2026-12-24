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

    func testChainMatchesThePublishedVectorBothWays() {
        let cipher = AES256(key: hexadecimal("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4"))
        let vector = [UInt8](0 ..< 16)
        let plain = hexadecimal("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710")
        let sealed = hexadecimal("f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b")
        XCTAssertEqual(cipher.encryptChain(plain, vector: vector), sealed)
        XCTAssertEqual(cipher.decryptChain(sealed, vector: vector), plain)
    }

    func testChainOpensEveryLengthItSealed() {
        let cipher = AES256(key: (0 ..< 32).map { UInt8($0 * 7 + 5) }), vector = [UInt8](repeating: 0x5a, count: 16)
        for blocks in 0 ... 20 {
            let plain = (0 ..< blocks * 16).map { UInt8(truncatingIfNeeded: $0 * 31 + blocks) }
            let sealed = cipher.encryptChain(plain, vector: vector)
            XCTAssertEqual(sealed?.count, plain.count)
            XCTAssertEqual(sealed.flatMap { cipher.decryptChain($0, vector: vector) }, plain, "\(blocks) blocks")
        }
    }

    func testChainRefusesPartialBlocksAndShortVectors() {
        let cipher = AES256(key: [UInt8](0 ..< 32)), vector = [UInt8](repeating: 0, count: 16)
        XCTAssertNil(cipher.encryptChain([1], vector: vector))
        XCTAssertNil(cipher.decryptChain([UInt8](repeating: 0, count: 17), vector: vector))
        XCTAssertNil(cipher.encryptChain(vector, vector: [0]))
        XCTAssertNil(cipher.decryptChain(vector, vector: []))
    }

    func testInverseRoundStepsUndoTheForwardOnes() {
        for start in stride(from: 0, to: 256, by: BitSlicedBlocks.byteCount) {
            let input = (start ..< start + BitSlicedBlocks.byteCount).map { UInt8($0) }
            var output = [UInt8](repeating: 0, count: input.count)
            var blocks = BitSlicedBlocks(bytes: input)
            blocks.substituteBytes()
            blocks.shiftRows()
            blocks.mixColumns()
            blocks.invertColumnMix()
            blocks.invertRowShift()
            blocks.invertSubstitution()
            blocks.write(to: &output)
            XCTAssertEqual(output, input)
        }
    }

    private func hexadecimal(_ text: String) -> [UInt8] {
        let digits = text.compactMap(\.hexDigitValue)
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
    }
}
