import XCTest
import TelegramCore
@testable import SettingsUI

final class ProxyLinkTests: XCTestCase {
    func testSocksLinkKeepsReservedCharactersInCredentials() {
        let server = ProxyServerSettings(host: "127.0.0.1", port: 1080, connection: .socks5(username: "team&a=b", password: "p#1&50%25+ü"))
        XCTAssertEqual(server.link, "tg://socks?server=127.0.0.1&port=1080&user=team%26a%3Db&pass=p%231%2650%2525%2B%C3%BC")
        let plain = ProxyServerSettings(host: "127.0.0.1", port: 1080, connection: .socks5(username: "user-1", password: "secret_2"))
        XCTAssertEqual(plain.link, "tg://socks?server=127.0.0.1&port=1080&user=user-1&pass=secret_2")
    }
}
