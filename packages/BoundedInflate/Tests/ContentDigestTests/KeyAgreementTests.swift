import ContentDigest
import Foundation
import XCTest

final class KeyAgreementTests: XCTestCase {
    func testKeysWithoutASecretAreRefused() {
        let key = Ed25519.SigningKey()
        XCTAssertNil(key.sharedSecret(with: Data([1] + [UInt8](repeating: 0, count: 31))))
        for count in [0, 31, 33, 64] {
            XCTAssertNil(key.sharedSecret(with: Data(repeating: 7, count: count)))
        }
    }
}
