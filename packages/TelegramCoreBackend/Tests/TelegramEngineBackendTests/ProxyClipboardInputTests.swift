import XCTest
@testable import TelegramEngineBackend

final class ProxyClipboardInputTests: XCTestCase {
    func testDesktopProxyEndpoints() {
        XCTAssertEqual(ProxyClipboardInput("  SOCKS5://127.0.0.1:1080/\n"), .socks5(host: "127.0.0.1", port: 1080, user: nil, password: nil))
        XCTAssertEqual(ProxyClipboardInput("socks5://sam@proxy.example:65535"), .socks5(host: "proxy.example", port: 65535, user: "sam", password: nil))
        XCTAssertEqual(ProxyClipboardInput("socks5://[::1]:1"), .socks5(host: "::1", port: 1, user: nil, password: nil))
        XCTAssertEqual(ProxyClipboardInput("socks5://[2001:db8:0:1:2:3:4:5]:8080"), .socks5(host: "2001:db8:0:1:2:3:4:5", port: 8080, user: nil, password: nil))
    }

    func testCredentialsDecodeOnceAndKeepLiteralPlus() {
        XCTAssertEqual(ProxyClipboardInput("socks5://a%40b%3Ac:p+%25%252F%2F%23%3F:tail@localhost:1080"),
                       .socks5(host: "localhost", port: 1080, user: "a@b:c", password: "p+%%2F/#?:tail"))
        let user = String(repeating: "é", count: 127) + "a"
        XCTAssertNotNil(ProxyClipboardInput("socks5://\(user):pass@localhost:1080"))
        XCTAssertNil(ProxyClipboardInput("socks5://\(user)a:pass@localhost:1080"))
        XCTAssertNil(ProxyClipboardInput("socks5://user:\(user)a@localhost:1080"))
    }

    func testRefusesAmbiguousOrMalformedEndpoints() {
        for endpoint in ["", ":80", "host", "host:0", "host:-1", "host:+80", "host:65536", "host:999999999999999999999",
                         "host:80/path", "host:80#fragment", "host:80?param", "host:80//", "a b:80", "a..b:80", "a%2fb:80",
                         "256.0.0.1:80", "127.1:80", "010.0.0.1:80", "::1:80", "[x]:80", "[::1::]:80", "[1:2:3]:80", "[:::]:80",
                         "%20:secret@host:80", "bad-.host:80", "host:80?", "host:80#",
                         "@host:80", ":pass@host:80", "user:@host:80", "a@b@host:80", "a:%00@host:80", "a:%0D@host:80",
                         "u:%ff@host:80", "u:%@host:80", "u:pass/word@host:80", "host:80\nsocks5://other:80"] {
            XCTAssertNil(ProxyClipboardInput("socks5://" + endpoint), endpoint)
        }
        XCTAssertNil(ProxyClipboardInput(String(repeating: " ", count: 8192) + "socks5://host:80"))
    }

    func testTelegramLinksKeepEncodedQueryAndAllowedOrigins() {
        let query = "server=example.org&port=1080&pass=%252B%26+"
        for kind in ["socks", "proxy", "webproxy"] {
            for prefix in ["tg://", "https://t.me/"] {
                XCTAssertEqual(ProxyClipboardInput(prefix + kind + "?" + query), .telegram("tg://" + kind + "?" + query))
            }
        }
        for prefix in ["https://other/socks", "https://u@t.me/proxy", "https://t.me:443/proxy", "tg://proxy/path", "tg://other", "http://t.me/socks"] {
            XCTAssertNil(ProxyClipboardInput(prefix + "?" + query))
        }
        XCTAssertNil(ProxyClipboardInput("tg://socks?" + query + "#extra"))
        XCTAssertNil(ProxyClipboardInput("socks4://host:80"))
        XCTAssertNil(ProxyClipboardInput("socks5h://host:80"))
    }

    func testAProxyLinkOfEveryTelegramHostIsNoticed() {
        for host in ["t.me", "telegram.me", "telegram.dog"] {
            XCTAssertEqual(ProxyClipboardInput("https://\(host)/proxy?server=a.example&port=443&secret=00"),
                           .telegram("tg://proxy?server=a.example&port=443&secret=00"), host)
        }
        XCTAssertNil(ProxyClipboardInput("https://telegram.org/proxy?server=a.example&port=443&secret=00"))
    }
}
