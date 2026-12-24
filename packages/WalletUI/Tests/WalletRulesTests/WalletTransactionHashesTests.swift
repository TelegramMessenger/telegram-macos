import Foundation
import WalletRules
import XCTest

final class WalletTransactionHashesTests: XCTestCase {
    private let bytes = Data((0..<32).map { UInt8($0 * 8 + 7) })
    private var hex: String { bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }

    func testEverySpellingOfAHashIsTheSame() {
        let base64 = bytes.base64EncodedString()
        let url = base64.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        XCTAssertNotEqual(base64, url)
        for value in [hex, hex.uppercased(), "0x" + hex, " 0X\(hex.uppercased())\n", base64, url] {
            XCTAssertEqual(walletNormalizedTransactionHash(value), hex)
            XCTAssertTrue(walletTransactionHashesMatch(value, hex))
        }
    }

    func testOtherValuesAreNotHashes() {
        for value in ["", "abc", String(hex.dropLast()), hex + "00", bytes.dropLast().base64EncodedString()] { XCTAssertNil(walletNormalizedTransactionHash(value)) }
        XCTAssertFalse(walletTransactionHashesMatch(nil, nil))
        XCTAssertFalse(walletTransactionHashesMatch(hex, nil))
        XCTAssertTrue(walletTransactionHashesMatch("Pending", "pending"))
        XCTAssertFalse(walletTransactionHashesMatch(hex, "pending"))
    }

    func testMessageHashComesFromTheServerId() {
        XCTAssertEqual(serverTransactionMessageHash(id: "1:ton:in:abc:0"), "abc")
        XCTAssertEqual(serverTransactionMessageHash(id: "1:ton:out:abc"), "abc")
        XCTAssertEqual(serverTransactionMessageHash(id: "1:nft:in:def:2"), "def")
        XCTAssertNil(serverTransactionMessageHash(id: "1:ton:in:"))
        XCTAssertNil(serverTransactionMessageHash(id: "pending:1"))
    }
}
