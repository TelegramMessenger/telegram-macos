@testable import ContentDigest
import Foundation
import XCTest

final class KeyAgreementTests: XCTestCase {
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

    private func data(_ hexadecimal: String) -> Data { Data(bytes(hexadecimal)) }
}
