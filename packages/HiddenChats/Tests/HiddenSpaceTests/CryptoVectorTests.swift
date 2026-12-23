import XCTest
@testable import HiddenSpace

func hexData(_ hex: String) -> Data {
    let cleaned = hex.filter { !$0.isWhitespace }
    var data = Data(capacity: cleaned.count / 2)
    var index = cleaned.startIndex
    while index < cleaned.endIndex {
        let next = cleaned.index(index, offsetBy: 2)
        data.append(UInt8(cleaned[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

final class CryptoVectorTests: XCTestCase {
    private func argon2id(password: Data, salt: Data, secret: Data = Data(), associatedData: Data = Data(), parameters: HiddenSpaceKDFParameters) throws -> Data {
        return try HiddenSpaceKDF.argon2id(password: [UInt8](password), salt: [UInt8](salt), secret: [UInt8](secret), associatedData: [UInt8](associatedData), parameters: parameters, length: 32).copyData()
    }

    func testArgon2idRFC9106Vector() throws {
        let output = try argon2id(
            password: Data(repeating: 0x01, count: 32),
            salt: Data(repeating: 0x02, count: 16),
            secret: Data(repeating: 0x03, count: 8),
            associatedData: Data(repeating: 0x04, count: 12),
            parameters: HiddenSpaceKDFParameters(memoryKiB: 32, iterations: 3, lanes: 4)
        )
        XCTAssertEqual(output, hexData("0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659"))
    }

    func testArgon2idReferenceVectors() throws {
        let password = Data("password".utf8)
        let salt = Data("somesalt".utf8)
        XCTAssertEqual(
            try argon2id(password: password, salt: salt, parameters: HiddenSpaceKDFParameters(memoryKiB: 256, iterations: 2, lanes: 1)),
            hexData("9dfeb910e80bad0311fee20f9c0e2b12c17987b4cac90c2ef54d5b3021c68bfe")
        )
        XCTAssertEqual(
            try argon2id(password: password, salt: salt, parameters: HiddenSpaceKDFParameters(memoryKiB: 256, iterations: 2, lanes: 2)),
            hexData("6d093c501fd5999645e0ea3bf620d7b8be7fd2db59c20d9fff9539da2bf57037")
        )
        XCTAssertEqual(
            try argon2id(password: password, salt: salt, parameters: HiddenSpaceKDFParameters(memoryKiB: 65536, iterations: 2, lanes: 1)),
            hexData("09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7")
        )
    }

    func testArgon2idRejectsShortSalt() {
        XCTAssertThrowsError(try argon2id(password: Data("password".utf8), salt: Data("short".utf8), parameters: HiddenSpaceKDFParameters(memoryKiB: 64, iterations: 1, lanes: 1)))
    }

    func testHKDFRFC5869Vectors() {
        let ikm = SecretBytes(copyingBytes: [UInt8](repeating: 0x0b, count: 22))
        let first = Data(HiddenSpaceCrypto.hkdfSHA256Bytes(inputKey: ikm, salt: [UInt8](hexData("000102030405060708090a0b0c")), info: [UInt8](hexData("f0f1f2f3f4f5f6f7f8f9")), length: 42))
        XCTAssertEqual(first, hexData("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
        let third = Data(HiddenSpaceCrypto.hkdfSHA256Bytes(inputKey: ikm, salt: [], info: [], length: 42))
        XCTAssertEqual(third, hexData("8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8"))
    }

    func testAES256CTRNISTVector() throws {
        let key = hexData("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
        let counter = hexData("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
        let plaintext = hexData("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")
        var output = [UInt8](repeating: 0, count: plaintext.count)
        try HiddenSpaceCrypto.aes256CTR(key: [UInt8](key), counter: [UInt8](counter), input: [UInt8](plaintext), output: &output)
        XCTAssertEqual(Data(output), hexData("601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5"))
    }

    func testAES256FIPS197Vector() throws {
        let key = [UInt8](0 ..< 32)
        let block = hexData("00112233445566778899aabbccddeeff")
        var output = [UInt8](repeating: 0, count: 16)
        AES256(key: key).applyCounterMode(counter: [UInt8](block), input: output, output: &output)
        XCTAssertEqual(Data(output), hexData("8ea2b7ca516745bfeafc49904b496089"))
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

    func testAES256CTRCarriesThroughTheLastEightCounterBytesLikeCommonCrypto() {
        let cipher = AES256(key: [UInt8](0 ..< 32))
        let zeros = [UInt8](repeating: 0, count: 96)
        var stream = zeros
        cipher.applyCounterMode(counter: [UInt8](repeating: 0xff, count: 15) + [0xfe], input: zeros, output: &stream)
        var wrapped = [UInt8](repeating: 0, count: 64)
        cipher.applyCounterMode(counter: [UInt8](repeating: 0xff, count: 8) + [UInt8](repeating: 0, count: 8), input: Array(zeros.prefix(64)), output: &wrapped)
        XCTAssertEqual(Array(stream.suffix(64)), wrapped)
    }

    func testPortableAES256MatchesThePlatformCipher() throws {
        for length in Array(0 ... 130) + [4096, 65537] {
            var key = [UInt8](repeating: 0, count: 32), counter = [UInt8](repeating: 0, count: 16), input = [UInt8](repeating: 0, count: length)
            try HiddenSpaceCrypto.fillRandom(&key)
            try HiddenSpaceCrypto.fillRandom(&counter)
            try HiddenSpaceCrypto.fillRandom(&input)
            if length % 2 == 0 { counter.replaceSubrange(4 ..< 16, with: repeatElement(0xff, count: 12)) }
            var platform = [UInt8](repeating: 0, count: length + 3), portable = platform
            try HiddenSpaceCrypto.aes256CTR(key: key, counter: counter, input: input, output: &platform)
            AES256(key: key).applyCounterMode(counter: counter, input: input, output: &portable)
            XCTAssertEqual(portable, platform, "length \(length)")
        }
    }

    func testAES256CTRRejectsWrongSizes() {
        var output = [UInt8](repeating: 0, count: 4)
        let key = [UInt8](repeating: 0, count: 32), counter = [UInt8](repeating: 0, count: 16)
        XCTAssertThrowsError(try HiddenSpaceCrypto.aes256CTR(key: Array(key.dropLast()), counter: counter, input: [1], output: &output))
        XCTAssertThrowsError(try HiddenSpaceCrypto.aes256CTR(key: key, counter: [1], input: [1], output: &output))
        XCTAssertThrowsError(try HiddenSpaceCrypto.aes256CTR(key: key, counter: counter, input: [1, 2, 3, 4, 5], output: &output))
    }

    func testConstantTimeEqual() {
        let a: [UInt8] = [1, 2, 3]
        XCTAssertTrue(HiddenSpaceCrypto.constantTimeEqual(a, a))
        XCTAssertFalse(HiddenSpaceCrypto.constantTimeEqual(a, [1, 2, 4]))
        XCTAssertFalse(HiddenSpaceCrypto.constantTimeEqual(a, [1, 2]))
        XCTAssertFalse(HiddenSpaceCrypto.constantTimeEqual(a, []))
        XCTAssertTrue(HiddenSpaceCrypto.constantTimeEqual([], []))
    }

    func testPhraseNormalization() {
        XCTAssertNil(HiddenSpacePhrase.normalize("short"))
        XCTAssertNil(HiddenSpacePhrase.normalize("   seven7   "))
        XCTAssertEqual(HiddenSpacePhrase.normalize("  blue   cat\tjumps \n"), "blue cat jumps")
        XCTAssertEqual(HiddenSpacePhrase.normalize("ﬁsh and ﬁre"), "fish and fire")
        XCTAssertEqual(HiddenSpacePhrase.normalize("Cafe\u{0301} noir"), HiddenSpacePhrase.normalize("Caf\u{00e9} noir"))
        XCTAssertNotEqual(HiddenSpacePhrase.normalize("Blue Cat Jumps"), HiddenSpacePhrase.normalize("blue cat jumps"))
        XCTAssertNil(HiddenSpacePhrase.normalize(String(repeating: "a", count: HiddenSpacePhrase.maximumByteCount + 1)))
    }
}
