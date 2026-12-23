import XCTest
@testable import WebAppUI

final class TonProxyUrlTests: XCTestCase {
    private func mapped(_ address: String) -> String? {
        URL(string: address).flatMap { tonProxyUrl($0, proxyServerHost: "magic.org") }?.absoluteString
    }

    func testKeepsTheQuery() {
        XCTAssertEqual(mapped("tonsite://foundation.ton/list?page=2&q=a%26b"), "https://foundation-dton.magic.org/list?page=2&q=a%26b")
        XCTAssertEqual(mapped("tonsite://foundation.ton?page=2"), "https://foundation-dton.magic.org?page=2")
    }

    func testKeepsEscapedPathCharacters() {
        for path in ["/a%20b", "/what%3Fnow", "/a%2Fb", "/c%23d", "/100%25", "/%D1%82%D0%BE%D0%BD"] {
            XCTAssertEqual(mapped("tonsite://foundation.ton" + path), "https://foundation-dton.magic.org" + path)
        }
    }

    func testMapsTheHost() {
        XCTAssertEqual(mapped("tonsite://my-site.sub.ton"), "https://my-hsite-dsub-dton.magic.org")
        XCTAssertEqual(mapped("tonsite://foundation.ton/#top"), "https://foundation-dton.magic.org/")
        XCTAssertNil(mapped("tonsite:/list"))
    }
}
