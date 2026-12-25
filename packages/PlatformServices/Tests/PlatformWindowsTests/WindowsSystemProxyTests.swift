import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value

    init(_ value: Value) {
        _value = value
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock()
            _value = newValue
            lock.unlock()
        }
    }
}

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

    func testExplicitSocksFormatsAndIPv6Parsing() {
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("socks5://127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("socks://127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("socks5://[::1]:1080/"),
            .socks5(SystemProxyEndpoint(host: "::1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("SOCKS [2001:db8::1]:9050"),
            .socks5(SystemProxyEndpoint(host: "2001:db8::1", port: 9050))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("SOCKS5 [::1]:1080"),
            .socks5(SystemProxyEndpoint(host: "::1", port: 1080))
        )
    }

    func testAProxyThatCannotBeUsedIsNotADirectConnection() {
        for proxy in ["PROXY", "PROXY 10.0.0.1:0", "PROXY name:word@10.0.0.1:8080; DIRECT", "name:word@10.0.0.1:8080", "https=name:word@10.0.0.1:8080", "https=", "https=https://10.0.0.1:8443", "https://10.0.0.1:8443", "ftp://10.0.0.1:21",
                      "SOCKS4 127.0.0.1:1080", "SOCKS4A 127.0.0.1:1080", "SOCKS5 proxy:0; DIRECT", "socks=proxy:0", "HTTPS proxy.example.com:443; DIRECT"] {
            XCTAssertEqual(WindowsSystemProxy.parseProxyString(proxy), .unavailable, proxy)
        }
        for proxy in ["", " ; ", "DIRECT", "direct;", "DIRECT; PROXY 10.0.0.1:8080", "http=10.0.0.1:8080", "ftp=10.0.0.1:21"] {
            XCTAssertEqual(WindowsSystemProxy.parseProxyString(proxy), .direct, proxy)
        }
    }

    func testAnHTTPProxyIsUsedWhenNoSocksProxyIsNamed() {
        let proxies: [(String, String, UInt16)] = [
            ("10.0.0.1:8080", "10.0.0.1", 8080), ("proxy.example", "proxy.example", 80), ("[::1]:3128", "::1", 3128), ("http://10.0.0.1:8080/", "10.0.0.1", 8080), ("10.0.0.1:8080 10.0.0.2:8080", "10.0.0.1", 8080),
            ("http=10.0.0.1:8080;https=10.0.0.2:8443", "10.0.0.2", 8443), ("https=http://10.0.0.2:8443 ftp=10.0.0.3:21", "10.0.0.2", 8443), ("socks=proxy:0;https=10.0.0.2:8443", "10.0.0.2", 8443), ("https=10.0.0.2:8443;https=10.0.0.3:8443", "10.0.0.2", 8443),
            ("PROXY 10.0.0.1:8080", "10.0.0.1", 8080), ("proxy 10.0.0.1:8080; DIRECT", "10.0.0.1", 8080), ("HTTP 10.0.0.1:8080; DIRECT", "10.0.0.1", 8080), ("PROXY [2001:db8::1]:3128", "2001:db8::1", 3128),
            ("PROXY 10.0.0.1:8080; PROXY 10.0.0.2:8080; DIRECT", "10.0.0.1", 8080), ("PROXY 10.0.0.1:0; PROXY 10.0.0.2:8080", "10.0.0.2", 8080), ("HTTPS 10.0.0.1:443; PROXY 10.0.0.2:8080; DIRECT", "10.0.0.2", 8080),
            ("SOCKS4 10.0.0.1:1080; PROXY 10.0.0.2:8080", "10.0.0.2", 8080), ("PROXY 10.0.0.1:8080; DIRECT; SOCKS 127.0.0.1:1080", "10.0.0.1", 8080),
        ]
        for (text, host, port) in proxies {
            XCTAssertEqual(WindowsSystemProxy.parseProxyString(text), .http(SystemProxyEndpoint(host: host, port: port)), text)
        }
        XCTAssertEqual(WindowsSystemProxy.parseProxyString("http=10.0.0.1:8080", scheme: "http"), .http(SystemProxyEndpoint(host: "10.0.0.1", port: 8080)))
        for text in ["socks=127.0.0.1:1080;https=10.0.0.1:8443", "https=10.0.0.1:8443;socks=127.0.0.1:1080", "SOCKS 127.0.0.1:1080; PROXY 10.0.0.1:8080"] {
            XCTAssertEqual(WindowsSystemProxy.parseProxyString(text), .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080)), text)
        }
    }

    func testAPACFileThatCannotBeReadIsNotADirectConnection() {
        func resolution(_ settings: SystemProxySettings) -> SystemProxyResolution {
            WindowsSystemProxy(host: FakeWindowsSystemProxyHost(currentUserConfig: settings)).resolve(for: telegramURL)
        }
        let pac = "https://corp.example.com/proxy.pac"
        XCTAssertEqual(resolution(SystemProxySettings(autoConfigURL: pac)), .unavailable)
        XCTAssertEqual(resolution(SystemProxySettings(autoDetect: true, autoConfigURL: pac, proxy: "")), .unavailable)
        XCTAssertEqual(resolution(SystemProxySettings(autoConfigURL: pac, proxy: "SOCKS4 10.0.0.1:1080")), .unavailable)
        XCTAssertEqual(resolution(SystemProxySettings(autoConfigURL: pac, proxy: "10.0.0.1:8080")), .http(SystemProxyEndpoint(host: "10.0.0.1", port: 8080)))
        XCTAssertEqual(resolution(SystemProxySettings(proxy: "10.0.0.1:8080", proxyBypass: "149.*")), .direct)
        XCTAssertEqual(resolution(SystemProxySettings(autoConfigURL: pac, proxy: "socks=127.0.0.1:1080", proxyBypass: "149.*")), .direct)
        XCTAssertEqual(resolution(SystemProxySettings(autoDetect: true)), .direct)
        XCTAssertEqual(NoopSystemProxy().resolve(host: " "), .unavailable)
    }

    func testPlainHostPortAndProxyEntriesSkippedInFavorOfLaterSocks() {
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("10.0.0.1:8080; socks=127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("10.0.0.1:8080 socks=127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("10.0.0.1:8080; socks5://127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("PROXY 10.0.0.1:8080; SOCKS5 127.0.0.1:1080; DIRECT"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("PROXY 10.0.0.1:8080; SOCKS 127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
    }

    func testPACDirectiveOrderAndFallthrough() {
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("DIRECT; SOCKS5 127.0.0.1:1080"),
            .direct
        )
        XCTAssertEqual(
            WindowsSystemProxy.parseProxyString("SOCKS5 proxy:0; SOCKS 127.0.0.1:1080"),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
    }

    func testASocksProxyIsReadByTheRulesOfLinux() {
        let addresses: [(String, String, UInt16)] = [
            ("10.0.0.5", "10.0.0.5", 1080), ("proxy.example", "proxy.example", 1080), ("[::1]", "::1", 1080), ("socks5://[2001:db8::1]/", "2001:db8::1", 1080),
            ("[::ffff:10.0.0.5]:9050", "::ffff:10.0.0.5", 9050), ("10.0.0.5:9050/", "10.0.0.5", 9050), ("name:word@10.0.0.5:9050", "10.0.0.5", 9050),
        ]
        for (text, host, port) in addresses {
            let endpoint = SystemProxyResolution.socks5(SystemProxyEndpoint(host: host, port: port))
            XCTAssertEqual(WindowsSystemProxy(host: FakeWindowsSystemProxyHost(currentUserConfig: SystemProxySettings(proxy: "socks=" + text))).resolve(for: telegramURL), endpoint, text)
            XCTAssertEqual(WindowsSystemProxy.parseProxyString("SOCKS " + text), endpoint, text)
        }
        for text in ["", "127.0.0.1:", "127.0.0.1:0", "127.0.0.1:70000", "::1:1080", "[]:1080", "[proxy]:1080", "[1:2:3]:1080", "[1:2:3:4::5:6:7:8]:1080", "[::1]1080", "http://127.0.0.1:8080", "proxy\u{1}:1080"] {
            XCTAssertEqual(WindowsSystemProxy.parseProxyString("socks=" + text), .unavailable, text)
        }
    }

    func testAnAddressIsReadByTheRulesOfLinux() {
        func resolution(_ address: String, _ proxy: String = "socks=10.0.0.5") -> SystemProxyResolution {
            let settings = SystemProxySettings(proxy: proxy, proxyBypass: "https://chat.example.org;files.example.org:443;<local>")
            return WindowsSystemProxy(host: FakeWindowsSystemProxyHost(currentUserConfig: settings)).resolve(for: URL(string: address)!)
        }
        for address in ["wss://chat.example.org/", "wss://files.example.org/", "https://FILES.example.org./", "https://[0::1]/", "mailto:name@example.org"] {
            XCTAssertEqual(resolution(address), .direct, address)
        }
        for address in ["wss://other.example.org/", "ws://files.example.org/", "https://[::2]/"] {
            XCTAssertEqual(resolution(address), .socks5(SystemProxyEndpoint(host: "10.0.0.5", port: 1080)), address)
        }
        XCTAssertEqual(resolution("wss://other.example.org/", "https=10.0.0.1:8443"), .http(SystemProxyEndpoint(host: "10.0.0.1", port: 8443)))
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

        XCTAssertEqual(proxy.resolve(host: "localhost"), .direct)
        XCTAssertEqual(proxy.resolve(host: "intranet"), .direct)
        XCTAssertEqual(proxy.resolve(host: "::1"), .direct)
        XCTAssertEqual(proxy.resolve(host: "2001:67c:4e8:f002::a"), expected)

        XCTAssertEqual(proxy.resolve(host: "api.corp.example.com"), .direct)
        XCTAssertEqual(proxy.resolve(host: "corp.example.com"), expected)
        XCTAssertEqual(proxy.resolve(host: "10.0.1.5"), .direct)
        XCTAssertEqual(proxy.resolve(host: "149.154.167.50"), expected)

        XCTAssertEqual(proxy.resolve(host: "example.org", port: 8443), .direct)
        XCTAssertEqual(proxy.resolve(host: "example.org", port: 443), expected)
    }

    func testAsyncResolveRunsOffCallingThread() {
        let callingThreadID = ObjectIdentifier(Thread.current)
        let workerThreadID = LockedBox<ObjectIdentifier?>(nil)
        let completionThreadID = LockedBox<ObjectIdentifier?>(nil)
        let socksResult = LockedBox<SystemProxyResolution?>(nil)
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)

        let socksHost = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(
                autoDetect: true,
                autoConfigURL: "https://corp.example.com/proxy.pac"
            ),
            autoProxy: { _, _, _ in
                workerThreadID.value = ObjectIdentifier(Thread.current)
                entered.signal()
                gate.wait()
                return WindowsWinHTTPProxyResult(proxy: "SOCKS5 127.0.0.1:1080")
            }
        )
        let socksProxy = WindowsSystemProxy(host: socksHost)
        let socksExpectation = expectation(description: "socks5")

        socksProxy.resolve(for: telegramURL) { resolution in
            completionThreadID.value = ObjectIdentifier(Thread.current)
            socksResult.value = resolution
            socksExpectation.fulfill()
        }

        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        gate.signal()
        wait(for: [socksExpectation], timeout: 2)

        XCTAssertEqual(
            socksResult.value,
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertNotNil(workerThreadID.value)
        XCTAssertNotEqual(workerThreadID.value, callingThreadID)
        XCTAssertNotNil(completionThreadID.value)
        XCTAssertNotEqual(completionThreadID.value, callingThreadID)

        let directThreadID = LockedBox<ObjectIdentifier?>(nil)
        let directResult = LockedBox<SystemProxyResolution?>(nil)
        let directHost = FakeWindowsSystemProxyHost(
            currentUserConfig: SystemProxySettings(proxy: "DIRECT")
        )
        let directProxy = WindowsSystemProxy(host: directHost)
        let directExpectation = expectation(description: "direct")

        directProxy.resolve(for: telegramURL) { resolution in
            directThreadID.value = ObjectIdentifier(Thread.current)
            directResult.value = resolution
            directExpectation.fulfill()
        }

        wait(for: [directExpectation], timeout: 2)

        XCTAssertEqual(directResult.value, .direct)
        XCTAssertNotNil(directThreadID.value)
        XCTAssertNotEqual(directThreadID.value, callingThreadID)
    }

    func testAQuestionThatHangsDoesNotHoldTheNextOne() {
        let hanging = DispatchSemaphore(value: 0), asked = expectation(description: "asked"), answered = expectation(description: "answered")
        let old = expectation(description: "old")
        let host = FakeWindowsSystemProxyHost(currentUserConfig: SystemProxySettings(autoConfigURL: "https://corp.example.com/proxy.pac")) { url, _, _ in
            if url.contains("old") {
                asked.fulfill()
                hanging.wait()
            }
            return WindowsWinHTTPProxyResult(proxy: "SOCKS5 127.0.0.1:1080")
        }
        let proxy = WindowsSystemProxy(host: host)
        proxy.resolve(for: URL(string: "https://old.example.com/")!) { _ in old.fulfill() }
        wait(for: [asked], timeout: 5)
        proxy.resolve(for: telegramURL) { resolution in
            XCTAssertEqual(resolution, .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080)))
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        hanging.signal()
        wait(for: [old], timeout: 5)
    }

    func testNoopSystemProxyAlwaysDirect() {
        let noop = NoopSystemProxy()
        XCTAssertEqual(noop.currentSettings(), SystemProxySettings())
        XCTAssertEqual(noop.resolve(for: telegramURL), .direct)
        XCTAssertEqual(noop.resolve(host: "149.154.167.50", port: 443), .direct)

        let asyncResult = LockedBox<SystemProxyResolution?>(nil)
        let asyncExpectation = expectation(description: "noop")
        noop.resolve(for: telegramURL) { resolution in
            asyncResult.value = resolution
            asyncExpectation.fulfill()
        }
        wait(for: [asyncExpectation], timeout: 2)
        XCTAssertEqual(asyncResult.value, .direct)
    }
}
