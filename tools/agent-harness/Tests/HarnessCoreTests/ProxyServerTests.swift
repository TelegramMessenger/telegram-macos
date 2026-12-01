import XCTest
@testable import HarnessCore

final class StubProtocol: URLProtocol {
    static var requests: [URLRequest] = []
    static var bodies: [Data] = []
    static var respond: (URLRequest) -> (Int, [String: String], Data) = { _ in (200, [:], Data()) }
    static var silentRequests = 0
    static var stallAfter: Int?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
            stream.close()
        }
        StubProtocol.requests.append(request)
        StubProtocol.bodies.append(body)
        let (status, headers, data) = StubProtocol.respond(request)
        if StubProtocol.silentRequests > 0 {
            StubProtocol.silentRequests -= 1
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let stallAfter = StubProtocol.stallAfter {
            client?.urlProtocol(self, didLoad: data.prefix(stallAfter))
            return
        }
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

func exchange(_ raw: String, serve: @escaping (Int32) -> Void) -> (head: String, body: String) {
    var fds: [Int32] = [0, 0]
    precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
    let data = Data(raw.utf8)
    _ = data.withUnsafeBytes { write(fds[1], $0.baseAddress, data.count) }
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        serve(fds[0])
        close(fds[0])
        done.signal()
    }
    _ = done.wait(timeout: .now() + 10)
    var response = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = read(fds[1], &buffer, buffer.count)
        if count <= 0 { break }
        response.append(buffer, count: count)
    }
    close(fds[1])
    let text = String(data: response, encoding: .utf8) ?? ""
    let parts = text.components(separatedBy: "\r\n\r\n")
    return (parts[0], parts.dropFirst().joined(separator: "\r\n\r\n"))
}

final class ProxyServerTests: XCTestCase {
    private var proxy: ProxyServer!

    override func setUp() {
        StubProtocol.requests = []
        StubProtocol.bodies = []
        UpstreamFetcher.protocolClasses = [StubProtocol.self]
        var config = HarnessConfig.default
        config.maxTokens = 100
        proxy = ProxyServer(config: config, llmKey: "sk-or-real", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil)
    }

    override func tearDown() {
        UpstreamFetcher.protocolClasses = nil
    }

    func testLLMRequestGetsRealKeyAndPolicy() throws {
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream", "Content-Encoding": "gzip"], Data("data: {\"ok\":1}\n\n".utf8)) }
        let body = "{\"model\":\"some/other\",\"max_tokens\":5000,\"stream\":true}"
        let result = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: proxy.serve)
        XCTAssertTrue(result.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertFalse(result.head.lowercased().contains("content-encoding"))
        XCTAssertEqual(result.body, "data: {\"ok\":1}\n\n")
        let upstream = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(upstream.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(upstream.value(forHTTPHeaderField: "Authorization"), "Bearer sk-or-real")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any])
        XCTAssertEqual(sent["model"] as? String, HarnessConfig.default.model)
        XCTAssertEqual((sent["max_tokens"] as? NSNumber)?.intValue, 100)
    }

    func testBootstrapCarriesAgentKeyButNotProviderKey() {
        let result = exchange("GET /harness/bootstrap.sh HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertTrue(result.body.contains("agent-key-0123456789"))
        XCTAssertFalse(result.body.contains("sk-or-real"))
    }

    func testTelegramAndUnknownRoutesNeverLeaveHost() {
        XCTAssertTrue(exchange("POST /telegram/bot1:x/sendMessage HTTP/1.1\r\nContent-Length: 0\r\n\r\n", serve: proxy.serve).head.hasPrefix("HTTP/1.1 404"))
        XCTAssertTrue(exchange("GET /http://evil.example/ HTTP/1.1\r\n\r\n", serve: proxy.serve).head.hasPrefix("HTTP/1.1 404"))
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testNoKeyModeRefusesModelCalls() {
        let provisioning = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let result = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: provisioning.serve)
        XCTAssertTrue(result.head.hasPrefix("HTTP/1.1 403"), "a status clients don't retry, so the setup warm-up ends at once instead of backing off for minutes")
        XCTAssertTrue(result.body.contains("no model key in this mode"))
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }
}

final class UpstreamHangupTests: XCTestCase {
    override func setUp() {
        StubProtocol.requests = []
        StubProtocol.bodies = []
        StubProtocol.silentRequests = 0
        StubProtocol.stallAfter = nil
        UpstreamFetcher.protocolClasses = [StubProtocol.self]
    }

    override func tearDown() {
        StubProtocol.silentRequests = 0
        UpstreamFetcher.protocolClasses = nil
    }

    func testTheModelRequestIsCancelledWhenTheAgentHangsUpWhileTheModelIsSilent() throws {
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream"], Data()) }
        StubProtocol.silentRequests = 1
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        var one: Int32 = 1
        setsockopt(fds[0], SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        defer { close(fds[0]) }
        let finished = expectation(description: "fetch returned")
        var result: UpstreamFetcher.Result?
        DispatchQueue.global().async {
            result = UpstreamFetcher.fetch(URLRequest(url: URL(string: "https://api.example.com/v1/chat/completions")!), writer: SocketWriter(fd: fds[0]), mode: .stream)
            finished.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)
        close(fds[1])
        wait(for: [finished], timeout: UpstreamFetcher.hangupCheck * 2 + 2)
        XCTAssertEqual(result?.hungUp, true, "the provider isn't kept busy for a reply nobody will read")
    }

    func testVMConnectionsHaveReadAndWriteLimits() {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        proxy.accept(fd: fds[0])
        var value = timeval()
        var size = socklen_t(MemoryLayout<timeval>.size)
        getsockopt(fds[0], SOL_SOCKET, SO_SNDTIMEO, &value, &size)
        XCTAssertEqual(value.tv_sec, ProxyServer.replyWait, "a VM client that stops reading can't block a shared stream lane for long")
        getsockopt(fds[0], SOL_SOCKET, SO_RCVTIMEO, &value, &size)
        XCTAssertEqual(value.tv_sec, ProxyServer.requestWait)
        close(fds[1])
    }
}

extension HTTPRequest {
    var startedFresh: Bool {
        return header("X-Fake-Fresh") == "1"
    }
}

final class FakeHermes {
    private let lock = NSLock()
    private var received: [HTTPRequest] = []
    private var seen = Set<String>()
    var delegation = false
    private var delivered: [String: [String]] = [:]
    var nextSession = 1
    var status = 200
    var hang = false
    var namesRunAfter: TimeInterval = 0
    var rejectedModel: String?
    var answer: ((_ text: String, _ request: HTTPRequest) -> String)?
    var failing: ((HTTPRequest) -> Bool)?
    var hangs: ((HTTPRequest) -> Bool)?
    var hangTool: ((HTTPRequest) -> String)?
    var breaksOff: ((HTTPRequest) -> DispatchSemaphore?)?

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    func connect() throws -> Int32 {
        var fds: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        var noSignal: Int32 = 1
        for fd in fds {
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        }
        let serverFd = fds[1]
        DispatchQueue.global().async { [self] in
            defer { close(serverFd) }
            guard var request = try? HTTPRequestReader(source: FileDescriptorSource(fd: serverFd)).readRequest() else { return }
            lock.lock()
            if request.path == "/v1/chat/completions", request.header("X-Hermes-Session-Id").map({ seen.insert($0).inserted }) ?? true {
                request.headers.append(("X-Fake-Fresh", "1"))
            }
            received.append(request)
            lock.unlock()
            let writer = SocketWriter(fd: serverFd)
            if request.path == "/health" {
                writer.respondJSON(status: 200, ["status": "ok"])
                return
            }
            guard status == 200, failing?(request) != true else {
                writer.respondJSON(status: status == 200 ? 500 : status, ["error": ["message": "boom"]])
                return
            }
            if let rejectedModel, ((try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any])?["model"] as? String == rejectedModel {
                writer.writeHead(status: 200, headers: [("Content-Type", "text/event-stream")], contentLength: nil)
                writer.write(Data("data: {\"error\": {\"message\": \"permission_denied\"}}\n\n".utf8))
                return
            }
            let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            var text = ((object?["messages"] as? [[String: Any]])?.last?["content"] as? String) ?? ""
            lock.lock()
            let explicit = request.header("X-Hermes-Session-Id")
            let session = explicit ?? AgentLink.derivedSessionId(text)
            if explicit == nil {
                nextSession += 1
            }
            if delegation, text.contains("delegate:") {
                if explicit != nil {
                    delivered[session, default: []].append("subagent result: 42")
                    text = "subagents dispatched in the background; their results arrive with your next message"
                } else {
                    text = "subagent result: 42"
                }
            } else if let pending = delivered.removeValue(forKey: session) {
                text = pending.joined(separator: "\n") + "\n" + text
            }
            lock.unlock()
            if object?["stream"] as? Bool == true {
                let cut = breaksOff?(request)
                writer.writeHead(status: 200, headers: [("Content-Type", "text/event-stream"), ("X-Hermes-Session-Id", session)], contentLength: cut == nil ? nil : 1 << 20)
                writer.write(Data("event: hermes.tool.progress\ndata: {\"tool\":\"terminal\"}\n\n".utf8))
                if let cut {
                    cut.wait()
                    return
                }
                if hang || hangs?(request) == true {
                    if namesRunAfter > 0 {
                        Thread.sleep(forTimeInterval: namesRunAfter)
                    }
                    writer.write(Data("data: {\"id\":\"chatcmpl-fake\",\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n".utf8))
                    writer.write(Data("event: hermes.tool.progress\ndata: {\"tool\":\"\(hangTool?(request) ?? "terminal")\",\"toolCallId\":\"t1\",\"status\":\"running\"}\n\n".utf8))
                    var byte: UInt8 = 0
                    while read(serverFd, &byte, 1) > 0 {}
                    return
                }
                for piece in answer.map({ [$0(text, request)] }) ?? ["echo", ": ", text] {
                    let chunk = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": piece]]]])
                    writer.write(Data("data: ".utf8) + chunk + Data("\n\n".utf8))
                }
                writer.write(Data("data: [DONE]\n\n".utf8))
                return
            }
            let body = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": answer?(text, request) ?? " echo: \(text) "]]]])
            writer.writeHead(status: 200, headers: [("Content-Type", "application/json"), ("X-Hermes-Session-Id", session)], contentLength: nil)
            writer.write(body)
        }
        return fds[0]
    }
}

final class AgentBridgeTests: XCTestCase {
    func testARefusedLaneFallsBackToTheDefaultRouteAndStaysOff() throws {
        let hermes = FakeHermes()
        hermes.rejectedModel = AgentLane.fast.route
        let link = AgentLink(apiKey: "agent-key", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let first = try link.message(chat: "42", text: "hi", lane: .fast, onDelta: { _ in })
        XCTAssertEqual(first.text, "echo: hi")
        let second = try link.message(chat: "42", text: "again", lane: .fast, onDelta: { _ in })
        XCTAssertEqual(second.text, "echo: again")
        let models = hermes.requests.filter { $0.path == "/v1/chat/completions" }.compactMap { ((try? JSONSerialization.jsonObject(with: $0.body)) as? [String: Any])?["model"] as? String }
        XCTAssertEqual(models, [AgentLane.fast.route, "hermes-agent", "hermes-agent"])
    }

    func testStopEndsARunningTurnAndTheNextOneWorks() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "agent-key", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        XCTAssertFalse(link.cancel(chat: "42"))
        hermes.hang = true
        let progressed = expectation(description: "progress")
        let finished = expectation(description: "finished")
        var outcome: Error?
        DispatchQueue.global().async {
            do {
                _ = try link.message(chat: "42", text: "long job", onDelta: { _ in }, onProgress: { _ in progressed.fulfill() })
            } catch {
                outcome = error
            }
            finished.fulfill()
        }
        wait(for: [progressed], timeout: 5)
        XCTAssertTrue(link.isRunning(chat: "42"))
        XCTAssertEqual(link.runningCount, 1)
        XCTAssertFalse(link.cancel(chat: "7"))
        XCTAssertTrue(link.cancel(chat: "42"))
        wait(for: [finished], timeout: 5)
        guard case .cancelled? = outcome as? AgentLinkError else {
            return XCTFail("expected a cancelled turn, got \(String(describing: outcome))")
        }
        XCTAssertFalse(link.isRunning(chat: "42"))
        hermes.hang = false
        XCTAssertEqual(try link.message(chat: "42", text: "next", onDelta: { _ in }).text, "echo: next")
    }

    func testMessagesKeepOneSessionPerChat() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "agent-key", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))

        XCTAssertEqual(try link.message(chat: "42", text: "hi").text, "echo: hi")
        let again = try link.message(chat: "42", text: "again").sessionId
        let other = try link.message(chat: "7", text: "other").sessionId
        XCTAssertTrue(again?.hasPrefix("dictator-") == true, "Dictator names the Hermes session itself")
        XCTAssertNotEqual(again, other)

        let chats = hermes.requests.filter { $0.path == "/v1/chat/completions" }
        XCTAssertEqual(chats.count, 3)
        XCTAssertEqual(chats[0].header("Authorization"), "Bearer agent-key")
        XCTAssertEqual(chats[0].header("X-Hermes-Session-Id"), again, "the first turn already carries the id")
        XCTAssertTrue(chats[0].startedFresh)
        XCTAssertEqual(chats[1].header("X-Hermes-Session-Id"), again)
        XCTAssertFalse(chats[1].startedFresh)
        XCTAssertEqual(chats[0].header("X-Hermes-Session-Key"), "telegram-chat-42")
        XCTAssertEqual(chats[2].header("X-Hermes-Session-Key"), "telegram-chat-7")
        XCTAssertEqual(link.chat(forAgentSession: again ?? ""), "42")

        link.reset(chat: "42")
        _ = try link.message(chat: "42", text: "fresh")
        XCTAssertTrue(hermes.requests.last?.startedFresh == true)
    }

    func testCompactSummarizesInSessionThenStartsFresh() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), link: link, model: "m", journal: Journal(url: nil))
        _ = try link.message(chat: "42", text: "hi")
        let body = "{\"chat\":42,\"history\":[{\"role\":\"user\",\"text\":\"hi\"}]}"
        let response = exchange("POST /v1/compact HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        let summary = try XCTUnwrap(((try? JSONSerialization.jsonObject(with: Data(response.body.utf8))) as? [String: Any])?["summary"] as? String, response.body)
        XCTAssertTrue(summary.contains("compact this conversation"))
        XCTAssertFalse(hermes.requests.last?.startedFresh ?? true, "the summary is asked in the existing session")
        _ = try link.message(chat: "42", text: "next", history: [ChatTurn(role: "summary", text: summary)])
        XCTAssertTrue(hermes.requests.last?.startedFresh == true)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Summary of the earlier conversation"))
        XCTAssertTrue(exchange("POST /v1/compact HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: server.serve).head.hasPrefix("HTTP/1.1 400"))
    }

    func testNotReadyAndErrorsAreReported() {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertThrowsError(try link.message(chat: "1", text: "hi")) { error in
            XCTAssertEqual((error as? AgentLinkError)?.description, AgentLinkError.agentNotReady.description)
        }
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.status = 500
        XCTAssertThrowsError(try link.message(chat: "1", text: "hi")) { error in
            XCTAssertEqual((error as? AgentLinkError)?.description, "the agent returned 500: boom")
        }
    }

    func testClientServerRoutes() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), link: link, model: "m", journal: Journal(url: nil))

        let status = exchange("GET /v1/status HTTP/1.1\r\n\r\n", serve: server.serve)
        XCTAssertTrue(status.body.contains("\"ready\":true"))

        let body = "{\"chat\":\"123\",\"text\":\"hello\"}"
        let reply = exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        XCTAssertTrue(reply.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: String], ["reply": "echo: hello"])

        let bad = "{\"chat\":\"../etc\",\"text\":\"x\"}"
        XCTAssertTrue(exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(bad.utf8.count)\r\n\r\n\(bad)", serve: server.serve).head.hasPrefix("HTTP/1.1 400"))
    }

    func testStreamedRepliesArriveAsDeltas() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var deltas: [String] = []
        let reply = try link.message(chat: "9", text: "hi") { deltas.append($0) }
        XCTAssertEqual(deltas, ["echo", ": ", "hi"])
        XCTAssertEqual(reply.text, "echo: hi")
        XCTAssertTrue(reply.sessionId?.hasPrefix("dictator-") == true)

        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), link: link, model: "m", journal: Journal(url: nil))
        let body = "{\"chat\":\"9\",\"text\":\"yo\",\"stream\":true}"
        let streamed = exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        XCTAssertTrue(streamed.head.contains("application/x-ndjson"))
        let lines = streamed.body.split(separator: "\n").map { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String] }
        XCTAssertNotNil(lines.first??["turn"], "the stream names its turn first")
        XCTAssertEqual(Array(lines.dropFirst()), [["delta": "echo"], ["delta": ": "], ["delta": "yo"], ["reply": "echo: yo"]])
    }

    func testUnixSocketEndToEnd() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let path = NSTemporaryDirectory() + "ah-\(getpid()).sock"
        let server = ClientServer(socketURL: URL(fileURLWithPath: path), link: link, model: "m", journal: Journal(url: nil))
        try server.start()
        defer { server.stop() }
        var info = stat()
        XCTAssertEqual(stat(path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        let response = try UnixSocketClient.request(socket: path, method: "POST", path: "/v1/message", json: ["chat": 5, "text": "ping"])
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: response.body) as? [String: String], ["reply": "echo: ping"])
    }
}

final class GuestLogTests: XCTestCase {
    func testGuestLogDropsNoiseAndNamesTheAgent() {
        XCTAssertEqual(ProxyServer.guestLogLine("hermes: Started hermes-gateway.service"), "agent: Started hermes-gateway.service")
        XCTAssertNil(ProxyServer.guestLogLine("hermes: tar: Ignoring unknown extended header keyword 'LIBARCHIVE.xattr.com.apple.provenance'"))
        XCTAssertNil(ProxyServer.guestLogLine("hermes: │           ☤ Hermes Gateway Starting...                 │"))
        XCTAssertEqual(ProxyServer.guestLogLine("bootstrap: configured"), "bootstrap: configured")
    }
}
