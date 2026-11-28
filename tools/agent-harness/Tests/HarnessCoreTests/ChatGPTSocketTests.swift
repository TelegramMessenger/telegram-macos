import Network
import XCTest
@testable import HarnessCore

final class FakeResponsesServer {
    let listener: NWListener
    private let queue = DispatchQueue(label: "fake-responses")
    private let lock = NSLock()
    private var received: [[String: Any]] = []
    private var connections = 0
    var events: ([String: Any]) -> [[String: Any]]
    var closeAfterAnswer = false
    private(set) var port: UInt16 = 0

    init(events: @escaping ([String: Any]) -> [[String: Any]]) throws {
        self.events = events
        let parameters = NWParameters(tls: nil)
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        listener = try NWListener(using: parameters, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                ready.signal()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.withLock { self.connections += 1 }
            connection.start(queue: self.queue)
            self.receive(connection)
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    var requests: [[String: Any]] {
        lock.withLock { received }
    }

    var connectionCount: Int {
        lock.withLock { connections }
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil else { return }
            if let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                self.lock.withLock { self.received.append(object) }
                for event in self.events(object) {
                    let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
                    let context = NWConnection.ContentContext(identifier: "event", metadata: [metadata])
                    connection.send(content: try? JSONSerialization.data(withJSONObject: event), contentContext: context, isComplete: true, completion: .idempotent)
                }
                if self.closeAfterAnswer {
                    self.queue.asyncAfter(deadline: .now() + 0.2) {
                        connection.cancel()
                    }
                    return
                }
            }
            self.receive(connection)
        }
    }

    func stop() {
        listener.cancel()
    }
}

final class ChatGPTSocketTests: XCTestCase {
    var server: FakeResponsesServer!

    override func setUp() {
        ProxyServer.chatGPTFirstByteTimeout = 0.5
    }

    override func tearDown() {
        server?.stop()
        unsetenv("AGENT_HARNESS_CHATGPT_BASE")
        ProxyServer.chatGPTFirstByteTimeout = 45
    }

    func makeProxy() -> ProxyServer {
        var config = HarnessConfig.default
        config.use(LLMProviders.provider(id: "chatgpt")!, model: "gpt-6.1-sol")
        let proxy = ProxyServer(config: config, llmKey: "chatgpt", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil)
        let credentials = ChatGPTCredentials(clientId: "oaiapp_1", accessToken: "plan-access", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600), scopes: [ChatGPTAccount.planScope])
        proxy.chatGPT = ChatGPTAccount(store: MemoryChatGPTStore(credentials)) { _ in nil }
        return proxy
    }

    static func answer(_ text: String) -> [[String: Any]] {
        return [
            ["type": "codex.response.metadata", "headers": ["x-codex-turn-state": "t"]],
            ["type": "response.created", "response": ["id": "r1"]],
            ["type": "response.output_text.delta", "item_id": "m1", "delta": text],
            ["type": "response.completed", "response": ["id": "r1", "status": "completed", "usage": ["input_tokens": 10, "output_tokens": 2, "total_tokens": 12]]]
        ]
    }

    func completion(_ proxy: ProxyServer, _ text: String) -> (head: String, body: String) {
        let body = "{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"prompt_cache_key\":\"\(text)\",\"messages\":[{\"role\":\"system\",\"content\":\"be brief\"},{\"role\":\"user\",\"content\":\"\(text)\"}]}"
        return exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: proxy.serve)
    }

    func testAnswersStreamOverOneReusedWebSocket() throws {
        server = try FakeResponsesServer { _ in ChatGPTSocketTests.answer("pong") }
        setenv("AGENT_HARNESS_CHATGPT_BASE", "http://127.0.0.1:\(server.port)/v1", 1)
        let proxy = makeProxy()
        let first = completion(proxy, "ping")
        XCTAssertTrue(first.head.hasPrefix("HTTP/1.1 200"), first.head)
        XCTAssertTrue(first.body.contains("pong") && first.body.hasSuffix("data: [DONE]\n\n"), first.body)
        let second = completion(proxy, "ping again")
        XCTAssertTrue(second.body.contains("pong"))
        XCTAssertEqual(server.connectionCount, 1, "the second call reuses the open connection instead of a new request")
        let sent = try XCTUnwrap(server.requests.last)
        XCTAssertEqual(sent["type"] as? String, "response.create")
        XCTAssertEqual(sent["model"] as? String, "gpt-6.1-sol")
        XCTAssertEqual(sent["store"] as? Bool, false)
        XCTAssertTrue("\(sent["input"] ?? "")".contains("ping again"))
    }

    func testAConnectionTheServerClosedIsReplacedWithoutGivingUpOnWebSockets() throws {
        server = try FakeResponsesServer { _ in ChatGPTSocketTests.answer("pong") }
        server.closeAfterAnswer = true
        setenv("AGENT_HARNESS_CHATGPT_BASE", "http://127.0.0.1:\(server.port)/v1", 1)
        let proxy = makeProxy()
        XCTAssertTrue(completion(proxy, "ping").body.contains("pong"))
        Thread.sleep(forTimeInterval: 0.5)
        let second = completion(proxy, "ping again")
        XCTAssertTrue(second.body.contains("pong"), second.body)
        XCTAssertFalse(proxy.chatGPTSockets.isPaused, "an idle connection the server closed is normal, not a reason to stop using WebSockets")
        XCTAssertEqual(server.requests.count, 2, "both answers came over a WebSocket")
    }

    func testRefusalsFallBackToHTTPAndOnlyARunOfThemPausesTheWebSocket() throws {
        server = try FakeResponsesServer { _ in [["type": "error", "error": ["message": "unsupported"]]] }
        setenv("AGENT_HARNESS_CHATGPT_BASE", "http://127.0.0.1:\(server.port)/v1", 1)
        let proxy = makeProxy()
        _ = completion(proxy, "ping")
        XCTAssertFalse(proxy.chatGPTSockets.isPaused, "one refused request, such as one too long, goes over HTTP without turning WebSockets off for everyone")
        _ = completion(proxy, "ping 2")
        _ = completion(proxy, "ping 3")
        XCTAssertTrue(proxy.chatGPTSockets.isPaused, "a run of refusals means the WebSocket isn't working for this account")
        XCTAssertEqual(server.requests.count, 3)
        _ = completion(proxy, "ping 4")
        XCTAssertEqual(server.requests.count, 3, "while paused, nothing goes over the WebSocket")
    }

    func testOneConnectionIsKeptWarmWithRequestsThatGenerateNothing() throws {
        server = try FakeResponsesServer { request in
            request["generate"] as? Bool == false ? [["type": "response.created", "response": ["id": "w"]], ["type": "response.completed", "response": ["id": "w", "status": "completed"]]] : ChatGPTSocketTests.answer("pong")
        }
        let sockets = ChatGPTSockets(journal: nil)
        let base = "http://127.0.0.1:\(server.port)/v1"
        sockets.keepWarm(interval: 0.3) { (base, "plan-access", "gpt-6.1-sol") }
        defer { sockets.closeAll() }
        let deadline = Date().addingTimeInterval(5)
        while server.requests.filter({ $0["generate"] as? Bool == false }).count < 2, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertGreaterThanOrEqual(server.requests.filter { $0["generate"] as? Bool == false }.count, 2, "the warm connection gets a request that generates nothing, so the server keeps it open")
        XCTAssertEqual(server.connectionCount, ChatGPTSockets.warmWhileIdle, "two connections are opened and then kept, for the agent and a call beside it")
        let socket = try XCTUnwrap(sockets.checkout(base: base, token: "plan-access"))
        sockets.checkin(socket, reusable: true)
        XCTAssertEqual(server.connectionCount, ChatGPTSockets.warmWhileIdle, "a real request finds one ready")
        sockets.prewarm(base: base, token: "plan-access", count: ChatGPTSockets.warmOnMessage)
        let topped = Date().addingTimeInterval(3)
        while server.connectionCount < ChatGPTSockets.warmOnMessage, Date() < topped {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(server.connectionCount, ChatGPTSockets.warmOnMessage, "a message arriving tops the pool up for the sorting call, the agent and memory")
    }

    func testConnectionsThatCanNoLongerBeUsedAreReplacedByTheWarmUp() throws {
        server = try FakeResponsesServer { _ in [["type": "response.created", "response": ["id": "w"]], ["type": "response.completed", "response": ["id": "w", "status": "completed"]]] }
        let sockets = ChatGPTSockets(journal: nil)
        let base = "http://127.0.0.1:\(server.port)/v1"
        let lock = NSLock()
        var token = "old-token"
        sockets.keepWarm(interval: 0.2) { (base, lock.withLock { token }, "gpt-6.1-sol") }
        defer { sockets.closeAll() }
        func waitFor(_ count: Int) {
            let deadline = Date().addingTimeInterval(5)
            while server.connectionCount < count, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        waitFor(ChatGPTSockets.warmWhileIdle)
        XCTAssertEqual(server.connectionCount, ChatGPTSockets.warmWhileIdle)
        lock.withLock { token = "new-token" }
        waitFor(ChatGPTSockets.warmWhileIdle * 2)
        XCTAssertEqual(server.connectionCount, ChatGPTSockets.warmWhileIdle * 2, "connections on the old token aren't counted as warm; new ones replace them")
        let socket = try XCTUnwrap(sockets.checkout(base: base, token: "new-token"))
        XCTAssertEqual(socket.token, "new-token")
        sockets.checkin(socket, reusable: true)
    }

    func testOneFailedConnectPausesBrieflyAndOnlyARunOfThemForLong() throws {
        server = try FakeResponsesServer { _ in ChatGPTSocketTests.answer("pong") }
        let working = "http://127.0.0.1:\(server.port)/v1"
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &length) } }
        let refused = "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/v1"
        close(listener)

        let sockets = ChatGPTSockets(journal: nil)
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertTrue(sockets.isPaused)
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[0], accuracy: 2, "a network that blinked once is tried again in half a minute, not in ten")
        XCTAssertNil(sockets.checkout(base: working, token: "t"), "while paused nothing connects")
        sockets.endPause()
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[1], accuracy: 2)
        sockets.endPause()
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.pauseAfterFailure, accuracy: 2, "a network that keeps refusing is left alone for the full time")
        sockets.endPause()
        let connected = try XCTUnwrap(sockets.checkout(base: working, token: "t"))
        sockets.checkin(connected, reusable: false)
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[0], accuracy: 2, "a connection that worked in between starts the count again")
        sockets.pause("the account is refused")
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.pauseAfterFailure, accuracy: 2, "other reasons keep the full pause")
        sockets.pause("a shorter reason", for: 5)
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.pauseAfterFailure, accuracy: 2, "a shorter pause never cuts a longer one")
        sockets.closeAll()
    }

    private func refusedBase() -> String {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &length) } }
        close(listener)
        return "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/v1"
    }

    func testAFailedConnectLongAfterTheLastOneStartsTheCountAgain() {
        let refused = refusedBase()
        let sockets = ChatGPTSockets(journal: nil)
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[0], accuracy: 2)
        sockets.endPause()
        sockets.connectFailureMemory = 0.05
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[0], accuracy: 2, "a blip long after the last one is a first blip again, not the second of a run")
        sockets.endPause()
        sockets.connectFailureMemory = ChatGPTSockets.connectFailureMemory
        XCTAssertNil(sockets.checkout(base: refused, token: "t"))
        XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[1], accuracy: 2, "one right after it still counts as the second")
        XCTAssertGreaterThan(ChatGPTSockets.connectFailureMemory, ChatGPTSockets.pauseAfterFailure * 2, "a network that is still down after the long pause stays on the long pause")
        sockets.closeAll()
    }

    func testConnectsThatFailAtTheSameMomentCountAsOneFailure() throws {
        server = try FakeResponsesServer { _ in ChatGPTSocketTests.answer("pong") }
        let working = "http://127.0.0.1:\(server.port)/v1"
        let refused = refusedBase()
        let sockets = ChatGPTSockets(journal: nil)
        for round in 0 ..< 40 {
            let connected = try XCTUnwrap(sockets.checkout(base: working, token: "t"), "round \(round)")
            sockets.checkin(connected, reusable: false)
            let start = DispatchSemaphore(value: 0)
            let group = DispatchGroup()
            for _ in 0 ..< ChatGPTSockets.maximumOpen {
                group.enter()
                Thread.detachNewThread {
                    start.wait()
                    _ = sockets.checkout(base: refused, token: "t", fresh: true)
                    group.leave()
                }
            }
            for _ in 0 ..< ChatGPTSockets.maximumOpen {
                start.signal()
            }
            group.wait()
            XCTAssertEqual(sockets.pauseLeft, ChatGPTSockets.connectPauses[0], accuracy: 2, "round \(round): one blink of the network is one failure, however many connections it broke")
            sockets.endPause()
        }
        sockets.closeAll()
    }

    func testAWarmUpThatGetsARealAnswerStopsTheWarmUps() throws {
        server = try FakeResponsesServer { _ in ChatGPTSocketTests.answer("unexpected") }
        let sockets = ChatGPTSockets(journal: nil)
        let base = "http://127.0.0.1:\(server.port)/v1"
        sockets.prewarm(base: base, token: "t", count: 1)
        let deadline = Date().addingTimeInterval(3)
        while server.connectionCount < 1, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.2)
        sockets.warm(base: base, token: "t", model: "gpt-6.1-sol")
        XCTAssertTrue(sockets.isPaused, "if generate false ever produces an answer, keeping connections warm would cost real answers, so it stops")
        sockets.closeAll()
    }

    func testTheSwitchKeepsCallsOnHTTP() throws {
        server = try FakeResponsesServer { _ in ChatGPTSocketTests.answer("pong") }
        setenv("AGENT_HARNESS_CHATGPT_BASE", "http://127.0.0.1:\(server.port)/v1", 1)
        let proxy = makeProxy()
        proxy.webSocketsEnabled = { false }
        _ = completion(proxy, "ping")
        XCTAssertTrue(server.requests.isEmpty, "with the switch off no request goes over a WebSocket")
    }
}
