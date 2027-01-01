import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class SystemProxyBypassTests: XCTestCase {
    private final class RecordingProxy: PlatformSystemProxy, @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        private let resolution: SystemProxyResolution

        init(resolution: SystemProxyResolution) {
            self.resolution = resolution
        }

        var recordedURLs: [URL] { lock.withLock { urls } }

        func currentSettings() -> SystemProxySettings { SystemProxySettings() }

        func resolve(for url: URL) -> SystemProxyResolution {
            lock.withLock { urls.append(url) }
            return resolution
        }
    }

    private func target(_ url: String) throws -> SystemProxyTarget {
        try XCTUnwrap(SystemProxyTarget(try XCTUnwrap(URL(string: url))))
    }

    func testAnIPv6HostIsBracketedOnce() {
        XCTAssertEqual(IPAddressText.bracketed("example.com"), "example.com")
        XCTAssertEqual(IPAddressText.bracketed("::1"), "[::1]")
        XCTAssertEqual(IPAddressText.bracketed("[::1]"), "[::1]")
    }

    func testUserInfoStrippingAndTargetURI() throws {
        XCTAssertEqual(SystemProxyEndpoint.strippingUserInfo("socks5://user:pass@proxy:1080/path"), "socks5://proxy:1080/path")
        XCTAssertEqual(SystemProxyEndpoint.strippingUserInfo("socks5://a@b:secret@[::1]:1080"), "socks5://[::1]:1080")
        XCTAssertEqual(SystemProxyEndpoint.strippingUserInfo("http://proxy:8080/user@path"), "http://proxy:8080/user@path")
        XCTAssertEqual(SystemProxyEndpoint.strippingUserInfo("socks5://proxy:1080"), "socks5://proxy:1080")

        let ipv6URL = try XCTUnwrap(URL(string: "wss://[2001:db8::1]:8443/chat?q=1"))
        let ipv6Target = try XCTUnwrap(SystemProxyTarget(ipv6URL))
        XCTAssertEqual(ipv6Target.uri(port: ipv6URL.port), "https://[2001:db8::1]:8443/")
        XCTAssertEqual(ipv6Target.uri(port: nil), "https://[2001:db8::1]/")
    }

    func testEnvironmentBypassRules() throws {
        let https = try target("https://api.example.com/")
        let http = try target("http://api.example.com/")
        let custom = try target("https://api.example.com:8443/")
        let v4 = try target("https://10.20.30.40/")
        let v6 = try target("https://[2001:db8::1]:8443/")

        XCTAssertTrue(SystemProxyBypass.matches(https, list: "*", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(v6, list: "*", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(https, list: "other.test, .example.com", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(try target("https://example.com/"), list: ".example.com", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(https, list: "EXAMPLE.COM.:443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(http, list: "example.com:443", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(custom, list: "example.com:8443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(try target("https://badexample.com/"), list: "example.com", style: .environment))

        XCTAssertTrue(SystemProxyBypass.matches(v4, list: "10.0.0.0/8:443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(try target("http://10.20.30.40/"), list: "10.0.0.0/8:443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(v4, list: "30.40", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(v6, list: "[2001:0db8::1]:8443", style: .environment))
        XCTAssertTrue(SystemProxyBypass.matches(v6, list: "2001:db8::/32:8443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(v6, list: "[2001:db8::1]:443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(v6, list: "2001:db8::1:8443", style: .environment))
        XCTAssertFalse(SystemProxyBypass.matches(https, list: nil, style: .environment))

        for bad in ["", "   ", ",", ".", "..example.com", "[::1", "[::1]x", "[::1]:0", "[::1.]", "[bad]", "example.com:0", "example.com:abc", "a@b.com", "10.0.0.0/33"] {
            XCTAssertFalse(SystemProxyBypass.matches(https, list: bad, style: .environment), bad)
            XCTAssertFalse(SystemProxyBypass.matches(v6, list: bad, style: .environment), bad)
        }
    }

    func testWindowsBypassRules() throws {
        let api = try target("https://api.corp.example.com/")
        let apex = try target("https://corp.example.com/")
        let httpApi = try target("http://api.corp.example.com/")
        let local = try target("https://intranet/")
        let loopback6 = try target("https://[0:0:0:0:0:0:0:1]:8443/")
        let remote6 = try target("https://[2001:db8::2]:8443/")

        XCTAssertTrue(SystemProxyBypass.matches(local, list: "<LOCAL>", style: .windows))
        XCTAssertTrue(SystemProxyBypass.matches(loopback6, list: "<local>", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(remote6, list: "<local>", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(apex, list: "<local>", style: .windows))

        XCTAssertTrue(SystemProxyBypass.matches(api, list: "*.corp.example.com", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(apex, list: "*.corp.example.com", style: .windows))
        XCTAssertTrue(SystemProxyBypass.matches(api, list: ".corp.example.com", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(apex, list: ".corp.example.com", style: .windows))
        XCTAssertTrue(SystemProxyBypass.matches(api, list: "a?i.corp.*", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(try target("https://appi.corp.example.com/"), list: "a?i.corp.*", style: .windows))
        XCTAssertTrue(SystemProxyBypass.matches(api, list: "https://api.corp.example.com/v1/chat", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(httpApi, list: "https://api.corp.example.com/v1/chat", style: .windows))
        XCTAssertTrue(SystemProxyBypass.matches(loopback6, list: "[::1]:8443", style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(loopback6, list: "[::1]:443", style: .windows))
        XCTAssertTrue(SystemProxyBypass.matches(try target("https://10.1.2.3/"), list: "10.*;192.168.*", style: .windows))

        XCTAssertFalse(SystemProxyBypass.matches(api, list: nil, style: .windows))
        XCTAssertFalse(SystemProxyBypass.matches(api, list: " ; \t\n ", style: .windows))
        for bad in ["", " ", "[::1", "[::1]junk", "[::1]:0", "https://", "/path"] {
            XCTAssertFalse(SystemProxyBypass.matches(api, list: bad, style: .windows), bad)
        }
    }

    func testDefaultHostSyncAndAsyncResolution() {
        let expected = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        let proxy = RecordingProxy(resolution: expected)

        XCTAssertEqual(proxy.resolve(host: "  ::1  ", port: 8443, scheme: "https"), expected)
        XCTAssertEqual(proxy.resolve(host: "[2001:db8::1]", port: 443, scheme: "https"), expected)
        XCTAssertEqual(proxy.resolve(host: " \t\n "), .unavailable)

        let asyncValid = Locked<SystemProxyResolution?>(nil)
        proxy.resolve(host: "example.com", port: 80, scheme: "http") { asyncValid.value = $0 }
        XCTAssertEqual(asyncValid.value, expected)

        let asyncInvalid = Locked<SystemProxyResolution?>(nil)
        proxy.resolve(host: "") { asyncInvalid.value = $0 }
        XCTAssertEqual(asyncInvalid.value, .unavailable)

        XCTAssertEqual(
            proxy.recordedURLs.map(\.absoluteString),
            [
                "https://[::1]:8443/",
                "https://[2001:db8::1]:443/",
                "http://example.com:80/",
            ]
        )
    }
}
