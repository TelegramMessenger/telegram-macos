import XCTest
@testable import HarnessCore

final class HTTPRequestReaderTests: XCTestCase {
    func testContentLengthBody() throws {
        let raw = "POST /llm/v1/chat/completions?x=1 HTTP/1.1\r\nHost: a\r\nContent-Length: 5\r\nContent-Type: application/json\r\n\r\nhello"
        let request = try XCTUnwrap(HTTPRequestReader(source: DataSource(Data(raw.utf8))).readRequest())
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/llm/v1/chat/completions")
        XCTAssertEqual(request.query, "x=1")
        XCTAssertEqual(request.header("content-type"), "application/json")
        XCTAssertEqual(String(data: request.body, encoding: .utf8), "hello")
    }

    func testChunkedBody() throws {
        let raw = "POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n"
        let request = try XCTUnwrap(HTTPRequestReader(source: DataSource(Data(raw.utf8))).readRequest())
        XCTAssertEqual(String(data: request.body, encoding: .utf8), "Wikipedia")
    }

    func testEmptyConnection() throws {
        XCTAssertNil(try HTTPRequestReader(source: DataSource(Data())).readRequest())
    }

    func testTruncatedBodyThrows() {
        let raw = "POST /x HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc"
        XCTAssertThrowsError(try HTTPRequestReader(source: DataSource(Data(raw.utf8))).readRequest())
    }
}

final class LLMPolicyTests: XCTestCase {
    let policy = LLMPolicy(defaultModel: "anthropic/claude-sonnet-5.5", allowedModels: ["anthropic/claude-haiku-5.5"], maxTokens: 1000)

    func testRewritesUnknownModelAndCapsTokens() throws {
        let body = try JSONSerialization.data(withJSONObject: ["model": "openai/gpt-x", "max_tokens": 50000, "messages": []])
        guard case let .forward(path, rewritten, model) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: body) else {
            return XCTFail("expected forward")
        }
        XCTAssertEqual(path, "chat/completions")
        XCTAssertEqual(model, "openai/gpt-x")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
        XCTAssertEqual(object["model"] as? String, "anthropic/claude-sonnet-5.5")
        XCTAssertEqual((object["max_tokens"] as? NSNumber)?.intValue, 1000)
    }

    func testKeepsAllowedModel() throws {
        let body = try JSONSerialization.data(withJSONObject: ["model": "anthropic/claude-haiku-5.5", "messages": []])
        guard case let .forward(_, rewritten, model) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: body) else {
            return XCTFail("expected forward")
        }
        XCTAssertNil(model)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
        XCTAssertEqual(object["model"] as? String, "anthropic/claude-haiku-5.5")
        XCTAssertEqual((object["max_tokens"] as? NSNumber)?.intValue, 1000)
    }

    func testOpenRouterNormalizesReasoningAcrossModels() throws {
        func forwarded(_ model: String, request: [String: Any], effort: String = "", lanes: [AgentLane: LLMPolicy.LaneRoute] = [:]) throws -> [String: Any] {
            let policy = LLMPolicy(defaultModel: model, allowedModels: [], maxTokens: 16384, effort: effort, provider: "openrouter", lanes: lanes)
            let body = try JSONSerialization.data(withJSONObject: request)
            guard case let .forward(_, data, _) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: body) else {
                throw HarnessFailure("expected forwarded OpenRouter request")
            }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        let qwen = try forwarded("qwen/qwen3.7-flash", request: ["model": "harness-fast", "messages": [], "reasoning_effort": "medium"], lanes: [.fast: .init(model: "qwen/qwen3.7-flash", effort: "low")])
        XCTAssertEqual((qwen["reasoning"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertNil(qwen["reasoning_effort"])

        let claude = try forwarded("anthropic/claude-sonnet-5.5", request: ["model": "anthropic/claude-sonnet-5.5", "messages": [], "reasoning_effort": "medium"])
        XCTAssertEqual((claude["reasoning"] as? [String: Any])?["effort"] as? String, "medium")
        XCTAssertNil(claude["reasoning_effort"])

        let configured = try forwarded("google/gemini-3.5-flash", request: ["model": "google/gemini-3.5-flash", "messages": [], "reasoning": ["max_tokens": 2048], "reasoning_effort": "medium"])
        XCTAssertEqual((configured["reasoning"] as? [String: Any])?["max_tokens"] as? Int, 2048)
        XCTAssertNil((configured["reasoning"] as? [String: Any])?["effort"])
        XCTAssertNil(configured["reasoning_effort"])

        let automatic = try forwarded("openrouter/auto", request: ["model": "openrouter/auto", "messages": []])
        XCTAssertNil(automatic["reasoning"])
        XCTAssertNil(automatic["reasoning_effort"])
    }

    func testInjectsReasoningEffortPerProvider() throws {
        func forwarded(_ policy: LLMPolicy) throws -> [String: Any] {
            let body = try JSONSerialization.data(withJSONObject: ["model": "old-model", "messages": [], "temperature": 0.5])
            guard case let .forward(_, rewritten, _) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: body) else {
                throw HarnessFailure("expected forward")
            }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
        }
        let router = try forwarded(LLMPolicy(defaultModel: "new-model", allowedModels: [], maxTokens: 16000, effort: "high", provider: "openrouter"))
        XCTAssertEqual(router["model"] as? String, "new-model")
        XCTAssertEqual((router["reasoning"] as? [String: Any])?["effort"] as? String, "high")
        XCTAssertEqual(try forwarded(LLMPolicy(defaultModel: "gpt", allowedModels: [], maxTokens: 16000, effort: "low", provider: "openai"))["reasoning_effort"] as? String, "low")
        let claude = try forwarded(LLMPolicy(defaultModel: "claude", allowedModels: [], maxTokens: 16000, effort: "medium", provider: "anthropic"))
        XCTAssertEqual((claude["thinking"] as? [String: Any])?["budget_tokens"] as? Int, 4000)
        XCTAssertNil(claude["temperature"])
        XCTAssertNil(try forwarded(LLMPolicy(defaultModel: "claude", allowedModels: [], maxTokens: 16000, effort: "low", provider: "anthropic"))["thinking"])
        let plain = try forwarded(LLMPolicy(defaultModel: "local", allowedModels: [], maxTokens: 16000, effort: "", provider: "openrouter"))
        XCTAssertNil(plain["reasoning"])
        let titleRequest = try JSONSerialization.data(withJSONObject: ["model": "m", "messages": [], "reasoning": ["enabled": false]])
        guard case let .forward(_, titleBody, _) = LLMPolicy(defaultModel: "m", allowedModels: [], maxTokens: 1000, provider: "openrouter").decide(path: "/llm/v1/chat/completions", method: "POST", body: titleRequest) else {
            return XCTFail("expected forward")
        }
        XCTAssertEqual(((try JSONSerialization.jsonObject(with: titleBody) as? [String: Any])?["reasoning"] as? [String: Any])?["effort"] as? String, "low", "models with mandatory reasoning reject requests that turn it off")
        let sessionTitle = try JSONSerialization.data(withJSONObject: ["model": "m", "messages": [], "reasoning_effort": "none"])
        guard case let .forward(_, sessionBody, _) = LLMPolicy(defaultModel: "m", allowedModels: [], maxTokens: 1000, provider: "openrouter").decide(path: "/llm/v1/chat/completions", method: "POST", body: sessionTitle), let session = try JSONSerialization.jsonObject(with: sessionBody) as? [String: Any] else {
            return XCTFail("expected forward")
        }
        XCTAssertNil(session["reasoning_effort"])
        XCTAssertEqual((session["reasoning"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertFalse(LLMPolicy.disablesReasoning(["effort": "high"]))
        XCTAssertTrue(LLMPolicy.disablesReasoning(["effort": "none"]))
        var config = HarnessConfig.default
        try config.set("effort", "HIGH")
        XCTAssertEqual(config.effort, "high")
        try config.set("effort", "default")
        XCTAssertEqual(config.effort, "")
        XCTAssertThrowsError(try config.set("effort", "turbo"))
    }

    func testRejectsOtherEndpoints() {
        XCTAssertEqual(policy.decide(path: "/llm/v1/keys", method: "POST", body: Data()), .reject(status: 403, message: "llm endpoint keys is not allowed by the harness"))
        XCTAssertEqual(policy.decide(path: "/llm/v1/models/../keys", method: "GET", body: Data()), .reject(status: 403, message: "llm endpoint models/../keys is not allowed by the harness"))
        if case .forward = policy.decide(path: "/llm/v1/models", method: "GET", body: Data()) {} else { XCTFail("models should pass") }
    }

    func testDailyLimit() {
        let counter = UsageCounter(url: nil, limit: 2)
        XCTAssertTrue(counter.consume().allowed)
        XCTAssertTrue(counter.consume().allowed)
        XCTAssertFalse(counter.consume().allowed)
        XCTAssertTrue(counter.consume(now: Date().addingTimeInterval(86400 * 2)).allowed)
    }

    func testUnlimitedIsTheDefaultAndNeverDenies() {
        XCTAssertEqual(HarnessConfig.default.dailyRequestLimit, UsageCounter.unlimited)
        let counter = UsageCounter(url: nil, limit: UsageCounter.unlimited)
        for _ in 0 ..< 1000 {
            XCTAssertTrue(counter.consume().allowed)
        }
        counter.updateLimit(10)
        XCTAssertFalse(counter.consume().allowed)
        XCTAssertTrue(UsageCounter.isValid(limit: UsageCounter.unlimited))
        XCTAssertTrue(UsageCounter.isValid(limit: 10))
        XCTAssertFalse(UsageCounter.isValid(limit: 5))
        XCTAssertFalse(UsageCounter.isValid(limit: -1))
        XCTAssertTrue(UsageCounter.isLooser(UsageCounter.unlimited, than: 5000))
        XCTAssertFalse(UsageCounter.isLooser(5000, than: UsageCounter.unlimited))
        XCTAssertFalse(UsageCounter.isLooser(UsageCounter.unlimited, than: UsageCounter.unlimited))
        XCTAssertTrue(UsageCounter.isLooser(900, than: 500))
        XCTAssertFalse(UsageCounter.isLooser(100, than: 500))
    }
}

final class GuestScriptsTests: XCTestCase {
    func testBootstrapConfiguresAPIServerWithoutProviderKey() {
        let script = GuestScripts.bootstrap(config: HarnessConfig.default, agentAPIKey: "abc123abc123abc123")
        XCTAssertTrue(script.contains("API_SERVER_KEY 'abc123abc123abc123'"))
        XCTAssertTrue(script.contains("API_SERVER_HOST 127.0.0.1"))
        XCTAssertTrue(script.contains("model.base_url 'http://127.0.0.1:8080/llm/v1'"))
        XCTAssertTrue(script.contains("model.api_key vm-placeholder"))
        XCTAssertFalse(script.contains("TELEGRAM"))
    }

    func testBootstrapFinishesConfigurationBeforeRecordingReadiness() throws {
        for internet in [false, true] {
            var config = HarnessConfig.default
            config.internet = internet
            config.vmServers = [.init(id: "fixture", command: "tool with spaces", args: ["quoted'argument"])]
            config.retiredVMServers = ["old-fixture"]
            let script = GuestScripts.bootstrap(config: config, agentAPIKey: "fixture-key-'quoted")
            let phases = [
                "hermes config set model.default ",
                "hermes config set platforms.api_server.extra.model_routes.",
                "config set API_SERVER_KEY ",
                "fetch harness_mcp.py ",
                "fetch SOUL.md ",
                "fetch PLUGINS.md ",
                "hermes config set mcp_servers.telegram.command ",
                "config unset mcp_servers.old-fixture ",
                "hermes config set mcp_servers.fixture.command ",
                "curl -fsS --max-time 10 \(GuestScripts.guestProxyURL)/harness/secrets.env ",
                "{ confighash; cat \"$applied.next\"; } > \"$applied\"\n",
                "echo 'bootstrap: hermes configured"
            ]
            var end = script.startIndex
            for phase in phases {
                let range = try XCTUnwrap(script.range(of: phase), phase)
                XCTAssertGreaterThanOrEqual(range.lowerBound, end, phase)
                end = range.upperBound
            }
            XCTAssertEqual(script.components(separatedBy: "> \"$applied\"").count, 2)
            XCTAssertTrue(script.hasSuffix("\n"))
            let process = Process()
            let input = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-n"]
            process.standardInput = input
            try process.run()
            input.fileHandleForWriting.write(Data(script.utf8))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
    }

    func testProvisionScriptParsesAndLinksAnUnexposedHermesLauncher() throws {
        let lines = GuestScripts.userData(config: .default).components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.hasSuffix("- path: /usr/local/bin/harness-provision") })
        let content = try XCTUnwrap(lines[start...].firstIndex { $0.hasSuffix("content: |") })
        let first = try XCTUnwrap(lines[(content + 1)...].first)
        let indent = String(first.prefix { $0 == " " })
        let body = lines[(content + 1)...].prefix { $0.isEmpty || $0.hasPrefix(indent) }
        let script = body.map { $0.hasPrefix(indent) ? String($0.dropFirst(indent.count)) : $0 }.joined(separator: "\n")
        XCTAssertTrue(script.contains("-path '*/.hermes/bin/hermes'"))
        XCTAssertFalse(script.contains("install.sh | bash"), "a failed installer download must not run an empty script")
        XCTAssertTrue(script.contains("--connect-timeout 20") && script.contains("-o /tmp/hermes-install.sh"))
        XCTAssertTrue(script.contains("couldn't download the agent installer from raw.githubusercontent.com"))
        let linkIndex = try XCTUnwrap(script.range(of: "ln -sf '$launcher' ~/.local/bin/hermes"))
        let checkIndex = try XCTUnwrap(script.range(of: "\"hermes binary missing\""))
        XCTAssertLessThan(linkIndex.lowerBound, checkIndex.lowerBound)
        let process = Process()
        let input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n"]
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(Data(script.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testBootstrapWritesTheBootKeyEveryTimeAndReusesTheRest() throws {
        let first = GuestScripts.bootstrap(config: .default, agentAPIKey: "key-one-0123456789")
        XCTAssertTrue(first.contains("config set API_SERVER_KEY 'key-one-0123456789' >/dev/null"))
        XCTAssertFalse(first.contains("hermes config set API_SERVER_KEY"), "the per-boot key bypasses the reuse of applied commands")
        XCTAssertTrue(first.contains("applied=\(GuestScripts.configuredStamp)"))
    }

    func testUserDataExposesAgentPortOverVsock() {
        let userData = GuestScripts.userData(config: HarnessConfig.default)
        XCTAssertTrue(userData.contains("VSOCK-LISTEN:8642,reuseaddr,fork TCP:127.0.0.1:8642"))
        XCTAssertTrue(userData.contains("systemctl enable harness-bridge.service harness-agent-listener.service"))
    }

    func testShellQuote() {
        XCTAssertEqual(GuestScripts.shellQuote("a'b"), "'a'\"'\"'b'")
    }

    func testConfigSet() throws {
        var config = HarnessConfig.default
        try config.set("toolsets", "memory, todo")
        XCTAssertEqual(config.toolsets, ["memory", "todo"])
        try config.set("maxTokens", "100")
        XCTAssertEqual(config.maxTokens, 100)
        XCTAssertThrowsError(try config.set("maxTokens", "lots"))
        XCTAssertThrowsError(try config.set("nope", "1"))
    }

    func testOldConfigWithTelegramKeysStillLoads() throws {
        let data = Data("{\"model\":\"x/y\",\"allowedTelegramUsers\":[1],\"telegramBaseURL\":\"https://api.telegram.org\"}".utf8)
        let config = try JSONDecoder().decode(HarnessConfig.self, from: data)
        XCTAssertEqual(config.model, "x/y")
        XCTAssertEqual(config.toolsets, HarnessConfig.default.toolsets)
    }
}

final class GuestCrashTests: XCTestCase {
    func testAKernelPanicOnTheConsoleCountsAsACrash() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("console-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(Harness.guestCrashed(console: url), "no console yet")
        let boot = String(repeating: "[  OK  ] Started a service.\n", count: 4000)
        try Data(boot.utf8).write(to: url)
        XCTAssertFalse(Harness.guestCrashed(console: url))
        try Data((boot + "hermes-vm login: [  419.004956] Kernel panic - not syncing: corrupted stack end detected inside scheduler\n").utf8).write(to: url)
        XCTAssertTrue(Harness.guestCrashed(console: url))
        XCTAssertEqual(Harness.panicReason(console: url), "Kernel panic - not syncing: corrupted stack end detected inside scheduler")
    }

    func testADiskErrorNamesTheFirstFailure() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("console-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("[  OK  ] Started a service.\n[ 812.1] I/O error, dev vda, sector 123 op 0x1:(WRITE)\n[ 812.2] EXT4-fs error (device vda1): ext4_journal_check_start:84: comm python3: Detected aborted journal\n".utf8).write(to: url)
        XCTAssertNil(Harness.diskFailure(console: url), "an error alone doesn't mean the disk went read-only")
        try Data("[  OK  ] Started a service.\n[ 812.1] I/O error, dev vda, sector 123 op 0x1:(WRITE)\n[ 812.3] EXT4-fs (vda1): Remounting filesystem read-only\n".utf8).write(to: url)
        XCTAssertEqual(Harness.diskFailure(console: url), "I/O error, dev vda, sector 123 op 0x1:(WRITE)")
    }
}
