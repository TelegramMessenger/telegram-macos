import ContentDigest
import Foundation
import XCTest

final class KeyAgreementTests: XCTestCase {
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
        let key = Ed25519.SigningKey()
        XCTAssertNil(key.sharedSecret(with: Data([1] + [UInt8](repeating: 0, count: 31))))
        for count in [0, 31, 33, 64] {
            XCTAssertNil(key.sharedSecret(with: Data(repeating: 7, count: count)))
        }
    }
}
