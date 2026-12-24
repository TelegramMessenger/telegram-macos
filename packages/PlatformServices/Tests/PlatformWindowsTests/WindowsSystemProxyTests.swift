import Foundation
import PlatformServices
import PlatformWindows
import XCTest

private final class FakeWindowsSystemProxyHost: WindowsSystemProxyHost, @unchecked Sendable {
    struct AutoProxyCall: Equatable, Sendable {
        let url: String
        let autoDetect: Bool
        let autoConfigURL: String?
    }

    private let lock = NSLock()
    private var _currentUserConfig: SystemProxySettings?
    private var _defaultConfig: WindowsWinHTTPProxyResult?
    private var _autoProxyHandler: (@Sendable (String, Bool, String?) -> WindowsWinHTTPProxyResult?)?
    private var _autoProxyCalls: [AutoProxyCall] = []

    init(
        currentUserConfig: SystemProxySettings? = nil,
        defaultConfig: WindowsWinHTTPProxyResult? = nil,
        autoProxy: (@Sendable (String, Bool, String?) -> WindowsWinHTTPProxyResult?)? = nil
    ) {
        _currentUserConfig = currentUserConfig
        _defaultConfig = defaultConfig
        _autoProxyHandler = autoProxy
    }

    var autoProxyCalls: [AutoProxyCall] {
        lock.lock()
        defer { lock.unlock() }
        return _autoProxyCalls
    }

    func currentUserProxyConfig() -> SystemProxySettings? {
        lock.lock()
        defer { lock.unlock() }
        return _currentUserConfig
    }

    func autoProxy(
        for url: String,
        autoDetect: Bool,
        autoConfigURL: String?
    ) -> WindowsWinHTTPProxyResult? {
        lock.lock()
        _autoProxyCalls.append(
            AutoProxyCall(url: url, autoDetect: autoDetect, autoConfigURL: autoConfigURL)
        )
        let handler = _autoProxyHandler
        lock.unlock()
        return handler?(url, autoDetect, autoConfigURL)
    }

    func defaultProxyConfig() -> WindowsWinHTTPProxyResult? {
        lock.lock()
        defer { lock.unlock() }
        return _defaultConfig
    }
}

final class WindowsSystemProxyTests: XCTestCase {
    private let telegramURL = URL(string: "https://149.154.167.50:443/")!

    func testNoProxyConfiguredReturnsDirect() {
        let host = FakeWindowsSystemProxyHost(currentUserConfig: SystemProxySettings())
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(proxy.resolve(for: telegramURL), .direct)
        XCTAssertTrue(host.autoProxyCalls.isEmpty)
    }

    func testStaticSocksEqualsFormat() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                proxy: "http=10.0.0.1:8080;https=10.0.0.1:8443;socks=127.0.0.1:1080"
            )
        )
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(
            proxy.resolve(for: telegramURL),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
    }

    func testStaticSpaceSeparatedWinHTTPProxyList() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                proxy: "http=10.0.0.1:8080 socks=127.0.0.1:9050"
            )
        )
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(
            proxy.resolve(for: telegramURL),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 9050))
        )
    }

    func testSocks5URLAndBareHostPortAndIPv6Parsing() {
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("socks5://127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("socks5://[::1]:1080/"),
            .socks5(SystemProxyEndpoint(host: "::1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("[::1]:1080"),
            .socks5(SystemProxyEndpoint(host: "::1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("SOCKS [2001:db8::1]:9050"),
            .socks5(SystemProxyEndpoint(host: "2001:db8::1", port: 9050))
        )
    }

    func testPlainHTTPProxiesAreIgnored() {
        XCTAssertEqual(WindowsSystemProxy.parseProxyString("http=10.0.0.1:8080;https=10.0.0.1:8443"), .direct)
        XCTAssertEqual(WindowsSystemProxy.parseProxyString("http://10.0.0.1:8080"), .direct)
        XCTAssertEqual(WindowsSystemProxy.parseProxyString("PROXY 10.0.0.1:8080"), .direct)
        XCTAssertEqual(WindowsSystemProxy.parseProxyString("SOCKS4 127.0.0.1:1080"), .direct)
    }

    func testPACDirectiveOrderAndFallthrough() {
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("PROXY 10.0.0.1:8080; SOCKS5 127.0.0.1:1080; DIRECT"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("DIRECT; SOCKS5 127.0.0.1:1080"),
            .direct
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("SOCKS5 invalid-endpoint; SOCKS 127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
    }

    func testInvalidEndpointsRejected() {
        XCTAssertNil(WindowsSystemProxy.parseEndpoint("127.0.0.1"))
        XCTAssertNil(WindowsSystemProxy.parseEndpoint("127.0.0.1:0"))
        XCTAssertNil(WindowsSystemProxy.parseEndpoint("127.0.0.1:70000"))
        XCTAssertNil(WindowsSystemProxy.parseEndpoint("::1:1080"))
        XCTAssertNil(WindowsSystemProxy.parseEndpoint("[]:1080"))
        XCTAssertNil(WindowsSystemProxy.parseEndpoint("http://127.0.0.1:8080"))
    }

    func testPACResolutionWithAutoConfigURLAndWPAD() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                autoDetect: true,
                autoConfigURL: " https://corp.example.com/proxy.pac ",
                proxy: "socks=10.0.0.9:1080"
            ),
            autoProxy: { _, _, _ in
                WindowsWinHTTPProxyResult(proxy: "SOCKS5 [::1]:1080")
            }
        )
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(
            proxy.resolve(for: telegramURL),
            .socks5(SystemProxyEndpoint(host: "::1", port: 1080))
        )
        XCTAssertEqual(
            host.autoProxyCalls,
            [
                .init(
                    url: "https://149.154.167.50:443/",
                    autoDetect: true,
                    autoConfigURL: "https://corp.example.com/proxy.pac"
                )
            ]
        )
    }

    func testPACExplicitDirectDoesNotFallBackToStaticProxy() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                autoDetect: false,
                autoConfigURL: "https://corp.example.com/proxy.pac",
                proxy: "socks=127.0.0.1:1080"
            ),
            autoProxy: { _, _, _ in
                WindowsWinHTTPProxyResult(proxy: nil, proxyBypass: nil)
            }
        )
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(proxy.resolve(for: telegramURL), .direct)
    }

    func testPACFailureFallsBackToStaticProxy() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                autoDetect: true,
                autoConfigURL: "https://unreachable.example.com/proxy.pac",
                proxy: "socks=127.0.0.1:1080"
            ),
            autoProxy: { _, _, _ in nil }
        )
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(
            proxy.resolve(for: telegramURL),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
    }

    func testFallsBackToDefaultWinHTTPConfigWhenCurrentUserConfigUnavailable() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: nil,
            defaultConfig: WindowsWinHTTPProxyResult(
                proxy: "socks=127.0.0.1:1080",
                proxyBypass: "localhost;<local>"
            )
        )
        let proxy = WindowsSystemProxy(host: host)

        XCTAssertEqual(
            proxy.resolve(for: telegramURL),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            proxy.currentSettings(),
            SystemProxySettings(
                autoDetect: false,
                autoConfigURL: nil,
                proxy: "socks=127.0.0.1:1080",
                proxyBypass: "localhost;<local>"
            )
        )
    }

    func testBypassRulesLocalWildcardAndIPv6() {
        let host = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                proxy: "socks=127.0.0.1:1080",
                proxyBypass: "*.corp.example.com;10.*;<local>;example.org:8443"
            )
        )
        let proxy = WindowsSystemProxy(host: host)
        let expected = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))

        // <local> matches unqualified hosts and IPv6 loopback, but NOT global IPv6 DCs.
        XCTAssertEqual(proxy.resolve(host: "localhost"), .direct)
        XCTAssertEqual(proxy.resolve(host: "intranet"), .direct)
        XCTAssertEqual(proxy.resolve(host: "::1"), .direct)
        XCTAssertEqual(proxy.resolve(host: "2001:67c:4e8:f002::a"), expected)

        // Wildcard subdomain and IP prefix matching.
        XCTAssertEqual(proxy.resolve(host: "api.corp.example.com"), .direct)
        XCTAssertEqual(proxy.resolve(host: "corp.example.com"), expected)
        XCTAssertEqual(proxy.resolve(host: "10.0.1.5"), .direct)
        XCTAssertEqual(proxy.resolve(host: "149.154.167.50"), expected)

        // Port-scoped bypass rule.
        XCTAssertEqual(proxy.resolve(host: "example.org", port: 8443), .direct)
        XCTAssertEqual(proxy.resolve(host: "example.org", port: 443), expected)
    }

    func testNoopSystemProxyAlwaysDirect() {
        let noop = NoopSystemProxy()
        XCTAssertEqual(noop.currentSettings(), SystemProxySettings())
        XCTAssertEqual(noop.resolve(for: telegramURL), .direct)
        XCTAssertEqual(noop.resolve(host: "149.154.167.50", port: 443), .direct)
    }
}
