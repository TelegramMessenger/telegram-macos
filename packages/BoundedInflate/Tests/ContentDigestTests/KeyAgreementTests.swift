@testable import ContentDigest
import Foundation
import XCTest

final class KeyAgreementTests: XCTestCase {
    func testPublishedProducts() {
        XCTAssertEqual(product(scalar: "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4",
                               u: "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c"),
                       "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552")
        XCTAssertEqual(product(scalar: "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d",
                               u: "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493"),
                       "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957")
    }

    func testPublishedRepeatedProducts() {
        var scalar = "09" + String(repeating: "00", count: 31), u = scalar
        for round in 0..<1000 {
            (scalar, u) = (product(scalar: scalar, u: u), scalar)
            if round == 0 { XCTAssertEqual(scalar, "422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079") }
        }
        XCTAssertEqual(scalar, "684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51")
    }

    func testSecretsRecordedFromTheLibrary() throws {
        let key = try XCTUnwrap(Ed25519.SigningKey(rawRepresentation: data("a9db8e6c03297521c487a1c016684494f5e0f1bb9dfb1d233f05a9ab2e623b9a")))
        let recorded = [
            ("6b0fc70c18a077a63382596bd03531e8ee7c0b46ee37c63abfcbe4f8daf6febc", "d3f9a3fb3a87ef971c6ba2dacf8753d5cb415964ce3e79ee6b74ec7409e1f20d"),
            ("80759e58b93f3b625362aa56dc67ad8e273f03d406ac728c006ae314631b0846", "0c7f74d4fc15fd2754c539251a8a82b0d2c8b0b0e9cfc58bb33b2a58c9e92433"),
            ("ea949b650314370178deb6d7e4439c9b2c4b8fe855114df43e76d109f0485804", "dd0cc5c24c9ddf70b7d954f9281fa11648741d151360b3a68c2357ae40e5d920"),
        ]
        for (publicKey, secret) in recorded {
            XCTAssertEqual(key.sharedSecret(with: data(publicKey)), data(secret))
            var mirrored = data(publicKey)
            mirrored[31] ^= 0x80
            XCTAssertEqual(key.sharedSecret(with: mirrored), data(secret))
        }
    }

    func testBothSidesGetOneSecret() {
        for _ in 0..<20 {
            let first = Ed25519.SigningKey(), second = Ed25519.SigningKey()
            let secret = first.sharedSecret(with: second.publicKey)
            XCTAssertNotNil(secret)
            XCTAssertEqual(secret, second.sharedSecret(with: first.publicKey))
            XCTAssertNotEqual(secret, first.sharedSecret(with: first.publicKey))
        }
    }

    func testKeysWithoutASecretAreRefused() {
        let zeros = String(repeating: "00", count: 30), ones = String(repeating: "ff", count: 30)
        let smallOrder = [
            "01" + zeros + "00", "ee" + ones + "7f", "00" + zeros + "00", "ed" + ones + "7f", "ec" + ones + "7f",
            "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
            "26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05",
        ]
        let key = Ed25519.SigningKey()
        for publicKey in smallOrder.map(data) {
            XCTAssertNil(key.sharedSecret(with: publicKey))
            XCTAssertNil(key.sharedSecret(with: publicKey.dropLast() + [publicKey[31] | 0x80]))
        }
        for count in [0, 31, 33, 64] {
            XCTAssertNil(key.sharedSecret(with: Data(repeating: 7, count: count)))
        }
    }

    private func product(scalar: String, u: String) -> String {
        var scalar = [UInt8](data(scalar))
        scalar[0] &= 248
        scalar[31] = scalar[31] & 127 | 64
        let result = MontgomeryPoint.multiple(of: Curve25519Field(words: Ed25519.littleEndianWords([UInt8](data(u))[...])),
                                              bySecret: Ed25519.littleEndianWords(scalar[...]))
        return SHA256Digest.hexadecimal(result.words.flatMap { word in (0..<8).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })
    }

    private func data(_ hexadecimal: String) -> Data {
        let digits = hexadecimal.compactMap(\.hexDigitValue)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })
    }
}
