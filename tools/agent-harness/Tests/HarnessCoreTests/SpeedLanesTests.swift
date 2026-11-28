import XCTest
@testable import HarnessCore

final class SpeedLanesTests: XCTestCase {
    private func forwarded(_ policy: LLMPolicy, model: String) throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: ["model": model, "messages": []])
        guard case let .forward(_, data, _) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: body) else {
            XCTFail("rejected")
            return [:]
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testLaneRoutesPickTheirModelAndEffort() throws {
        var config = HarnessConfig.default
        config.model = "gpt-main"
        config.fastModel = "gpt-mini"
        let policy = LLMPolicy(defaultModel: config.model, allowedModels: [], maxTokens: 16000, effort: "medium", provider: "openai", lanes: LLMPolicy.lanes(config))
        let fast = try forwarded(policy, model: AgentLane.fast.route)
        XCTAssertEqual(fast["model"] as? String, "gpt-mini")
        XCTAssertEqual(fast["reasoning_effort"] as? String, "low")
        let deep = try forwarded(policy, model: "harness-deep")
        XCTAssertEqual(deep["model"] as? String, "gpt-main")
        XCTAssertEqual(deep["reasoning_effort"] as? String, "high")
        let plain = try forwarded(policy, model: "hermes-agent")
        XCTAssertEqual(plain["model"] as? String, "gpt-main")
        XCTAssertEqual(plain["reasoning_effort"] as? String, "medium")
        XCTAssertEqual(try forwarded(policy, model: "harness-turbo")["model"] as? String, "gpt-main")

        config.fastModel = ""
        XCTAssertEqual(LLMPolicy.lanes(config)[.fast], LLMPolicy.LaneRoute(model: "gpt-main", effort: "low"), "without a fast model the main one answers with less thinking")
    }

    func testAutomaticSpeedSendsOnlyShortQuestionsToTheFastLane() {
        XCTAssertEqual(AgentLane.auto("what time is it in Tokyo?"), .fast)
        XCTAssertNil(AgentLane.auto("  "))
        XCTAssertNil(AgentLane.auto("first line\nsecond line"))
        XCTAssertNil(AgentLane.auto(String(repeating: "a", count: 61)))
        XCTAssertEqual(AgentLane.route("harness-deep"), .deep)
        XCTAssertNil(AgentLane.route("hermes-agent"))

        var config = HarnessConfig.default
        XCTAssertEqual(config.chatLane("hi", agent: nil), .fast)
        config.autoSpeed = false
        XCTAssertNil(config.chatLane("hi", agent: nil))
        let agent = CustomAgent(id: 1, name: "Deep thinker", instructions: "Think.", created: Date(), speed: "deep")
        XCTAssertEqual(config.chatLane("hi", agent: agent), .deep, "an agent's own speed wins over automatic speed")
    }

    func testOnlyFastLaneTurnsAskMemoryForAQuickLookup() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var quick: [Bool] = []
        link.memoryContext = { _, _, _, isQuick in
            quick.append(isQuick)
            return nil
        }
        _ = try link.message(chat: "7", text: "how many unread chats", lane: .fast)
        _ = try link.message(chat: "7", text: "plan my week in detail", lane: .deep)
        _ = try link.message(chat: "7", text: "and the weekend too")
        XCTAssertEqual(quick, [true, false, false])
    }

    func testSpeedSettingsDecodeAndValidate() throws {
        XCTAssertTrue(HarnessConfig.default.autoSpeed)
        var config = HarnessConfig.default
        try config.set("autoSpeed", "off")
        try config.set("fastModel", "gpt-mini")
        let reloaded = try JSONDecoder().decode(HarnessConfig.self, from: JSONEncoder().encode(config))
        XCTAssertFalse(reloaded.autoSpeed)
        XCTAssertEqual(reloaded.fastModel, "gpt-mini")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        legacy.removeValue(forKey: "autoSpeed")
        legacy.removeValue(forKey: "fastModel")
        let old = try JSONDecoder().decode(HarnessConfig.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(old.autoSpeed)
        XCTAssertEqual(old.fastModel, "")
    }

    func testAgentsKeepTheirSpeedAndWorkFolder() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        let quick = try agents.create(name: "Quick Helper!", instructions: "Answer briefly.", speed: "Fast").get()
        XCTAssertEqual(quick.lane, .fast)
        XCTAssertEqual(quick.workFolder, "~/work/agents/quick-helper")
        XCTAssertTrue(quick.prompt("hi").contains("~/work/agents/quick-helper"))
        XCTAssertNil(try agents.create(name: "Plain", instructions: "x", speed: "warp").get().lane)
        XCTAssertNil(try agents.update(id: quick.id, name: nil, instructions: nil, speed: "auto").get().lane)
        XCTAssertEqual(try agents.update(id: quick.id, name: nil, instructions: nil, speed: "deep").get().lane, .deep)
        XCTAssertEqual(try agents.update(id: quick.id, name: "Renamed", instructions: nil).get().lane, .deep, "leaving speed out keeps it")
        XCTAssertEqual(CustomAgents(url: url, journal: Journal(url: nil)).find("Renamed")?.lane, .deep)

        var lanes: [AgentLane?] = []
        agents.converse = { _, _, lane, _ in
            lanes.append(lane)
            return .success("ok")
        }
        _ = agents.ask(try XCTUnwrap(agents.find("Renamed")), message: "go", from: nil)
        XCTAssertEqual(lanes, [.deep])
    }

    func testBootstrapRoutesLaneModelsThroughTheProxy() {
        let bootstrap = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        for lane in AgentLane.allCases {
            XCTAssertTrue(bootstrap.contains("platforms.api_server.extra.model_routes.\(lane.route).model \(lane.route) || true"))
            XCTAssertTrue(bootstrap.contains("model_overrides.custom.\(lane.route).context_window \(GuestScripts.contextLength(.default)) || true"))
        }
    }

    func testVMStatsFromAHostileVMAreKeptInRange() throws {
        let stats = try XCTUnwrap(VMStats.parse(#"{"memory_total": 9223372036854775807, "memory_available": -9223372036854775807, "disk_total": -5, "processes": [{"pid": -1, "memory": 9223372036854775807}]}"#))
        XCTAssertGreaterThanOrEqual(stats.memoryAvailable, 0)
        XCTAssertLessThanOrEqual(stats.memoryTotal, 1 << 50)
        XCTAssertGreaterThanOrEqual(stats.memoryTotal - stats.memoryAvailable, 0, "the host can subtract them without overflowing")
        XCTAssertEqual(stats.diskTotal, 0)
    }

    func testVMStatsParse() throws {
        let json = #"{"cpus": 4, "load": 0.5, "memory_total": 4096, "memory_available": 1024, "disk_total": 100, "disk_free": 40, "uptime": 90, "processes": [{"pid": 12, "cpu": 3.5, "memory": 2048, "seconds": 7, "user": "hermes", "command": "python3 x.py"}]}"#
        let stats = try XCTUnwrap(VMStats.parse(json))
        XCTAssertEqual(stats.cpus, 4)
        XCTAssertEqual(stats.memoryAvailable, 1024)
        XCTAssertEqual(stats.processes.first?.pid, 12)
        XCTAssertEqual(stats.processes.first?.command, "python3 x.py")
        XCTAssertNil(VMStats.parse("not json"))
        XCTAssertEqual(stats.swapTotal, 0)
        let swapped = try XCTUnwrap(VMStats.parse(#"{"memory_total": 4096, "memory_available": 1024, "swap_total": 2048, "swap_free": 1536}"#))
        XCTAssertEqual(swapped.swapTotal, 2048)
        XCTAssertEqual(swapped.swapFree, 1536)
        XCTAssertTrue(GuestWidgets.server.contains(#"parts[4] not in ("hermes", "root", "hindsight", "postgres")"#), "Deep Memory's own processes show in Computer")
        XCTAssertFalse(stats.processes[0].isService)
        XCTAssertTrue(VMProcess(pid: 3, cpu: 0, memory: 0, seconds: 0, user: "hermes", command: "/usr/bin/python3 /home/hermes/.harness/harness_mcp.py tasks").isService)
        XCTAssertTrue(VMProcess(pid: 4, cpu: 0, memory: 0, seconds: 0, user: "root", command: "/usr/sbin/sshd").isService)
    }
}

final class ResponseOptionsTests: XCTestCase {
    func testVerbosityAndServiceTierReachTheResponsesRequestOnlyWhenSet() throws {
        var config = HarnessConfig.default
        config.provider = "chatgpt"
        XCTAssertTrue(config.responseOptions.isEmpty)
        try config.set("verbosity", "low")
        try config.set("serviceTier", "priority")
        XCTAssertThrowsError(try config.set("verbosity", "tiny"))
        XCTAssertThrowsError(try config.set("serviceTier", "turbo"))
        let chat: [String: Any] = ["model": "m", "messages": [["role": "user", "content": "hi"]], "response_format": ["type": "json_object"]]
        let request = ResponsesBridge.request(fromChat: chat, options: config.responseOptions)
        XCTAssertEqual((request["text"] as? [String: Any])?["verbosity"] as? String, "low")
        XCTAssertEqual(((request["text"] as? [String: Any])?["format"] as? [String: Any])?["type"] as? String, "json_object")
        XCTAssertEqual(request["service_tier"] as? String, "priority")
        XCTAssertNil(ResponsesBridge.request(fromChat: chat)["service_tier"])
        config.provider = "openrouter"
        XCTAssertTrue(config.responseOptions.isEmpty)
        try config.set("verbosity", "default")
        XCTAssertEqual(config.verbosity, "")
        let decoded = try JSONDecoder().decode(HarnessConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.serviceTier, "priority")
    }
}

final class ServiceTierFallbackTests: XCTestCase {
    func testPriorityIsDroppedWhenThePlanRejectsIt() {
        XCTAssertEqual(ProxyServer.dropsServiceTier(status: 429, error: nil), "rate or usage limit")
        XCTAssertEqual(ProxyServer.dropsServiceTier(status: 400, error: "Unsupported value: 'service_tier'"), "tier not supported")
        XCTAssertNil(ProxyServer.dropsServiceTier(status: 400, error: "context too long"))
        XCTAssertNil(ProxyServer.dropsServiceTier(status: 200, error: nil))
        var config = HarnessConfig.default
        config.provider = "chatgpt"
        config.serviceTier = "priority"
        let proxy = ProxyServer(config: config, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        XCTAssertEqual(proxy.responseOptions["service_tier"] as? String, "priority")
        XCTAssertTrue(proxy.dropServiceTier())
        XCTAssertFalse(proxy.dropServiceTier())
        XCTAssertNil(proxy.responseOptions["service_tier"])
    }
}
