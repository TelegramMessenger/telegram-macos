import PlatformServices
import XCTest

final class PlatformLinkMessageTests: XCTestCase {
    func testLinksComeBackAsTheyWere() throws {
        for links in [[], ["tg://resolve?domain=telegram"], ["https://t.me/a?b=c&d=%20", "tg://msg?text=привет 👋", "tonsite://x.ton"]] {
            XCTAssertEqual(PlatformLinkMessage.decode(try XCTUnwrap(PlatformLinkMessage.encode(links))), links)
        }
    }

    func testLinksThatCannotBeSentAreRefused() {
        XCTAssertNil(PlatformLinkMessage.encode([""]))
        XCTAssertNil(PlatformLinkMessage.encode(["tg://a\ntg://b"]))
        XCTAssertNil(PlatformLinkMessage.encode(["tg://a\0"]))
        XCTAssertNil(PlatformLinkMessage.encode(Array(repeating: "tg://a", count: PlatformLinkMessage.linkLimit + 1)))
        XCTAssertNil(PlatformLinkMessage.encode([String(repeating: "a", count: PlatformLinkMessage.byteLimit)]))
        XCTAssertNotNil(PlatformLinkMessage.encode(Array(repeating: "tg://a", count: PlatformLinkMessage.linkLimit)))
    }

    func testOtherMessagesAreRefused() {
        let head = Array("telegram-links-1".utf8), ends: [[UInt8]] = [[10], [10, 0x61, 0], [10, 0x61, 13], [10, 0xC3], Array(repeating: 10, count: 100), [10] + Array(repeating: 0x61, count: PlatformLinkMessage.byteLimit)]
        for bytes in [[], [0], [0xFF, 0xFE], Array("telegram-links-2".utf8)] + ends.map({ head + $0 }) {
            XCTAssertNil(PlatformLinkMessage.decode(bytes))
        }
        XCTAssertEqual(PlatformLinkMessage.decode(head), [])
    }
}
