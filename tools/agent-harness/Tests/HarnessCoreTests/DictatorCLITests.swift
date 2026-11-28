import DictatorSetup
import XCTest
@testable import HarnessCore

final class FakeDictator: DictatorTransport {
    var running = true
    var calls: [(method: String, path: String, json: [String: Any]?)] = []
    var replies: [String: (Int, [String: Any])] = [:]

    func send(method: String, path: String, json: [String: Any]?) throws -> DictatorResponse {
        guard running else {
            throw DictatorClientError.notRunning("/tmp/fake.sock")
        }
        calls.append((method, path, json))
        let (status, body) = replies["\(method) \(path)"] ?? (200, ["ok": true])
        return DictatorResponse(status: status, body: try JSONSerialization.data(withJSONObject: body))
    }
}

final class DictatorCLITests: XCTestCase {
    func testArgumentsParseIntoSetupCalls() {
        XCTAssertEqual(try DictatorCLI.parse([]).get(), .help)
        XCTAssertEqual(try DictatorCLI.parse(["status", "--json"]).get(), .status(json: true))
        XCTAssertEqual(try DictatorCLI.parse(["doctor"]).get(), .doctor(json: false))
        XCTAssertEqual(try DictatorCLI.parse(["launch", "--timeout", "30"]).get(), .launch(timeout: 30))
        XCTAssertEqual(try DictatorCLI.parse(["guide"]).get(), .guide)
        XCTAssertEqual(try DictatorCLI.parse(["mcp"]).get(), .mcp)
        XCTAssertEqual(try DictatorCLI.parse(["setup", "provision"]).get(), .setup(SetupCall("/v1/setup/provision")))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "connect"]).get(), .setup(SetupCall("/v1/setup/connect")))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "provider", "--provider", "anthropic", "--api-key-stdin", "--model", "claude-sonnet-5-5"]).get(), .setup(SetupCall("/v1/setup/provider", strings: ["provider": "anthropic", "model": "claude-sonnet-5-5"], apiKey: .standardInput)))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "provider", "--provider", "openai", "--api-key-env", "OPENAI_API_KEY"]).get(), .setup(SetupCall("/v1/setup/provider", strings: ["provider": "openai"], apiKey: .environment("OPENAI_API_KEY"))))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "chatgpt"]).get(), .setup(SetupCall("/v1/setup/chatgpt/start")))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "open", "microphone"]).get(), .setup(SetupCall("/v1/setup/open", strings: ["target": "microphone"])))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "plugins", "install", "whisper"]).get(), .setup(SetupCall("/v1/setup/plugins/install", strings: ["id": "whisper"])))
        XCTAssertEqual(try DictatorCLI.parse(["setup", "preferences", "--launch-at-login", "on", "--keep-awake", "off"]).get(), .setup(SetupCall("/v1/setup/preferences", flags: ["launchAtLogin": true, "keepAwake": false])))
        for bad in [["setup"], ["setup", "lockdown"], ["setup", "provider"], ["setup", "provider", "--provider", "x", "--api-key", "sk-1"], ["setup", "preferences"], ["setup", "preferences", "--keep-awake", "maybe"], ["setup", "preferences", "--full-access", "on"], ["status", "--verbose"], ["launch", "--timeout", "9999"], ["send", "hi"], ["setup", "open"]] {
            guard case .failure = DictatorCLI.parse(bad) else {
                return XCTFail("\(bad) must be refused")
            }
        }
    }

    private func runner(_ fake: FakeDictator, input: String = "", output: @escaping (String) -> Void = { _ in }, errors: @escaping (String) -> Void = { _ in }) -> DictatorRunner {
        return DictatorRunner(transport: fake, print: output, printError: errors, readInput: { input }, environment: ["KEY_VAR": " sk-env-1 "], launch: { _ in false }, serveMCP: {}, executable: "/Applications/Dictator.app/Contents/Helpers/dictator")
    }

    func testExitCodesAndKeysFromStandardInputOrTheEnvironment() {
        let fake = FakeDictator()
        var printed: [String] = []
        var errors: [String] = []
        XCTAssertEqual(runner(fake, input: "sk-ant-secret\n", output: { printed.append($0) }).run(["setup", "provider", "--provider", "anthropic", "--api-key-stdin"]), 0)
        XCTAssertEqual(fake.calls.last?.path, "/v1/setup/provider")
        XCTAssertEqual(fake.calls.last?.json?["apiKey"] as? String, "sk-ant-secret")
        XCTAssertEqual(runner(fake).run(["setup", "provider", "--provider", "openai", "--api-key-env", "KEY_VAR"]), 0)
        XCTAssertEqual(fake.calls.last?.json?["apiKey"] as? String, "sk-env-1")
        XCTAssertEqual(runner(fake, input: "  ").run(["setup", "provider", "--provider", "openai", "--api-key-stdin"]), 2)
        fake.replies["POST /v1/setup/preferences"] = (403, ["error": "refused"])
        XCTAssertEqual(runner(fake, errors: { errors.append($0) }).run(["setup", "preferences", "--keep-awake", "on"]), 4)
        XCTAssertTrue(errors.last?.contains("refused") == true)
        fake.replies["POST /v1/setup/provision"] = (500, ["error": "disk full"])
        XCTAssertEqual(runner(fake).run(["setup", "provision"]), 1)
        fake.running = false
        XCTAssertEqual(runner(fake, errors: { errors.append($0) }).run(["doctor"]), 3)
        XCTAssertTrue(errors.last?.contains("dictator launch") == true)
        XCTAssertEqual(runner(fake).run(["launch", "--timeout", "1"]), 3)
        XCTAssertEqual(runner(fake).run(["bogus"]), 2)
        XCTAssertFalse(printed.joined().contains("sk-ant-secret"))
    }

    func testDoctorPrintsTheReportForPeopleOrAsJSON() throws {
        let fake = FakeDictator()
        var snapshot = SetupSnapshot()
        snapshot.pairingRequested = true
        snapshot.telegramConnected = true
        fake.replies["GET /v1/setup"] = (200, SetupReport.build(snapshot).json)
        var printed = ""
        XCTAssertEqual(runner(fake, output: { printed = $0 }).run(["doctor"]), 0)
        XCTAssertTrue(printed.contains("not ready yet"), printed)
        XCTAssertTrue(printed.contains("[needs_human] Connection to Telegram"), printed)
        XCTAssertTrue(printed.contains("the user: Click Allow"), printed)
        XCTAssertTrue(printed.contains("next: dictator setup provision"), printed)
        XCTAssertEqual(runner(fake, output: { printed = $0 }).run(["doctor", "--json"]), 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(printed.utf8)) as? [String: Any])
        XCTAssertEqual(json["ready"] as? Bool, false)
    }

    func testGuideAndRegistrationQuoteTheRealPath() {
        let spaced = "/Users/me/Apps/My Dictator.app/Contents/Helpers/dictator"
        XCTAssertEqual(DictatorGuide.claudeCommand(executable: "/Applications/Dictator.app/Contents/Helpers/dictator"), "claude mcp add dictator /Applications/Dictator.app/Contents/Helpers/dictator mcp")
        XCTAssertEqual(DictatorGuide.claudeCommand(executable: spaced), "claude mcp add dictator '/Users/me/Apps/My Dictator.app/Contents/Helpers/dictator' mcp")
        XCTAssertEqual(DictatorGuide.shellQuoted("/tmp/it's"), "'/tmp/it'\\''s'")
        let snippet = DictatorGuide.mcpServersJSON(executable: spaced)
        let object = try? JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: Any]
        let server = (object?["mcpServers"] as? [String: Any])?["dictator"] as? [String: Any]
        XCTAssertEqual(server?["command"] as? String, spaced)
        XCTAssertEqual(server?["args"] as? [String], ["mcp"])
        let guide = DictatorGuide.text(executable: spaced)
        for needle in ["dictator doctor --json", "needs_human", "Never", "Lockdown", "click Allow", "--api-key-stdin", "claude mcp add dictator"] {
            XCTAssertTrue(guide.contains(needle), needle)
        }
        XCTAssertEqual(DictatorCLI.appBundle(executable: URL(fileURLWithPath: spaced))?.lastPathComponent, "My Dictator.app")
        XCTAssertNil(DictatorCLI.appBundle(executable: URL(fileURLWithPath: "/usr/local/bin/dictator")))
    }

    func testResponsesParseWithLengthOrChunks() {
        let plain = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\n\r\n{\"ok\":true}".utf8)
        XCTAssertEqual(DictatorSocket.parse(plain)?.json["ok"] as? Bool, true)
        let chunked = Data("HTTP/1.1 403 Forbidden\r\nTransfer-Encoding: chunked\r\n\r\n5\r\n{\"a\":\r\n3\r\n12}\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(DictatorSocket.parse(chunked)?.status, 403)
        XCTAssertEqual(DictatorSocket.parse(chunked)?.json["a"] as? Int, 12)
    }
}

final class DictatorMCPTests: XCTestCase {
    private final class Session {
        let input = Pipe()
        let output = Pipe()
        private var buffer = Data()

        func send(_ object: [String: Any]) {
            var data = try! JSONSerialization.data(withJSONObject: object)
            data.append(0x0A)
            input.fileHandleForWriting.write(data)
        }

        func receive() -> [String: Any]? {
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex ..< newline]
                    buffer = Data(buffer[buffer.index(after: newline)...])
                    return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                }
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty {
                    return nil
                }
                buffer.append(chunk)
            }
            return nil
        }
    }

    private func start(_ server: DictatorMCPServer) -> Session {
        let session = Session()
        Thread.detachNewThread {
            server.serve(input: session.input.fileHandleForReading, output: session.output.fileHandleForWriting)
            session.output.fileHandleForWriting.closeFile()
        }
        return session
    }

    private func text(_ response: [String: Any]?) -> String {
        let result = response?["result"] as? [String: Any]
        return ((result?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    }

    func testInitializeListAndCallOverPipes() throws {
        let fake = FakeDictator()
        fake.replies["GET /v1/setup"] = (200, ["ready": false, "steps": []])
        fake.replies["POST /v1/setup/connect"] = (200, ["state": "waiting_for_user"])
        let session = start(DictatorMCPServer(transport: fake, guide: "GUIDE TEXT", launch: { _ in true }))
        session.send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-03-26", "capabilities": [:], "clientInfo": ["name": "test", "version": "1"]]])
        let initialized = try XCTUnwrap(session.receive())
        let result = try XCTUnwrap(initialized["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "dictator")
        session.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        session.send(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        let listed = try XCTUnwrap(session.receive())
        XCTAssertEqual(listed["id"] as? Int, 2, "the notification got no answer")
        let tools = try XCTUnwrap((listed["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let names = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertEqual(names, ["dictator_doctor", "dictator_status", "dictator_launch", "dictator_start_setup", "dictator_set_provider", "dictator_start_chatgpt_sign_in", "dictator_request_pairing", "dictator_open", "dictator_install_plugin", "dictator_set_preferences", "dictator_guide"])
        for tool in tools {
            XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["type"] as? String, "object")
        }
        let pairing = tools.first { $0["name"] as? String == "dictator_request_pairing" }?["description"] as? String ?? ""
        XCTAssertTrue(pairing.contains("NEEDS THE USER"), pairing)
        session.send(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "dictator_doctor", "arguments": [:]]])
        XCTAssertTrue(text(session.receive()).contains("\"ready\""))
        session.send(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "dictator_request_pairing", "arguments": [:]]])
        XCTAssertTrue(text(session.receive()).contains("waiting_for_user"))
        XCTAssertEqual(fake.calls.last?.path, "/v1/setup/connect")
        session.send(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "dictator_set_preferences", "arguments": ["launch_at_login": true]]])
        _ = session.receive()
        XCTAssertEqual(fake.calls.last?.json?["launchAtLogin"] as? Bool, true)
        session.send(["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "dictator_guide", "arguments": [:]]])
        XCTAssertEqual(text(session.receive()), "GUIDE TEXT")
        session.send(["jsonrpc": "2.0", "id": 7, "method": "resources/read", "params": ["uri": "dictator://guide"]])
        XCTAssertNotNil(session.receive()?["result"])
        session.send(["jsonrpc": "2.0", "id": 8, "method": "prompts/get", "params": ["name": "dictator_setup_guide"]])
        XCTAssertNotNil(session.receive()?["result"])
        session.send(["jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": ["name": "send_message", "arguments": [:]]])
        XCTAssertNotNil(session.receive()?["error"])
        session.send(["jsonrpc": "2.0", "id": 10, "method": "bogus/method"])
        XCTAssertEqual((session.receive()?["error"] as? [String: Any])?["code"] as? Int, -32601)
        fake.running = false
        session.send(["jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": ["name": "dictator_doctor", "arguments": [:]]])
        let down = try XCTUnwrap(session.receive()?["result"] as? [String: Any])
        XCTAssertEqual(down["isError"] as? Bool, true)
        session.input.fileHandleForWriting.closeFile()
    }

    func testMCPReachesARealSetupScopedSocketAndIsRefusedEverythingElse() throws {
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hm-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let socket = root.appendingPathComponent("a.sock")
        let server = ClientServer(socketURL: socket, hooks: ClientHooks(link: { nil }, status: { ["phase": "notProvisioned"] }), journal: Journal(url: nil))
        let routes = SetupRouteHook()
        var asked: [String: Any] = [:]
        routes.on(.provider) { object in
            asked = object
            return (409, ["error": "a model is already connected"])
        }
        server.setup = routes
        server.peerRefusal = { _, method, path in ClientPeer.refusal(scope: .setup, verdict: .setup, method: method, path: path) }
        try server.start()
        defer { server.stop() }
        let transport = DictatorSocket(path: socket.path, timeout: 10)
        let mcp = DictatorMCPServer(transport: transport, guide: "g", launch: { _ in true })
        let doctor = mcp.handle(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "dictator_doctor", "arguments": [:]]])
        XCTAssertTrue(text(doctor).contains("\"steps\""), text(doctor))
        let provider = mcp.handle(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "dictator_set_provider", "arguments": ["provider": "anthropic", "api_key": "sk-ant-1"]]])
        XCTAssertEqual((provider?["result"] as? [String: Any])?["isError"] as? Bool, true)
        XCTAssertEqual(asked["apiKey"] as? String, "sk-ant-1")
        let message = try transport.send(method: "POST", path: "/v1/message", json: ["chat": "1", "text": "hi"])
        XCTAssertEqual(message.status, 403)
    }
}
