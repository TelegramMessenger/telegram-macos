import XCTest
@testable import LocalAgent

final class LocalAgentClientTests: XCTestCase {
    func testParsesReply() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 17\r\nConnection: close\r\n\r\n{\"reply\":\"hello\"}".utf8)
        let (status, object) = try LocalAgentClient.parse(raw).get()
        XCTAssertEqual(status, 200)
        XCTAssertEqual(object["reply"] as? String, "hello")
    }

    func testMalformedResponse() {
        XCTAssertEqual(LocalAgentClient.parse(Data("garbage".utf8)).map { $0.0 }, .failure(.transport("malformed response")))
    }

    func testMissingSocketIsUnavailable() {
        let client = LocalAgentClient(socketPath: NSTemporaryDirectory() + "missing-\(UUID().uuidString).sock")
        XCTAssertFalse(client.isAvailable)
        XCTAssertEqual(client.send(chat: 1, text: "hi").map { _ in "" }, .failure(.unavailable))
        XCTAssertEqual(client.telegramBot(), .bot(nil))
    }

    func testTelegramBotOverUnixSocket() {
        let path = NSTemporaryDirectory() + "la-tgbot-\(getpid()).sock"
        let (server, done) = serveOnce(path, body: "{\"username\":\"@dictator_bot\",\"user_id\":77,\"inline\":true,\"paired\":true}")
        defer {
            close(server)
            unlink(path)
        }
        XCTAssertEqual(LocalAgentClient(socketPath: path).telegramBot(), .bot(LocalAgentTelegramBot(username: "dictator_bot", userId: 77, inline: true, paired: true)))
        wait(for: [done], timeout: 5)
    }

    func testRoundTripOverUnixSocket() throws {
        let path = NSTemporaryDirectory() + "la-\(getpid()).sock"
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        XCTAssertEqual(Darwin.listen(server, 1), 0)
        defer {
            close(server)
            unlink(path)
        }
        var received = ""
        let done = expectation(description: "served")
        DispatchQueue.global().async {
            let fd = accept(server, nil, nil)
            var on: Int32 = 1
            XCTAssertEqual(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)), 0)
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = read(fd, &buffer, buffer.count)
            received = String(decoding: buffer.prefix(max(0, count)), as: UTF8.self)
            let body = "{\"reply\":\"pong\"}"
            let response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            _ = response.withCString { write(fd, $0, strlen($0)) }
            close(fd)
            done.fulfill()
        }
        let client = LocalAgentClient(socketPath: path)
        XCTAssertTrue(client.isAvailable)
        XCTAssertEqual(client.send(chat: 42, text: "ping").map { $0 }, .success("pong"))
        wait(for: [done], timeout: 5)
        XCTAssertTrue(received.hasPrefix("POST /v1/message HTTP/1.1"))
        XCTAssertTrue(received.contains("\"chat\":\"42\""))
        XCTAssertTrue(received.contains("\"text\":\"ping\""))
    }

    private func serveOnce(_ path: String, body: String, contentType: String = "application/json") -> (Int32, XCTestExpectation) {
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        XCTAssertEqual(Darwin.listen(server, 1), 0)
        let done = expectation(description: "served")
        DispatchQueue.global().async {
            let fd = accept(server, nil, nil)
            var on: Int32 = 1
            XCTAssertEqual(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)), 0)
            var buffer = [UInt8](repeating: 0, count: 4096)
            guard read(fd, &buffer, buffer.count) > 0 else {
                close(fd)
                done.fulfill()
                return
            }
            let response = "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            _ = response.withCString { write(fd, $0, strlen($0)) }
            close(fd)
            done.fulfill()
        }
        return (server, done)
    }

    func testStreamDeliversTranscriptAndDeltas() {
        let path = NSTemporaryDirectory() + "la-stream-\(getpid()).sock"
        let lines = "{\"transcript\":\"hello there\"}\n{\"delta\":\"Hi\"}\n{\"delta\":\", you\"}\n{\"reply\":\"Hi, you\"}\n"
        let (server, done) = serveOnce(path, body: lines, contentType: "application/x-ndjson")
        defer {
            close(server)
            unlink(path)
        }
        var deltas: [String] = []
        var transcript: String?
        let result = LocalAgentClient(socketPath: path).stream(chat: 1, text: "", voice: Data([1, 2]), onTranscript: { transcript = $0 }, onDelta: { deltas.append($0) })
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result, .success("Hi, you"))
        XCTAssertEqual(deltas, ["Hi", ", you"])
        XCTAssertEqual(transcript, "hello there")
    }

    func testStreamReportsAnErrorAfterPartialText() {
        let path = NSTemporaryDirectory() + "la-stream-err-\(getpid()).sock"
        let (server, done) = serveOnce(path, body: "{\"delta\":\"Par\"}\n{\"error\":\"connection to Hermes failed\"}\n", contentType: "application/x-ndjson")
        defer {
            close(server)
            unlink(path)
        }
        var deltas: [String] = []
        let result = LocalAgentClient(socketPath: path).stream(chat: 1, text: "x", onDelta: { deltas.append($0) })
        wait(for: [done], timeout: 5)
        XCTAssertEqual(deltas, ["Par"])
        XCTAssertEqual(result, .failure(.agent("connection to Hermes failed")))
    }

    func testStreamFallsBackToAPlainReply() {
        let path = NSTemporaryDirectory() + "la-stream-plain-\(getpid()).sock"
        let (server, done) = serveOnce(path, body: "{\"reply\":\"pong\"}")
        defer {
            close(server)
            unlink(path)
        }
        var deltas: [String] = []
        let result = LocalAgentClient(socketPath: path).stream(chat: 1, text: "ping", onDelta: { deltas.append($0) })
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result, .success("pong"))
        XCTAssertTrue(deltas.isEmpty)
    }

    func testCommandsAreAnsweredOrPassedToTheModel() throws {
        for (body, expected) in [("{\"handled\":true,\"reply\":\"Model: x\"}", "Model: x"), ("{\"handled\":false}", nil)] as [(String, String?)] {
            let path = NSTemporaryDirectory() + "la-command-\(getpid()).sock"
            let (server, done) = serveOnce(path, body: body)
            let result = try LocalAgentClient(socketPath: path).command("/model").get()
            wait(for: [done], timeout: 5)
            close(server)
            unlink(path)
            XCTAssertEqual(result, expected)
        }
    }

    func testRefusesASocketNotServedByAgentHarness() {
        let path = NSTemporaryDirectory() + "la-peer-\(getpid()).sock"
        let (server, done) = serveOnce(path, body: "{\"reply\":\"spoofed\"}")
        defer {
            close(server)
            unlink(path)
        }
        let client = LocalAgentClient(socketPath: path, requirement: "identifier \"org.telegram.agent-harness\" and anchor apple generic")
        XCTAssertEqual(client.send(chat: 1, text: "hi").map { $0 }, .failure(.transport("the agent socket is not served by Dictator")))
        wait(for: [done], timeout: 5)
    }

    func testActionCarriesTheHarnessPolicy() throws {
        let path = NSTemporaryDirectory() + "la-policy-\(getpid()).sock"
        let (server, done) = serveOnce(path, body: "{\"id\":\"a1\",\"action\":\"read_messages\",\"params\":{\"chat\":\"1\"},\"permissions\":{\"fullAccess\":false,\"actions\":{\"read_messages\":\"deny\"},\"blockedChats\":[\"@bank\"]}}")
        defer {
            close(server)
            unlink(path)
        }
        let request = try XCTUnwrap(try LocalAgentClient(socketPath: path, requirement: nil).nextAction(wait: 1).get())
        wait(for: [done], timeout: 5)
        XCTAssertEqual(request.permissions?.rule(for: "read_messages"), .deny)
        XCTAssertEqual(request.permissions?.blockedChats, ["@bank"])
        XCTAssertEqual(request.permissions?.rule(for: "list_chats"), .allow)
    }

    func testBrokenPolicyFailsClosedAndFullAccessIsHonoured() {
        XCTAssertFalse(LocalAgentPermissions.decode("nonsense").enabled)
        XCTAssertFalse(LocalAgentPermissions.decode(["maxMessages": "many"]).enabled)
        XCTAssertEqual(LocalAgentPermissions.decode(["actions": ["read_messages": "confirm"]]).rule(for: "read_messages"), .confirm)
        XCTAssertEqual(LocalAgentPermissions.decode(["fullAccess": true, "actions": ["read_messages": "confirm"]]).rule(for: "read_messages"), .confirm, "an \"on\" from before Full Access sent without asking is not carried over")
        var chosen = LocalAgentPermissions.decode(["version": 2, "fullAccess": true, "actions": ["read_messages": "confirm", "send_message": "confirm"]])
        chosen.lockdown = false
        XCTAssertEqual(chosen.rule(for: "read_messages"), .allow)
        XCTAssertEqual(chosen.rule(for: "send_message"), .allow)
        XCTAssertEqual(LocalAgentPermissions.decode(["fullAccess": false, "actions": ["send_message": "confirm"]]).rule(for: "send_message"), .confirm)
    }

    func testDefaultSocketCandidatesOutsideTheSandbox() {
        guard ProcessInfo.processInfo.environment["AGENT_HARNESS_HOME"] == nil else { return }
        XCTAssertTrue(LocalAgentClient.socketCandidates.first?.hasSuffix("Library/Application Support/AgentHarness/agent.sock") ?? false, "\(LocalAgentClient.socketCandidates)")
    }
}
