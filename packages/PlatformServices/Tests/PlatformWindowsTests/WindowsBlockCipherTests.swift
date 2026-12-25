import Foundation
import PlatformServices
import XCTest
@testable import PlatformWindows

final class WindowsBlockCipherTests: XCTestCase {
    private final class FakeBlockCipherHost: WindowsBlockCipherHost {
        var encryptResult: Data?
        var decryptResult: Data?
        var encryptCalls: [(data: Data, key: Data, vector: Data)] = []
        var decryptCalls: [(data: Data, key: Data, vector: Data)] = []

        func encrypt(_ data: Data, key: Data, vector: Data) -> Data? {
            encryptCalls.append((data, key, vector))
            return encryptResult
        }

        func decrypt(_ data: Data, key: Data, vector: Data) -> Data? {
            decryptCalls.append((data, key, vector))
            return decryptResult
        }
    }

    func testValidationRejectsInvalidKeyIVAndDecryptSizesBeforeCallingHost() {
        let host = FakeBlockCipherHost()
        host.encryptResult = Data([0xAA])
        host.decryptResult = Data([0xBB])
        let cipher = WindowsBlockCipher(host: host)

        let validKey = Data(0 ..< 32)
        let validIV = Data(100 ..< 116)
        let validBlock = Data(0 ..< 16)

        for keyCount in [0, 16, 24, 31, 33, 64] {
            let badKey = Data(repeating: 1, count: keyCount)
            XCTAssertNil(cipher.encrypt(validBlock, key: badKey, vector: validIV))
            XCTAssertNil(cipher.decrypt(validBlock, key: badKey, vector: validIV))
        }
        for ivCount in [0, 8, 12, 15, 17, 32] {
            let badIV = Data(repeating: 2, count: ivCount)
            XCTAssertNil(cipher.encrypt(validBlock, key: validKey, vector: badIV))
            XCTAssertNil(cipher.decrypt(validBlock, key: validKey, vector: badIV))
        }

        XCTAssertNil(cipher.decrypt(Data(), key: validKey, vector: validIV))
        for badCount in [1, 15, 17, 31, 33] {
            XCTAssertNil(cipher.decrypt(Data(repeating: 3, count: badCount), key: validKey, vector: validIV))
        }

        XCTAssertTrue(host.encryptCalls.isEmpty)
        XCTAssertTrue(host.decryptCalls.isEmpty)
    }

    func testDelegatesValidCallsAndPropagatesHostFailure() {
        let host = FakeBlockCipherHost()
        let cipher = WindowsBlockCipher(host: host)
        let key = Data(0 ..< 32)
        let iv = Data(100 ..< 116)
        let plain = Data([1, 2, 3])
        let block = Data(0 ..< 16)

        XCTAssertNil(cipher.encrypt(Data(), key: key, vector: iv))
        XCTAssertNil(cipher.encrypt(plain, key: key, vector: iv))
        XCTAssertNil(cipher.decrypt(block, key: key, vector: iv))
        XCTAssertEqual(host.encryptCalls.count, 2)
        XCTAssertEqual(host.decryptCalls.count, 1)
        XCTAssertEqual(host.encryptCalls[0].data, Data())
        XCTAssertEqual(host.encryptCalls[1].data, plain)
        XCTAssertEqual(host.decryptCalls[0].data, block)

        let expectedEncrypted = Data(repeating: 0x10, count: 16)
        let expectedDecrypted = Data([0x42])
        host.encryptResult = expectedEncrypted
        host.decryptResult = expectedDecrypted

        XCTAssertEqual(cipher.encrypt(plain, key: key, vector: iv), expectedEncrypted)
        XCTAssertEqual(cipher.decrypt(block, key: key, vector: iv), expectedDecrypted)
        XCTAssertEqual(host.encryptCalls.count, 3)
        XCTAssertEqual(host.encryptCalls[2].key, key)
        XCTAssertEqual(host.encryptCalls[2].vector, iv)
        XCTAssertEqual(host.decryptCalls.count, 2)
        XCTAssertEqual(host.decryptCalls[1].key, key)
        XCTAssertEqual(host.decryptCalls[1].vector, iv)
    }

    #if os(Windows)
    func testMatchesTheExampleOfSP80038A() throws {
        let cipher = WindowsBlockCipher()
        let key = try XCTUnwrap(Data(base64Encoded: "YD3rEBXKcb4rc67whX13gR81LAc7YQjXLZgQowkU3/Q="))
        let vector = Data(0 ..< 16)
        let plain = try XCTUnwrap(Data(base64Encoded: "a8G+4i5An5bpPX4Rc5MXKq4tilceA6ycnrdvrEWvjlEwyBxGo1zkEeX7wRkaClLv9p8kRd9PmxetK0F75mw3EA=="))
        let secret = try XCTUnwrap(cipher.encrypt(plain, key: key, vector: vector))
        XCTAssertEqual(secret.dropLast(16).base64EncodedString(), "9YxMBNbl8bp3nqv7X3v71pz8TpZ+24CNZ593e8ZwLH058jNpqdm6z6Uw4mMEIxRhsusF4sOb6fzabBkHjGqdGw==")
        XCTAssertEqual(cipher.decrypt(secret, key: key, vector: vector), plain)
    }

    func testPaddedLengthsGiveTheBytesOfOpenSSL() throws {
        let cipher = WindowsBlockCipher()
        let key = Data(0 ..< 32)
        let vector = Data(100 ..< 116)
        let secrets: [(UInt8, String)] = [
            (0, "95X26IAv0VGgIaQRUNSraQ=="),
            (1, "J8ecI/PIUGUhGJmVDtT55g=="),
            (15, "H2G+I5xdDKvlaTdCVtwYag=="),
            (16, "G03RMqTIQKMpMWSfCOnAQphbH7XnTiwOCxGyK5wKuh0="),
            (17, "G03RMqTIQKMpMWSfCOnAQhG1A2UQr3a1KWhuLxPR/oc="),
        ]
        for (count, text) in secrets {
            let plain = Data(0 ..< count)
            let secret = try XCTUnwrap(Data(base64Encoded: text))
            XCTAssertEqual(cipher.encrypt(plain, key: key, vector: vector), secret)
            XCTAssertEqual(cipher.decrypt(secret, key: key, vector: vector), plain)
            XCTAssertNil(cipher.decrypt(secret.dropLast(), key: key, vector: vector))
        }
        XCTAssertNil(cipher.decrypt(Data(), key: key, vector: vector))
        XCTAssertNil(cipher.encrypt(Data(), key: key.dropLast(), vector: vector))
        XCTAssertNil(cipher.encrypt(Data(), key: key, vector: vector.dropLast()))
    }

    func testLargeMultiBlockRoundTripAndRepeatedKeyIVReuse() throws {
        let cipher = WindowsBlockCipher()
        let key = Data((0 ..< 32).map { UInt8($0 &* 7 &+ 3) })
        let vector = Data((0 ..< 16).map { UInt8($0 &* 13 &+ 5) })

        for size in [4096, 4097, 65536] {
            let plain = Data((0 ..< size).map { UInt8(($0 &* 31 &+ 17) & 0xff) })
            let first = try XCTUnwrap(cipher.encrypt(plain, key: key, vector: vector))
            let second = try XCTUnwrap(cipher.encrypt(plain, key: key, vector: vector))
            XCTAssertEqual(first, second)
            XCTAssertEqual(first.count, size + (16 - (size % 16)))
            XCTAssertEqual(cipher.decrypt(first, key: key, vector: vector), plain)
            XCTAssertEqual(cipher.decrypt(second, key: key, vector: vector), plain)
        }
    }

    func testTamperingWrongKeyAndInvalidInputsFailCleanly() throws {
        let cipher = WindowsBlockCipher()
        let key = Data(0 ..< 32)
        let vector = Data(100 ..< 116)
        let plain = Data("hello world aes-256-cbc pkcs7 padding check!".utf8)
        let secret = try XCTUnwrap(cipher.encrypt(plain, key: key, vector: vector))

        var flippedLast = secret
        flippedLast[flippedLast.count - 1] ^= 0x01
        XCTAssertNil(cipher.decrypt(flippedLast, key: key, vector: vector))

        var flippedPreviousBlock = secret
        flippedPreviousBlock[flippedPreviousBlock.count - 17] ^= 0xff
        XCTAssertNil(cipher.decrypt(flippedPreviousBlock, key: key, vector: vector))

        var flippedMiddle = secret
        flippedMiddle[0] ^= 0x80
        let decryptedMiddle = cipher.decrypt(flippedMiddle, key: key, vector: vector)
        XCTAssertNotEqual(decryptedMiddle, plain)

        var wrongKey = key
        wrongKey[0] ^= 0x01
        XCTAssertNil(cipher.decrypt(secret, key: wrongKey, vector: vector))

        var wrongIV = vector
        wrongIV[0] ^= 0x01
        let decryptedWrongIV = cipher.decrypt(secret, key: key, vector: wrongIV)
        XCTAssertNotEqual(decryptedWrongIV, plain)

        for keyCount in [0, 16, 31, 33] {
            let badKey = Data(repeating: 0x05, count: keyCount)
            XCTAssertNil(cipher.encrypt(plain, key: badKey, vector: vector))
            XCTAssertNil(cipher.decrypt(secret, key: badKey, vector: vector))
        }
        for ivCount in [0, 15, 17] {
            let badIV = Data(repeating: 0x09, count: ivCount)
            XCTAssertNil(cipher.encrypt(plain, key: key, vector: badIV))
            XCTAssertNil(cipher.decrypt(secret, key: key, vector: badIV))
        }
        XCTAssertNil(cipher.decrypt(secret.dropLast(1), key: key, vector: vector))
        XCTAssertNil(cipher.decrypt(secret.prefix(15), key: key, vector: vector))
        XCTAssertNil(cipher.decrypt(Data(), key: key, vector: vector))
    }
    #endif
}
