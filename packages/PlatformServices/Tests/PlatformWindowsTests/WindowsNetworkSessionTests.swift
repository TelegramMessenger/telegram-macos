#if canImport(FoundationNetworking)
import FoundationNetworking
import PlatformWindows
import XCTest
@testable import PlatformServices

final class WindowsNetworkSessionTests: XCTestCase {
    private final class NoSource: WindowsNetworkSource {
        func currentNetworkState() -> WindowsNetworkState? { nil }
        func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class Visit {
        var redirects: [URLRequest] = [], responses: [Int] = [], events: [String] = []
        var received = 0, completions = 0
        var error: URLError?
        var allowed = true, follows = false, limit = Int.max
    }

    private static let flood = 4096
    private var servers: [LocalSessionServer] = []
    private var sessions: [URLSession] = []

    override func tearDown() {
        sessions.forEach { $0.invalidateAndCancel() }
        servers.forEach { $0.stop() }
        (sessions, servers) = ([], [])
        super.tearDown()
    }

    private func server(_ answer: @escaping (String) -> [LocalSessionServer.Step]) throws -> LocalSessionServer {
        let server = try XCTUnwrap(LocalSessionServer(answer))
        servers.append(server)
        return server
    }

    private func url(_ server: LocalSessionServer, _ path: String = "/", scheme: String = "http") throws -> URL {
        try XCTUnwrap(URL(string: "\(scheme)://127.0.0.1:\(server.port)\(path)"))
    }

    private func session(_ visit: Visit, _ done: XCTestExpectation, _ configuration: URLSessionConfiguration = .ephemeral) throws -> URLSession {
        var handlers = PlatformSessionHandlers()
        handlers.redirect = {
            XCTAssertTrue(Thread.isMainThread)
            visit.redirects.append($0)
            return visit.follows ? $0 : nil
        }
        handlers.respond = {
            XCTAssertTrue(Thread.isMainThread)
            visit.responses.append(($0 as? HTTPURLResponse)?.statusCode ?? 0)
            return visit.allowed
        }
        handlers.receive = {
            XCTAssertTrue(Thread.isMainThread)
            visit.received += $0.count
            return visit.received <= visit.limit
        }
        handlers.open = { _ in visit.events.append("open") }
        handlers.close = { visit.events.append("close \($0)") }
        handlers.complete = {
            visit.completions += 1
            visit.error = $0 as? URLError
            if $0 != nil { XCTAssertNotNil(visit.error) }
            visit.events.append("complete")
            done.fulfill()
        }
        let session = try XCTUnwrap(WindowsNetwork(source: NoSource()).session(configuration, handlers: handlers))
        sessions.append(session)
        return session
    }

    @discardableResult
    private func load(_ request: URLRequest, _ visit: Visit = Visit(), _ configuration: URLSessionConfiguration = .ephemeral) throws -> Visit {
        let done = expectation(description: "complete")
        try session(visit, done, configuration).dataTask(with: request).resume()
        wait(for: [done], timeout: 20)
        return visit
    }

    private func settle(_ seconds: TimeInterval = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func assertStops(_ server: LocalSessionServer, _ connections: Int = 1, line: UInt = #line) {
        let end = Date().addingTimeInterval(10)
        while server.finishedConnections < connections, Date() < end { settle(0.05) }
        XCTAssertEqual(server.finishedConnections, connections, line: line)
        XCTAssertLessThan(server.sent, Self.flood * LocalSessionServer.piece / 2, line: line)
    }

    func testAnAcceptedResponseIsDeliveredWhole() throws {
        let server = try server { _ in LocalSessionServer.endless(pieces: 20) }
        let visit = try load(URLRequest(url: url(server)))
        XCTAssertEqual(visit.responses, [200])
        XCTAssertEqual(visit.received, 20 * LocalSessionServer.piece)
        XCTAssertNil(visit.error)
    }

    func testARefusedResponseDeliversNothingAndStops() throws {
        let server = try server { _ in LocalSessionServer.endless(pieces: Self.flood) }
        let visit = Visit()
        visit.allowed = false
        try load(URLRequest(url: url(server)), visit)
        XCTAssertEqual(visit.error?.code, .cancelled)
        assertStops(server)
        XCTAssertEqual(visit.received, 0)
        XCTAssertEqual(visit.completions, 1)
    }

    func testASmallRefusedResponseIsNotTakenForSuccess() throws {
        let server = try server { _ in [LocalSessionServer.reply("200 OK", body: "secret")] }
        for _ in 0..<100 {
            let visit = Visit()
            visit.allowed = false
            try load(URLRequest(url: url(server)), visit)
            XCTAssertEqual(visit.received, 0)
            XCTAssertEqual(visit.error?.code, .cancelled)
            XCTAssertEqual(visit.completions, 1)
        }
    }

    func testNothingArrivesAfterTheLimitAndTheTransferStops() throws {
        let server = try server { _ in LocalSessionServer.endless(pieces: Self.flood) }
        let visit = Visit()
        visit.limit = 100_000
        var pieces: [Int] = []
        let done = expectation(description: "complete")
        var handlers = PlatformSessionHandlers()
        handlers.respond = { _ in true }
        handlers.receive = {
            pieces.append($0.count)
            return pieces.reduce(0, +) <= visit.limit
        }
        handlers.complete = {
            visit.error = $0 as? URLError
            done.fulfill()
        }
        let session = try XCTUnwrap(WindowsNetwork(source: NoSource()).session(.ephemeral, handlers: handlers))
        sessions.append(session)
        session.dataTask(with: try url(server)).resume()
        wait(for: [done], timeout: 20)
        assertStops(server)
        XCTAssertEqual(visit.error?.code, .cancelled)
        XCTAssertLessThanOrEqual(pieces.dropLast().reduce(0, +), visit.limit)
        XCTAssertGreaterThan(pieces.reduce(0, +), visit.limit)
    }

    func testARefusedRedirectIsNotFollowed() throws {
        let target = try server { _ in [LocalSessionServer.reply("200 OK")] }
        let source = try server { _ in [LocalSessionServer.reply("302 Found", ["Location: http://127.0.0.1:\(target.port)/next"])] }
        let visit = try load(URLRequest(url: url(source)))
        XCTAssertEqual(visit.redirects.map { $0.url?.path }, ["/next"])
        XCTAssertEqual(visit.responses, [302])
        settle()
        XCTAssertTrue(target.requests.isEmpty)
    }

    func testASecretStaysWithItsServerWhenARedirectLeaves() throws {
        let target = try server { _ in [LocalSessionServer.reply("200 OK", body: "page")] }
        let source = try server { $0 == "/near" ? [LocalSessionServer.reply("302 Found", ["Location: http://127.0.0.1:\(target.port)/far"])]
            : [LocalSessionServer.reply("302 Found", ["Location: /near"])] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["X-Session-Key": "made-up-one"]
        var request = URLRequest(url: try url(source))
        request.setValue("Bearer made-up-two", forHTTPHeaderField: "Authorization")
        request.setValue("name=made-up-three", forHTTPHeaderField: "Cookie")
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        let visit = Visit()
        visit.follows = true
        try load(request, visit, configuration)
        XCTAssertNil(visit.error)
        XCTAssertEqual(visit.received, 4)
        XCTAssertEqual(source.requests.count, 2)
        for request in source.requests {
            for secret in ["made-up-one", "made-up-two", "made-up-three"] { XCTAssertTrue(request.contains(secret), secret) }
        }
        let far = try XCTUnwrap(target.requests.first)
        XCTAssertFalse(far.contains("made-up"))
        XCTAssertTrue(far.contains("text/plain"))
    }

    func testABodyIsNotSentToAnotherServer() throws {
        let target = try server { _ in [LocalSessionServer.reply("200 OK")] }
        let source = try server { _ in [LocalSessionServer.reply("307 Temporary Redirect", ["Location: http://127.0.0.1:\(target.port)/"])] }
        var request = URLRequest(url: try url(source))
        request.httpMethod = "POST"
        request.httpBody = Data("card=made-up".utf8)
        let visit = Visit()
        visit.follows = true
        try load(request, visit)
        XCTAssertTrue(visit.redirects.isEmpty)
        settle()
        XCTAssertTrue(target.requests.isEmpty)
    }

    func testRedirectsNeverLoseEncryptionOrLeaveTheWeb() throws {
        func next(_ source: String, _ target: String) throws -> URL? {
            SessionRedirect.next(from: URL(string: source), URLRequest(url: try XCTUnwrap(URL(string: target))))?.url
        }
        for (source, target) in [("https://a.test/", "http://a.test/"), ("https://a.test/", "http://b.test/"), ("wss://a.test/", "ws://a.test/"),
                                 ("wss://a.test/", "http://a.test/"), ("http://a.test/", "file:///c:/secret"), ("http://a.test/", "ftp://a.test/"),
                                 ("https://a.test/", "data:text/plain,a")] {
            XCTAssertNil(try next(source, target), "\(source) \(target)")
        }
        for (source, target) in [("http://a.test/", "https://a.test/"), ("https://a.test/", "https://b.test/"), ("wss://a.test/", "https://a.test/"),
                                 ("HTTPS://A.test/", "https://a.test:443/b")] {
            XCTAssertEqual(try next(source, target)?.absoluteString, target)
        }
    }

    func testOnlyTheSameServerSeesTheHeadersOfTheCaller() throws {
        func key(_ target: String) throws -> String? {
            var request = URLRequest(url: try XCTUnwrap(URL(string: target)))
            request.setValue("made-up", forHTTPHeaderField: "X-Key")
            return SessionRedirect.next(from: URL(string: "https://a.test/"), request)?.value(forHTTPHeaderField: "X-Key")
        }
        XCTAssertEqual(try key("https://a.test:443/b"), "made-up")
        for target in ["https://a.test:444/", "https://b.a.test/", "https://b.test/"] { XCTAssertNil(try key(target), target) }
    }

    func testTheCallerCannotFollowARedirectOffTheWeb() throws {
        let server = try server { _ in [LocalSessionServer.reply("302 Found", ["Location: /next"])] }
        var handlers = PlatformSessionHandlers(), asked = 0, responses: [Int] = []
        let done = expectation(description: "complete")
        handlers.redirect = { _ in
            asked += 1
            return URL(string: "file:///c:/windows/win.ini").map { URLRequest(url: $0) }
        }
        handlers.respond = {
            responses.append(($0 as? HTTPURLResponse)?.statusCode ?? 0)
            return true
        }
        handlers.complete = {
            XCTAssertNil($0)
            done.fulfill()
        }
        let session = try XCTUnwrap(WindowsNetwork(source: NoSource()).session(.ephemeral, handlers: handlers))
        sessions.append(session)
        session.dataTask(with: try url(server)).resume()
        wait(for: [done], timeout: 20)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(responses, [302])
        XCTAssertEqual(server.requests.count, 1)
    }

    func testACancelledTransferEndsOnce() throws {
        let server = try server { _ in LocalSessionServer.endless(pieces: Self.flood) }
        let visit = Visit(), done = expectation(description: "complete")
        let session = try session(visit, done), task = session.dataTask(with: try url(server))
        task.resume()
        let end = Date().addingTimeInterval(10)
        while visit.received == 0, Date() < end { settle(0.01) }
        session.invalidateAndCancel()
        wait(for: [done], timeout: 20)
        assertStops(server)
        XCTAssertEqual(visit.error?.code, .cancelled)
        XCTAssertEqual(visit.completions, 1)
    }

    func testASilentServerTimesOut() throws {
        let server = try server { _ in [.wait(4)] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1
        XCTAssertEqual(try load(URLRequest(url: url(server)), Visit(), configuration).error?.code, .timedOut)
    }

    func testAServerThatDripsEndsAtTheLimitOfTheWholeTransfer() throws {
        let drip = Array(repeating: [LocalSessionServer.Step.text("a"), .wait(0.2)], count: 40).flatMap { $0 }
        let server = try server { _ in [.text("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n")] + drip }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 1
        let start = Date(), visit = try load(URLRequest(url: url(server)), Visit(), configuration)
        XCTAssertEqual(visit.error?.code, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
    }

    func testCookiesAndPagesAreNotKept() throws {
        let server = try server { _ in [LocalSessionServer.reply("200 OK", ["Set-Cookie: id=made-up; Max-Age=9999", "Cache-Control: max-age=9999"], body: "page")] }
        let address = try url(server)
        for _ in 0..<2 { XCTAssertEqual(try load(URLRequest(url: address), Visit(), .default).received, 4) }
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertFalse(server.requests[1].contains("made-up"))
        XCTAssertEqual(HTTPCookieStorage.shared.cookies(for: address) ?? [], [])
        XCTAssertNil(URLCache.shared.cachedResponse(for: URLRequest(url: address)))
    }

    private func visitSocket(_ steps: [LocalSessionServer.Step], messages: Int = 0) throws -> (visit: Visit, received: [String]) {
        let server = try server { _ in steps }
        let visit = Visit(), done = expectation(description: "complete")
        visit.follows = false
        let task = try session(visit, done).webSocketTask(with: url(server, scheme: "ws"))
        var received: [String] = []
        for _ in 0..<messages {
            task.receive { if case let .success(.string(text)) = $0 { DispatchQueue.main.async { received.append(text) } } }
        }
        task.resume()
        wait(for: [done], timeout: 20)
        settle(0.1)
        return (visit, received)
    }

    func testAWebSocketReportsItsCloseCode() throws {
        let hello: [UInt8] = [0x81, 5] + Array("hello".utf8)
        for code in [1000, 1001, 1008] {
            let (visit, received) = try visitSocket([.accept, .bytes(hello), .wait(0.2), .bytes([0x88, 2, UInt8(code >> 8), UInt8(code & 255)]), .wait(0.2)], messages: 1)
            XCTAssertEqual(received, ["hello"])
            XCTAssertEqual(visit.events, ["open", "close \(code)", "complete"])
        }
    }

    func testAWebSocketThatBreaksHasNoCloseCode() throws {
        let visit = try visitSocket([.accept, .wait(0.2)]).visit
        XCTAssertEqual(visit.events.first, "open")
        XCTAssertEqual(visit.events.last, "complete")
        XCTAssertFalse(visit.events.contains("close 1000"))
    }

    func testARefusedRedirectNeverOpensAWebSocket() throws {
        let visit = try visitSocket([LocalSessionServer.reply("302 Found", ["Location: /next"])]).visit
        XCTAssertEqual(visit.events, ["complete"])
        XCTAssertNotNil(visit.error)
    }

    func testAnOrdinaryPageNeverOpensAWebSocket() throws {
        let visit = try visitSocket([LocalSessionServer.reply("200 OK", body: "page")]).visit
        XCTAssertEqual(visit.events, ["complete"])
        XCTAssertNotNil(visit.error)
    }
}
#endif
