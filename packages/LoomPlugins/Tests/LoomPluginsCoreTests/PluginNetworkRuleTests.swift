import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LoomAssetCore
import LoomCore
import PlatformServices
import XCTest
@testable import LoomPluginsCore

final class PluginNetworkRuleTests: XCTestCase {
    private let network = LocalTestNetwork()

    override func setUp() {
        super.setUp()
        for (name, value) in ProcessInfo.processInfo.environment where LoomPluginNetwork.hasEnvironmentProxy([name: value]) {
            setTestEnvironment(name, nil)
            addTeardownBlock { setTestEnvironment(name, value) }
        }
        let previous = Platform.current
        Platform.install(Platform.headless(network: network))
        addTeardownBlock { Platform.install(previous) }
    }

    private func server(_ answer: @escaping (LocalTestServer.Request) -> String) throws -> LocalTestServer {
        let server = try XCTUnwrap(LocalTestServer(answer))
        addTeardownBlock { server.stop() }
        return server
    }

    private func reply(_ status: String = "200 OK", _ headers: [String] = [], body: String = "") -> String {
        (["HTTP/1.1 " + status, "Connection: close"] + headers).joined(separator: "\r\n") + "\r\n\r\n" + body
    }

    private func sized(_ body: String) -> String { reply(headers: ["Content-Length: \(body.utf8.count)"], body: body) }

    private func reply(headers: [String], body: String) -> String { reply("200 OK", headers, body: body) }

    private func result<Value>(_ start: (@escaping (Result<Value, Error>) -> Void) -> () -> Void) throws -> Result<Value, Error> {
        let done = expectation(description: "finished")
        var result: Result<Value, Error>?
        let cancel = start { result = $0; done.fulfill() }
        wait(for: [done], timeout: 15)
        withExtendedLifetime(cancel) {}
        return try XCTUnwrap(result)
    }

    private func download(_ url: URL, limit: Int = 64, follows: ((URL) -> Bool)? = nil) throws -> Result<Data, Error> {
        try result { done in
            guard let follows else { return LoomPluginNetwork.download(url, limit: limit, complete: done) }
            return LoomPluginNetwork.download(url, limit: limit, timeout: 10, follows: follows, complete: done)
        }
    }

    private func assertRefused(_ result: Result<Data, Error>, _ expected: LoomPluginError, _ message: String = "", line: UInt = #line) {
        guard case let .failure(error) = result else { return XCTFail("accepted: \(message)", line: line) }
        XCTAssertEqual(error as? LoomPluginError, expected, message, line: line)
    }

    private let refused = LoomPluginError.unavailable("Remote response was refused")
    private let overLimit = LoomPluginError.budget("Remote response exceeds its byte limit")
    #if canImport(FoundationNetworking)
    private var declaredOverLimit: LoomPluginError { overLimit }
    #else
    private var declaredOverLimit: LoomPluginError { refused }
    #endif

    func testABodyInsideTheLimitArrivesWhole() throws {
        let body = String(repeating: "a", count: 64)
        let server = try server { _ in self.sized(body) }
        XCTAssertEqual(try download(server.url("/")).get(), Data(body.utf8))
    }

    func testTheDeclaredAndTheRealSizeAreBothLimited() throws {
        let declared = try server { _ in self.sized(String(repeating: "a", count: 65)) }
        assertRefused(try download(declared.url("/")), declaredOverLimit, "Content-Length over the limit")
        let undeclared = try server { _ in self.reply(body: String(repeating: "a", count: 1 << 20)) }
        assertRefused(try download(undeclared.url("/")), overLimit, "no Content-Length")
    }

    func testTheLimitCountsUnpackedBytes() throws {
        let packed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/+3BAQ0AAADCoKzvX8IeDigAAADg3QBz3JmcABAAAA=="))
        let body = String(String.UnicodeScalarView(packed.map { Unicode.Scalar($0) }))
        let server = try server { _ in self.reply(headers: ["Content-Encoding: gzip", "Content-Length: \(packed.count)"], body: body) }
        XCTAssertLessThan(packed.count, 64)
        guard case let .failure(error) = try download(server.url("/")) else { return XCTFail("the unpacked size is over the limit") }
        XCTAssertTrue([refused, overLimit].contains(error as? LoomPluginError), "\(error)")
        XCTAssertEqual(try download(server.url("/"), limit: 4096).get(), Data(repeating: 97, count: 4096))
    }

    func testOnlySuccessStatusesAreAcceptedForDownloads() throws {
        for status in ["404 Not Found", "500 Internal Server Error", "304 Not Modified"] {
            let server = try server { _ in self.reply(status, ["Content-Length: 0"]) }
            assertRefused(try download(server.url("/")), refused, status)
        }
    }

    func testARedirectIsNotFollowedUnlessTheCallerAllowsTheTarget() throws {
        let target = try server { _ in self.sized("secret") }
        let source = try server { _ in self.reply("302 Found", ["Location: \(target.url("/next"))", "Content-Length: 0"]) }
        assertRefused(try download(source.url("/")), refused, "no redirect rule")
        var asked: [URL] = []
        assertRefused(try download(source.url("/"), follows: { asked.append($0); return false }), refused, "the rule refuses the target")
        XCTAssertEqual(asked, [target.url("/next")])
        XCTAssertTrue(target.requests.isEmpty, "a refused target gets no request")
        XCTAssertEqual(try download(source.url("/"), follows: { $0 == target.url("/next") }).get(), Data("secret".utf8))
        XCTAssertEqual(target.requests.map(\.path), ["/next"])
    }

    func testAtMostFiveRedirectsAreFollowed() throws {
        func hops(_ last: Int) throws -> LocalTestServer {
            try server { request in
                let step = Int(request.path.dropFirst()) ?? 0
                return step == last ? self.sized("done") : self.reply("302 Found", ["Location: /\(step + 1)", "Content-Length: 0"])
            }
        }
        let five = try hops(5), six = try hops(6)
        XCTAssertEqual(try download(five.url("/0"), follows: { _ in true }).get(), Data("done".utf8))
        assertRefused(try download(six.url("/0"), follows: { _ in true }), refused)
        XCTAssertEqual(six.requests.map(\.path), ["/0", "/1", "/2", "/3", "/4", "/5"])
    }

    func testNoCookieIsStoredOrSentBack() throws {
        let server = try server { _ in self.reply(headers: ["Set-Cookie: id=1; Path=/", "Content-Length: 2"], body: "ok") }
        for _ in 0..<2 { XCTAssertEqual(try download(server.url("/")).get(), Data("ok".utf8)) }
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertFalse(server.requests.contains { $0.text.lowercased().contains("\r\ncookie:") })
        for configuration in network.configurations {
            XCTAssertNil(configuration.httpCookieStorage)
            XCTAssertFalse(configuration.httpShouldSetCookies)
            XCTAssertEqual(configuration.httpCookieAcceptPolicy, .never)
            XCTAssertNil(configuration.urlCredentialStorage)
            XCTAssertNil(configuration.urlCache)
            XCTAssertEqual(configuration.requestCachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
        }
    }

    func testAProxyFromTheEnvironmentGetsNoRequest() throws {
        let proxy = try server { _ in self.sized("proxy") }
        let server = try server { _ in self.sized("direct") }
        setTestEnvironment("http_proxy", proxy.url("").absoluteString)
        defer { setTestEnvironment("http_proxy", nil) }
        #if canImport(FoundationNetworking)
        assertRefused(try download(server.url("/")), .unavailable("Networking is unavailable"))
        XCTAssertTrue(server.requests.isEmpty)
        #else
        XCTAssertEqual(try download(server.url("/")).get(), Data("direct".utf8))
        #endif
        XCTAssertTrue(proxy.requests.isEmpty)
    }

    func testEveryProxyVariableCounts() {
        for name in ["http_proxy", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY", "ws_proxy", "wss_proxy"] {
            XCTAssertTrue(LoomPluginNetwork.hasEnvironmentProxy(["PATH": "/bin", name: "http://127.0.0.1:1"]), name)
            XCTAssertFalse(LoomPluginNetwork.hasEnvironmentProxy([name: ""]), name)
        }
        XCTAssertFalse(LoomPluginNetwork.hasEnvironmentProxy(["PATH": "/bin", "no_proxy": "*"]))
    }

    func testABotCallKeepsErrorStatusesAndItsOwnRules() throws {
        let target = try server { _ in self.sized("{}") }
        let server = try server { request in
            switch request.path {
            case "/moved": return self.reply("307 Temporary Redirect", ["Location: \(target.url("/api"))", "Content-Length: 0"])
            case "/large": return self.reply(body: String(repeating: "a", count: 1 << 20))
            default: return self.reply("401 Unauthorized", ["Content-Length: 2"], body: "{}")
            }
        }
        func send(_ path: String) throws -> Result<(Int, Data), Error> {
            var request = URLRequest(url: server.url(path))
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            request.setValue("TMA secret", forHTTPHeaderField: "Authorization")
            return try result { LoomPluginNetwork.send(request, limit: LoomPluginBot.responseBytes, timeout: 10, complete: $0) }
        }
        let answer = try send("/denied").get()
        XCTAssertEqual(answer.0, 401)
        XCTAssertEqual(answer.1, Data("{}".utf8))
        for (path, expected) in [("/moved", refused), ("/large", overLimit)] {
            guard case let .failure(error) = try send(path) else { XCTFail(path); continue }
            XCTAssertEqual(error as? LoomPluginError, expected, path)
        }
        XCTAssertTrue(target.requests.isEmpty, "the sign-in never leaves the declared origin")
    }

    func testWithoutAPlatformSessionNothingIsSent() throws {
        Platform.install(Platform.headless())
        let server = try server { _ in self.sized("ok") }
        assertRefused(try download(server.url("/")), .unavailable("Networking is unavailable"))
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testASocketStaysOnItsHostAndScheme() throws {
        for (initial, final, accepted) in [
            ("wss://127.0.0.1/room", "https://127.0.0.1/room", true), ("wss://127.0.0.1/room", "wss://127.0.0.1/room", true),
            ("WSS://Chat.Example.Com/room", "https://chat.example.com/room", true), ("wss://chat.example.com/room", "HTTPS://Chat.Example.Com/room", true),
            ("wss://127.0.0.1/room", "https://127.0.0.2/room", false), ("wss://127.0.0.1/room", "http://127.0.0.1/room", false), ("wss://127.0.0.1/room", "ws://127.0.0.1/room", false)
        ] {
            let events = try socketEvents(initial) { $0.open(URLRequest(url: URL(string: final)!)) }
            XCTAssertEqual(events.first, accepted ? .opened : .closed(code: 1008, reason: "redirect"), "\(initial) -> \(final)")
        }
        XCTAssertEqual(try socketEvents { $0.open(nil) }, [.closed(code: 1008, reason: "redirect")])
        XCTAssertEqual(try socketEvents {
            XCTAssertNil($0.redirect(URLRequest(url: URL(string: "https://127.0.0.1/other")!)))
            $0.complete(nil)
        }, [.closed(code: 1006, reason: "redirect")])
    }

    private func socketEvents(_ initial: String = "wss://127.0.0.1/room", _ drive: (PlatformSessionHandlers) -> Void) throws -> [LoomPluginSocketEvent] {
        guard #available(macOS 10.15, *) else { throw XCTSkip("URLSessionWebSocketTask needs macOS 10.15") }
        var events: [LoomPluginSocketEvent] = []
        let connection = LoomPluginSocketURLSession().connect(try XCTUnwrap(URL(string: initial))) { events.append($0) }
        drive(try XCTUnwrap(network.handlers.last))
        connection.close(code: 1000)
        return events
    }

    func testASocketRedirectReachesNoSecondHost() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("URLSessionWebSocketTask needs macOS 10.15") }
        let target = try server { _ in self.sized("") }
        let source = try server { _ in self.reply("302 Found", ["Location: \(target.url("/room"))", "Content-Length: 0"]) }
        var events: [LoomPluginSocketEvent] = []
        let connection = LoomPluginSocketURLSession().connect(source.url("/room", scheme: "ws")) { events.append($0) }
        let deadline = Date(timeIntervalSinceNow: 10)
        while events.isEmpty, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        connection.close(code: 1000)
        guard case .closed? = events.first else { return XCTFail("\(events)") }
        #if !canImport(FoundationNetworking)
        XCTAssertEqual(source.requests.map(\.path), ["/room"])
        #endif
        XCTAssertTrue(target.requests.isEmpty)
    }
}
