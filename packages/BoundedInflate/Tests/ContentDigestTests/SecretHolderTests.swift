@testable import ContentDigest
import XCTest

final class SecretHolderTests: XCTestCase {
    func testSecretsHaveNoDescription() throws {
        let key = [UInt8](repeating: 241, count: 32)
        for holder in [WipedBytes(key), try XCTUnwrap(P256KeyAgreement(scalar: key)), AES256BlockChain(key: key), SHA256MAC(key: key)] as [Any] {
            var text = "\(holder)\n\(String(reflecting: holder))\n"
            dump(holder, to: &text)
            XCTAssertEqual(text.split(separator: "\n").count, 3, text)
            XCTAssertFalse(text.contains(", "), text)
        }
    }
}
