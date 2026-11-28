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
        return try password.withUnsafeBytes { password in
            try salt.withUnsafeBytes { salt in
                try secret.withUnsafeBytes { secret in
                    try associatedData.withUnsafeBytes { associatedData in
                        try HiddenSpaceKDF.argon2id(password: password, salt: salt, secret: secret, associatedData: associatedData, parameters: parameters, length: 32).copyData()
                    }
                }
            }
        }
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
        let first = Data(repeating: 0x0b, count: 22).withUnsafeBytes { ikm in
            hexData("000102030405060708090a0b0c").withUnsafeBytes { salt in
                hexData("f0f1f2f3f4f5f6f7f8f9").withUnsafeBytes { info in
                    HiddenSpaceCrypto.hkdfSHA256(inputKey: ikm, salt: salt, info: info, length: 42).copyData()
                }
            }
        }
        XCTAssertEqual(first, hexData("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))

        let third = Data(repeating: 0x0b, count: 22).withUnsafeBytes { ikm in
            Data().withUnsafeBytes { empty in
                HiddenSpaceCrypto.hkdfSHA256(inputKey: ikm, salt: empty, info: empty, length: 42).copyData()
            }
        }
        XCTAssertEqual(third, hexData("8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8"))
    }

    func testAES256CTRNISTVector() throws {
        let key = hexData("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
        let counter = hexData("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
        let plaintext = hexData("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")
        var output = Data(count: plaintext.count)
        try key.withUnsafeBytes { key in
            try counter.withUnsafeBytes { counter in
                try plaintext.withUnsafeBytes { input in
                    try output.withUnsafeMutableBytes { output in
                        try HiddenSpaceCrypto.aes256CTR(key: key, counter: counter, input: input, output: output)
                    }
                }
            }
        }
        XCTAssertEqual(output, hexData("601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5"))
    }

    func testConstantTimeEqual() {
        let a = Data([1, 2, 3])
        let b = Data([1, 2, 4])
        a.withUnsafeBytes { a in
            XCTAssertTrue(HiddenSpaceCrypto.constantTimeEqual(a, a))
            b.withUnsafeBytes { b in
                XCTAssertFalse(HiddenSpaceCrypto.constantTimeEqual(a, b))
            }
            Data([1, 2]).withUnsafeBytes { shorter in
                XCTAssertFalse(HiddenSpaceCrypto.constantTimeEqual(a, shorter))
            }
        }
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
