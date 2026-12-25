import ContentDigest
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxBlockCipherTests: XCTestCase {
    private let key = LinuxBlockCipherTests.hex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
    private let iv = Data(0 ..< 16)

    private static func hex(_ text: String) -> Data {
        let digits = text.compactMap(\.hexDigitValue)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) })
    }

    private func encryptRaw(_ bytes: [UInt8], key: Data? = nil, iv: Data? = nil) -> Data {
        Data(AES256BlockChain(key: [UInt8](key ?? self.key)).encrypt(bytes, vector: [UInt8](iv ?? self.iv)))
    }

    func testMatchesOpenSSLAndSP80038AVectors() {
        let cipher: PlatformBlockCipher = LinuxBlockCipher()
        let cases: [(Data, Data)] = [
            (Data(), Self.hex("7e9248e5d829ca7593f0c549db2f5b8c")),
            (Data([0x41]), Self.hex("6a25d28d7977f0fd2b884ed22ad37f95")),
            (Data(1 ..< 16), Self.hex("f989480d3e67623eef67835cdb1310a8")),
            (Data(1 ..< 17), Self.hex("258816364f93d7b76b41e61b20f00beb3d12ec3e531c65fff9bc53684adda0ff")),
            (Data(1 ..< 18), Self.hex("258816364f93d7b76b41e61b20f00bebfde699989fb7d8d94ccf51ec3f19ba53")),
            (Self.hex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710"),
             Self.hex("f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b3f461796d6b0d6b2e0c2a72b4d80e644")),
        ]
        for (plain, expected) in cases {
            let sealed = cipher.encrypt(plain, key: key, vector: iv)
            XCTAssertEqual(sealed, expected, "encrypt len=\(plain.count)")
            XCTAssertEqual(cipher.decrypt(expected, key: key, vector: iv), plain, "decrypt len=\(plain.count)")
        }
    }

    func testRoundTripsVariousLengthsAndRepeatedReuse() {
        let cipher = LinuxBlockCipher()
        for count in [0, 1, 7, 15, 16, 17, 31, 32, 33, 256, 4096, 4097, 65536] {
            let plain = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) })
            let first = cipher.encrypt(plain, key: key, vector: iv)
            let second = cipher.encrypt(plain, key: key, vector: iv)
            XCTAssertEqual(first, second, "reuse len=\(count)")
            XCTAssertEqual(cipher.decrypt(first ?? Data(), key: key, vector: iv), plain, "roundtrip len=\(count)")
        }
        let otherKey = Data((0 ..< 32).map { UInt8($0 ^ 0x5a) })
        let otherIV = Data((0 ..< 16).map { UInt8($0 ^ 0xa5) })
        let sample = Data("telegram".utf8)
        let sealed = cipher.encrypt(sample, key: otherKey, vector: otherIV)
        XCTAssertEqual(cipher.decrypt(sealed ?? Data(), key: otherKey, vector: otherIV), sample)
        XCTAssertNil(cipher.decrypt(sealed ?? Data(), key: key, vector: otherIV))
        XCTAssertNil(cipher.decrypt(sealed ?? Data(), key: otherKey, vector: iv))
    }

    func testRejectsInvalidKeyVectorAndCiphertextLengths() {
        let cipher = LinuxBlockCipher()
        let sample = Data("hello".utf8)
        let valid = cipher.encrypt(sample, key: key, vector: iv) ?? Data()
        for badKeyLength in [0, 16, 24, 31, 33] {
            let badKey = Data(repeating: 1, count: badKeyLength)
            XCTAssertNil(cipher.encrypt(sample, key: badKey, vector: iv))
            XCTAssertNil(cipher.decrypt(valid, key: badKey, vector: iv))
        }
        for badIVLength in [0, 12, 15, 17, 32] {
            let badIV = Data(repeating: 2, count: badIVLength)
            XCTAssertNil(cipher.encrypt(sample, key: key, vector: badIV))
            XCTAssertNil(cipher.decrypt(valid, key: key, vector: badIV))
        }
        for badLen in [0, 1, 15, 17, 31, 33] {
            XCTAssertNil(cipher.decrypt(Data(repeating: 0, count: badLen), key: key, vector: iv))
        }
    }

    func testValidatesPKCS7PaddingStrictly() {
        let cipher = LinuxBlockCipher()
        let validOne = encryptRaw(Array(0 ..< 15) + [1])
        XCTAssertEqual(cipher.decrypt(validOne, key: key, vector: iv), Data(0 ..< 15))
        let validFull = encryptRaw([UInt8](repeating: 16, count: 16))
        XCTAssertEqual(cipher.decrypt(validFull, key: key, vector: iv), Data())
        let invalidBlocks: [[UInt8]] = [
            Array(0 ..< 15) + [0],
            Array(0 ..< 15) + [17],
            [UInt8](repeating: 255, count: 16),
            Array(0 ..< 14) + [0x01, 0x02],
            Array(0 ..< 13) + [0x00, 0x03, 0x03],
            Array(0 ..< 12) + [0x04, 0x04, 0x00, 0x04],
        ]
        for bad in invalidBlocks {
            XCTAssertNil(cipher.decrypt(encryptRaw(bad), key: key, vector: iv))
        }
        var oneBitFlipped = [UInt8](repeating: 16, count: 16)
        oneBitFlipped[0] = 15
        XCTAssertNil(cipher.decrypt(encryptRaw(oneBitFlipped), key: key, vector: iv))
        var tampered = cipher.encrypt(Data("message payload".utf8), key: key, vector: iv) ?? Data()
        tampered[tampered.count - 1] ^= 0x01
        XCTAssertNil(cipher.decrypt(tampered, key: key, vector: iv))
    }
}
