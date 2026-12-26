import XCTest
@testable import TelegramLinks

final class TelegramHostsTests: XCTestCase {
    func testTheThreeHostsOfATelegramAddress() {
        let hosts: [(String?, Bool)] = [("t.me", true), ("telegram.me", true), ("telegram.dog", true), ("T.ME", true),
                                        ("telegram.org", false), ("www.t.me", false), ("ada.t.me", false), ("t.me.example.com", false), (nil, false)]
        for (host, expected) in hosts { XCTAssertEqual(isTelegramWebHost(host), expected, host ?? "nil") }
    }

    func testAPeerIdLinkOfEveryHost() {
        let links: [(String, Int64?)] = [("https://t.me/@id7", 7), ("https://telegram.me/@id7", 7), ("https://telegram.dog/@id7", 7),
                                         ("https://telegram.org/@id7", nil), ("https://t.me/@id0", nil), ("https://t.me/@idx", nil), ("https://t.me/id7", nil)]
        for (link, expected) in links { XCTAssertEqual(URL(string: link).flatMap(telegramPeerIdLink), expected, link) }
    }
}
