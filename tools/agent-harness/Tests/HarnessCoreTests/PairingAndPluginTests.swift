import XCTest
@testable import HarnessCore

final class ProviderTests: XCTestCase {
    private func validator(_ status: Int?, models: [String] = [], seen: ((URLRequest) -> Void)? = nil) -> LLMKeyValidator {
        LLMKeyValidator { request in
            seen?(request)
            guard let status else { return nil }
            let body = try! JSONSerialization.data(withJSONObject: ["data": models.map { ["id": $0] }])
            return (status, body)
        }
    }

    func testCatalogCoversCloudAndLocalProviders() {
        XCTAssertEqual(LLMProviders.all.map(\.id), ["openrouter", "anthropic", "openai", "chatgpt", "xai", "ollama-cloud", "ollama", "lmstudio"])
        for provider in LLMProviders.all {
            XCTAssertTrue(provider.isLocal ? LLMProviders.isLocalAddress(provider.baseURL) : provider.baseURL.hasPrefix("https://"), provider.id)
            XCTAssertNotNil(URL(string: provider.keyPage))
        }
    }

    func testCustomAddressesNormalizeAndPlainHTTPStaysOnTheLocalNetwork() {
        XCTAssertEqual(LLMProviders.customAddress(" https://api.example.com/v1/ "), "https://api.example.com/v1")
        XCTAssertEqual(LLMProviders.customAddress("https://api.example.com/v1/chat/completions"), "https://api.example.com/v1")
        XCTAssertEqual(LLMProviders.customAddress("http://192.168.1.20:8000/v1"), "http://192.168.1.20:8000/v1")
        XCTAssertEqual(LLMProviders.customAddress("http://localhost:8080/v1/models"), "http://localhost:8080/v1")
        XCTAssertEqual(LLMProviders.customAddress("http://gpu-box.local:8000/v1"), "http://gpu-box.local:8000/v1")
        XCTAssertNil(LLMProviders.customAddress("http://api.example.com/v1"))
        XCTAssertNil(LLMProviders.customAddress("http://172.40.0.1/v1"))
        XCTAssertNil(LLMProviders.customAddress("ftp://api.example.com"))
        XCTAssertNil(LLMProviders.customAddress("api.example.com"))
        XCTAssertTrue(LLMProviders.isCustomId("custom") && LLMProviders.isCustomId("custom-3") && !LLMProviders.isCustomId("customer"))
    }

    func testCustomEndpointsAreCheckedByTheirModelListOrAOneTokenCall() throws {
        var seen: [URLRequest] = []
        func endpoint(models: Int, completions: Int = 200, list: [String] = ["text-embedding-3", "qwen3-32b"]) -> LLMKeyValidator {
            LLMKeyValidator { request in
                seen.append(request)
                let isModels = request.url?.path.hasSuffix("/models") == true
                let body = try! JSONSerialization.data(withJSONObject: isModels ? ["data": list.map { ["id": $0] }] : ["error": ["message": "model not found"]])
                return (isModels ? models : completions, body)
            }
        }
        let base = "https://llm.example.com/v1"
        XCTAssertEqual(endpoint(models: 200).validateCustom(baseURL: base, model: "", key: "secret-123"), .valid(model: "qwen3-32b"))
        XCTAssertEqual(seen.last?.url?.absoluteString, base + "/models")
        XCTAssertEqual(seen.last?.value(forHTTPHeaderField: "Authorization"), "Bearer secret-123")
        XCTAssertEqual(endpoint(models: 200).validateCustom(baseURL: base, model: "my-model", key: nil), .valid(model: "my-model"))
        XCTAssertNil(seen.last?.value(forHTTPHeaderField: "Authorization"))
        guard case .rejected = endpoint(models: 401).validateCustom(baseURL: base, model: "", key: "bad-key-123") else {
            return XCTFail("a refused key is rejected")
        }
        guard case let .rejected(message) = endpoint(models: 404).validateCustom(baseURL: base, model: "", key: nil) else {
            return XCTFail("an endpoint without a model list needs a model name")
        }
        XCTAssertTrue(message.contains("model name"), message)
        seen.removeAll()
        XCTAssertEqual(endpoint(models: 404).validateCustom(baseURL: base, model: "my-model", key: "secret-123"), .valid(model: "my-model"))
        let probe = try XCTUnwrap(seen.last)
        XCTAssertEqual(probe.httpMethod, "POST")
        XCTAssertEqual(probe.url?.absoluteString, base + "/chat/completions")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(probe.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "my-model")
        XCTAssertEqual(body["max_tokens"] as? Int, 1)
        guard case let .rejected(missing) = endpoint(models: 404, completions: 404).validateCustom(baseURL: base, model: "my-model", key: nil) else {
            return XCTFail("no API at the address is rejected")
        }
        XCTAssertTrue(missing.contains("/v1"), missing)
        guard case let .rejected(failed) = endpoint(models: 404, completions: 400).validateCustom(baseURL: base, model: "my-model", key: nil) else {
            return XCTFail("an error answer is rejected")
        }
        XCTAssertTrue(failed.contains("model not found"), failed)
        guard case .unreachable = LLMKeyValidator(fetch: { _ in nil }).validateCustom(baseURL: base, model: "m", key: nil) else {
            return XCTFail("an unreachable endpoint is reported")
        }
    }

    func testValidKeyPicksTheBestAvailableModel() {
        let anthropic = LLMProviders.provider(id: "anthropic")!
        var request: URLRequest?
        XCTAssertEqual(validator(200, models: ["claude-haiku-5-5", "claude-sonnet-5-5"], seen: { request = $0 }).validate(provider: anthropic, key: "sk-ant-test-123456"), .valid(model: "claude-sonnet-5-5"))
        XCTAssertEqual(request?.url?.absoluteString, "https://api.anthropic.com/v1/models")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "x-api-key"), "sk-ant-test-123456")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")

        let openai = LLMProviders.provider(id: "openai")!
        XCTAssertEqual(validator(200, models: ["gpt-4o", "gpt-5.1", "whisper-1"]).validate(provider: openai, key: "sk-proj-123456789"), .valid(model: "gpt-5.1"))
        XCTAssertEqual(validator(200, models: ["gpt-5.5-mini", "gpt-4o"]).validate(provider: openai, key: "sk-proj-123456789"), .valid(model: "gpt-4o"))
        XCTAssertEqual(validator(200, models: []).validate(provider: openai, key: "sk-proj-123456789"), .valid(model: "gpt-5"))
        XCTAssertEqual(validator(200, models: ["grok-4-0709", "grok-3"]).validate(provider: LLMProviders.provider(id: "xai")!, key: "xai-1234567890"), .valid(model: "grok-3"))
    }

    func testRejectedUnreachableAndMalformedKeys() {
        let openrouter = LLMProviders.provider(id: "openrouter")!
        XCTAssertEqual(validator(401).validate(provider: openrouter, key: "sk-or-v1-bad-key"), .rejected("OpenRouter rejected this key."))
        XCTAssertEqual(validator(403).validate(provider: openrouter, key: "sk-or-v1-bad-key"), .rejected("OpenRouter rejected this key."))
        XCTAssertEqual(validator(nil).validate(provider: openrouter, key: "sk-or-v1-good-key"), .unreachable("Couldn't reach OpenRouter. Check the internet connection."))
        XCTAssertEqual(validator(500).validate(provider: openrouter, key: "sk-or-v1-good-key"), .unreachable("OpenRouter answered 500. Try again later."))
        var called = false
        XCTAssertEqual(validator(200, seen: { _ in called = true }).validate(provider: openrouter, key: "short"), .rejected("This doesn't look like an API key."))
        XCTAssertEqual(validator(200, seen: { _ in called = true }).validate(provider: openrouter, key: "has a space inside it"), .rejected("This doesn't look like an API key."))
        XCTAssertFalse(called)
    }

    func testConfigSwitchesProviderAndInfersItForOldConfigs() throws {
        var config = HarnessConfig.default
        try config.set("provider", "xai")
        XCTAssertEqual(config.llmBaseURL, "https://api.x.ai/v1")
        XCTAssertEqual(config.model, "grok-4")
        XCTAssertThrowsError(try config.set("provider", "bard"))
        let old = Data("{\"model\":\"m\",\"llmBaseURL\":\"https://api.openai.com/v1\"}".utf8)
        let decoded = try JSONDecoder().decode(HarnessConfig.self, from: old)
        XCTAssertEqual(decoded.provider, "openai")
        XCTAssertFalse(decoded.paired)
        let custom = try JSONDecoder().decode(HarnessConfig.self, from: Data("{\"llmBaseURL\":\"http://localhost:1234/v1\"}".utf8))
        XCTAssertEqual(custom.provider, "custom")
        XCTAssertNil(custom.llmProvider)
    }

    func testProxyHeadersFollowTheProvider() {
        XCTAssertEqual(LLMProviders.provider(id: "openai")!.headers(key: "k").map(\.0), ["Authorization"])
        XCTAssertEqual(LLMProviders.provider(id: "anthropic")!.headers(key: "k").map(\.0), ["Authorization", "x-api-key", "anthropic-version"])
        XCTAssertEqual(LLMProviders.provider(id: "openrouter")!.headers(key: "k").map(\.0), ["Authorization", "HTTP-Referer", "X-Title"])
    }
}

final class PairingTests: XCTestCase {
    private var root: URL!
    private var secrets: SecretStore!
    private var harness: Harness!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-pairing-\(UUID().uuidString)")
        secrets = SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())")
        harness = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        harness.handlesSignals = false
    }

    override func tearDown() {
        try? secrets.remove(.llm)
        for account in [PairingSeal.keyAccount, StateSeal.account] {
            try? secrets.remove(account: account)
        }
        for provider in LLMProviders.all {
            try? secrets.remove(account: Harness.keyAccount(provider.id))
        }
        for index in 1 ... 3 {
            try? secrets.remove(account: Harness.keyAccount("custom-\(index)"))
        }
        try? FileManager.default.removeItem(at: root)
    }

    func testOmniRouteConnectsAsACustomEndpointWithItsLocalAddress() throws {
        var seen: [URLRequest] = []
        harness.keyValidator = LLMKeyValidator { request in
            seen.append(request)
            return (200, try! JSONSerialization.data(withJSONObject: ["data": [["id": "auto"], ["id": "claude-sonnet-5.5"]]]))
        }
        XCTAssertEqual(harness.modelAccounts().filter { !$0.connected && $0.provider.isCustom }.map(\.provider.id), ["omniroute", "custom"])
        let (status, body) = harness.updateCredentials(["provider": "omniroute"])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(seen.last?.url?.absoluteString, "http://127.0.0.1:20128/v1/models")
        XCTAssertNil(seen.last?.value(forHTTPHeaderField: "Authorization"))
        let config = try harness.loadConfig()
        XCTAssertEqual(config.customProviders, [CustomLLMEndpoint(id: "custom-1", name: "OmniRoute", baseURL: "http://127.0.0.1:20128/v1", model: "auto", hasKey: false)])
        XCTAssertEqual(config.provider, "custom-1")
        XCTAssertEqual(config.llmProvider?.title, "OmniRoute")
        let remote = harness.updateCredentials(["provider": "omniroute", "baseURL": "https://omni.example.com/v1", "apiKey": "omni-key-123", "model": "claude-sonnet-5.5"])
        XCTAssertEqual(remote.0, 200, "\(remote.1)")
        XCTAssertEqual(seen.last?.value(forHTTPHeaderField: "Authorization"), "Bearer omni-key-123")
        XCTAssertEqual(try harness.loadConfig().customProviders.map(\.id), ["custom-1", "custom-2"])
    }

    func testCustomEndpointsConnectSwitchAndRemove() throws {
        var seen: [URLRequest] = []
        harness.keyValidator = LLMKeyValidator { request in
            seen.append(request)
            return (200, try! JSONSerialization.data(withJSONObject: ["data": [["id": "lab-model"]]]))
        }
        let (status, body) = harness.updateCredentials(["provider": "custom", "name": "Lab", "baseURL": "https://llm.example.com/v1/", "apiKey": "secret-key-123"])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(body["provider"] as? String, "custom-1")
        XCTAssertEqual(body["model"] as? String, "lab-model")
        var config = try harness.loadConfig()
        XCTAssertEqual(config.provider, "custom-1")
        XCTAssertEqual(config.llmBaseURL, "https://llm.example.com/v1")
        XCTAssertEqual(config.llmProvider?.title, "Lab")
        XCTAssertEqual(config.customProviders, [CustomLLMEndpoint(id: "custom-1", name: "Lab", baseURL: "https://llm.example.com/v1", model: "lab-model", hasKey: true)])
        XCTAssertEqual(harness.providerKey("custom-1"), "secret-key-123")
        XCTAssertTrue(harness.hasModelKey)
        XCTAssertEqual(harness.modelAccounts().filter { $0.provider.isCustom }.map(\.provider.id), ["custom-1", "omniroute", "custom"])
        XCTAssertEqual(harness.modelAccounts().first { $0.provider.id == "custom-1" }?.active, true)

        let keyless = harness.updateCredentials(["provider": "custom", "baseURL": "http://127.0.0.1:8000/v1", "model": "local-model"])
        XCTAssertEqual(keyless.0, 200, "\(keyless.1)")
        config = try harness.loadConfig()
        XCTAssertEqual(config.provider, "custom-2")
        XCTAssertEqual(config.customEndpoint("custom-2")?.name, "127.0.0.1")
        XCTAssertEqual(config.customEndpoint("custom-2")?.hasKey, false)
        XCTAssertNil(seen.last?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(harness.hasModelKey)
        XCTAssertEqual(harness.modelKey(config), LLMProvider.localKey)

        XCTAssertEqual(harness.updateCredentials(["provider": "custom", "baseURL": "http://example.com/v1", "apiKey": "k-123456"]).0, 400)
        XCTAssertEqual(harness.updateCredentials(["provider": "custom-9", "apiKey": ""]).0, 400)

        let back = harness.updateCredentials(["provider": "custom-1", "apiKey": ""])
        XCTAssertEqual(back.0, 200, "\(back.1)")
        XCTAssertEqual(seen.last?.value(forHTTPHeaderField: "Authorization"), "Bearer secret-key-123")
        XCTAssertEqual(try harness.loadConfig().provider, "custom-1")

        guard case .failure = harness.removeModelAccount("custom-1") else {
            return XCTFail("the endpoint in use stays")
        }
        guard case .success = harness.removeModelAccount("custom-2") else {
            return XCTFail("an unused endpoint is removed")
        }
        XCTAssertEqual(try harness.loadConfig().customProviders.map(\.id), ["custom-1"])
    }

    private func accept(models: [String] = ["claude-sonnet-5-5"], status: Int = 200) {
        harness.keyValidator = LLMKeyValidator { _ in (status, try! JSONSerialization.data(withJSONObject: ["data": models.map { ["id": $0] }])) }
    }

    func testCredentialSwitchImmediatelySuspendsOldAgent() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        harness.currentLink = link
        harness.setPhase(.ready)
        accept()

        let (status, body) = harness.updateCredentials(["provider": "anthropic", "apiKey": "sk-ant-valid-key-1"])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(harness.phase, .starting)
        XCTAssertFalse(harness.isAgentReady)
        XCTAssertFalse(link.isReady)
        XCTAssertTrue(link.probe(), "the old guest is still running during the callback delay")
        XCTAssertFalse(link.isReady, "a health probe must not reopen the old route")
        XCTAssertThrowsError(try link.message(chat: "1", text: "hi")) { error in
            XCTAssertEqual((error as? AgentLinkError)?.description, AgentLinkError.agentNotReady.description)
        }
    }

    func testApprovalsFromChatAskOnTheMacBeforeTurningOff() throws {
        var asked = 0
        var restarts = 0
        var approve = false
        harness.confirmMacScript = { _ in
            asked += 1
            return approve
        }
        harness.onRestartRequested = { restarts += 1 }
        let initial = try harness.loadConfig().autoApprove
        if initial {
            _ = try harness.setAutoApprove(false)
        }
        guard case .failure = harness.changeApprovals(autoApprove: true) else { return XCTFail("declined on the Mac must fail") }
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(try harness.loadConfig().autoApprove)
        approve = true
        guard case .success = harness.changeApprovals(autoApprove: true) else { return XCTFail("approved on the Mac") }
        XCTAssertTrue(try harness.loadConfig().autoApprove)
        guard case let .success(same) = harness.changeApprovals(autoApprove: true) else { return XCTFail("no change") }
        XCTAssertTrue(same.contains("already"))
        guard case .success = harness.changeApprovals(autoApprove: false) else { return XCTFail("tightening never asks") }
        XCTAssertEqual(asked, 2)
        XCTAssertFalse(try harness.loadConfig().autoApprove)
        _ = harness.requestRestart()
        let deadline = Date().addingTimeInterval(10)
        while restarts < 2, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(restarts, 2, "both approval changes share one restart, plus the one asked for")
    }

    func testAcceptStoresTheKeyAndPairs() throws {
        accept()
        harness.pairingRequested = true
        var changed = false
        harness.onCredentialsChanged = { changed = true }
        let (status, body) = harness.pair(["accept": true, "provider": "anthropic", "apiKey": "sk-ant-valid-key-1"])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(body["model"] as? String, "claude-sonnet-5-5")
        XCTAssertFalse(harness.pairingRequested)
        let config = try harness.loadConfig()
        XCTAssertTrue(config.paired)
        XCTAssertEqual(config.provider, "anthropic")
        XCTAssertEqual(config.llmBaseURL, "https://api.anthropic.com/v1")
        XCTAssertEqual(harness.providerKey("anthropic"), "sk-ant-valid-key-1")
        let status2 = harness.statusJSON()
        XCTAssertEqual(status2["paired"] as? Bool, true)
        XCTAssertEqual(status2["providerTitle"] as? String, "Claude (Anthropic)")
        XCTAssertEqual(status2["hasKey"] as? Bool, true)
        XCTAssertEqual(status2["phase"] as? String, "notProvisioned")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(changed)
        let raw = try String(contentsOf: harness.paths.config, encoding: .utf8)
        XCTAssertFalse(raw.contains("sk-ant-valid-key-1"))
    }

    func testSetupProgressOnlyMovesForwardAndFinishesWhenTheAgentIsReady() {
        XCTAssertNil(harness.phaseProgress)
        harness.setPhase(.provisioning, "Downloading Debian")
        harness.startSetup(plugins: [HarnessPlugins.toolboxId])
        harness.updateSetup { $0.downloaded(50, of: 100) }
        let first = harness.phaseProgress ?? -1
        XCTAssertGreaterThan(first, 0)
        harness.updateSetup { $0.apply(guestLine: "provision: installing the agent (stable)") }
        XCTAssertGreaterThanOrEqual(harness.phaseProgress ?? -1, first, "progress never moves back")
        XCTAssertEqual(harness.setupProgress?[.memory].state, .skipped, "a plugin that isn't installed with the VM is left out")
        harness.updateSetup { $0.apply(guestLine: GuestScripts.provisionSucceeded) }
        harness.setPhase(.stopped)
        XCTAssertEqual(harness.setupProgress?[.start].state, .active, "the setup lasts until the agent is up")
        harness.setPhase(.starting)
        harness.setPhase(.ready)
        XCTAssertEqual(harness.setupProgress?.isFinished, true)
        XCTAssertEqual(harness.setupProgress?[.start].state, .done)
        harness.dismissSetup()
        XCTAssertNil(harness.setupProgress)
        harness.setPhase(.provisioning, "Downloading Debian")
        XCTAssertNil(harness.phaseProgress, "a new setup starts over")
    }

    func testABootThatNeverGetsReadyIsRestartedAFewTimesThenReported() {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let machine = HarnessVirtualMachine(paths: harness.paths, config: .default, mode: .run, proxy: proxy, journal: Journal(url: nil))
        var restarts = 0
        harness.onUnresponsive = { restarts += 1 }
        harness.setPhase(.starting, "Booting")
        for attempt in 1 ... Harness.bootTimeoutRestarts {
            harness.bootTimedOut(machine)
            XCTAssertEqual(harness.phase, .starting, "attempt \(attempt) restarts instead of failing")
        }
        let restarted = expectation(description: "restarts reach the app")
        DispatchQueue.main.async { restarted.fulfill() }
        wait(for: [restarted], timeout: 2)
        XCTAssertEqual(restarts, Harness.bootTimeoutRestarts)
        harness.bootTimedOut(machine)
        XCTAssertEqual(harness.phase, .failed, "after the restarts it says so instead of looping")
        harness.setPhase(.starting, "Booting")
        harness.bootTimedOut(machine)
        XCTAssertEqual(harness.phase, .starting, "a later Start gets its restarts back")
        harness.noteBootReady()
        harness.onUnresponsive = nil
    }

    func testWaitingForTheAgentCountsUptimeNotSleepAndGivesUpInTime() {
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
            throw HarnessFailure("no agent")
        }
        var clock: TimeInterval = 0
        let started = Date()
        XCTAssertFalse(link.waitUntilReady(timeout: 3) {
            clock += 1
            return clock
        })
        XCTAssertLessThan(Date().timeIntervalSince(started), 8, "an unreachable agent doesn't hold the wait for the probe's old 600 s timeout")
    }

    func testSetupRetriesWhatCanPassOnASecondTryButNotABlockedNetwork() {
        XCTAssertTrue(Harness.retriesSetup(stalled: true, outcome: nil, networkBlocked: false, attempt: 1))
        XCTAssertTrue(Harness.retriesSetup(stalled: true, outcome: nil, networkBlocked: false, attempt: 2))
        XCTAssertFalse(Harness.retriesSetup(stalled: true, outcome: nil, networkBlocked: false, attempt: Harness.provisionAttempts))
        XCTAssertTrue(Harness.retriesSetup(stalled: false, outcome: "\(GuestScripts.provisionFailed) hermes install", networkBlocked: false, attempt: 1), "a failed install gets one more full try")
        XCTAssertFalse(Harness.retriesSetup(stalled: false, outcome: "\(GuestScripts.provisionFailed) hermes install", networkBlocked: false, attempt: 2))
        XCTAssertFalse(Harness.retriesSetup(stalled: true, outcome: nil, networkBlocked: true, attempt: 1), "a blocked network needs the user, not another 5 minutes")
        XCTAssertFalse(Harness.retriesSetup(stalled: false, outcome: GuestScripts.provisionSucceeded, networkBlocked: false, attempt: 1))
    }

    func testAFullMacIsNamedInsteadOfFailingSomewhereElse() {
        XCTAssertNil(Harness.setupSpaceProblem(freeBytes: 50 * 1024 * 1024 * 1024))
        XCTAssertNil(Harness.setupSpaceProblem(freeBytes: nil), "an unknown volume doesn't block setup")
        let tight = Harness.setupSpaceProblem(freeBytes: 3 * 1024 * 1024 * 1024)
        XCTAssertTrue(tight?.contains("free on this Mac") == true, tight ?? "")
        XCTAssertNil(Harness.macFullProblem(freeBytes: 5 * 1024 * 1024 * 1024))
        XCTAssertTrue(Harness.macFullProblem(freeBytes: 200 * 1024 * 1024)?.contains("Free some space on the Mac") == true)
    }

    func testSetupStopsBeforeDownloadingWhenTheMacIsFull() throws {
        try XCTSkipIf((Harness.freeBytes(at: harness.paths.storageRoot) ?? 0) < Harness.setupRoomBytes, "this Mac is actually short on space")
        XCTAssertNil(Harness.setupSpaceProblem(freeBytes: Harness.freeBytes(at: harness.paths.storageRoot)))
    }

    func testAnUnreadableConfigIsSetAsideInsteadOfBlockingTheAgent() throws {
        try Data("{ truncated".utf8).write(to: harness.paths.config)
        XCTAssertEqual(try harness.loadConfig().model, HarnessConfig.default.model)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.paths.config.path), "the bad file moved aside")
        let kept = try FileManager.default.contentsOfDirectory(atPath: harness.paths.root.path).filter { $0.hasPrefix("config.unreadable-") }
        XCTAssertEqual(kept.count, 1, "and kept, so nothing is lost")
        XCTAssertTrue(harness.incidents.needsAttention)
    }

    func testAPhaseChangeTellsTheAppAtOnce() {
        let changed = expectation(description: "phase change reported")
        changed.assertForOverFulfill = false
        harness.onPhaseChange = { changed.fulfill() }
        harness.setPhase(.starting, "Booting")
        wait(for: [changed], timeout: 2)
        harness.onPhaseChange = nil
    }

    func testAFailedSetupShowsWhichStepFailed() {
        harness.setPhase(.provisioning, "Downloading Debian")
        harness.startSetup(plugins: [])
        harness.updateSetup {
            $0.finish(.download)
            $0.finish(.unpack)
            $0.apply(guestLine: "provision: installing the agent (stable)")
        }
        harness.setPhase(.failed, "hermes install")
        XCTAssertEqual(harness.setupProgress?.isFailed, true)
        XCTAssertEqual(harness.setupProgress?[.agent].state, .failed)
        XCTAssertEqual(harness.setupProgress?[.agent].detail, "hermes install")
    }

    func testANewSetupAttemptClearsTheLastAttemptsFailure() {
        harness.incidents.dismiss()
        harness.setPhase(.failed, "provisioning failed: /usr/bin/tar was stopped by signal 15 before it finished; it runs again on the next start")
        XCTAssertTrue(harness.incidents.needsAttention)
        harness.setPhase(.provisioning, "Downloading Debian")
        XCTAssertFalse(harness.incidents.needsAttention, "the retry in progress isn't shown as a failure")
        harness.setPhase(.failed, "provisioning failed: disk.raw is missing from the image archive")
        XCTAssertTrue(harness.incidents.needsAttention, "a failing retry reports again")
    }

    func testAcceptWithoutCredentialsPairsAndOpensTheModelPage() throws {
        harness.pairingRequested = true
        var shown: String?
        var changed = false
        harness.onShowWindow = { shown = $0 }
        harness.onCredentialsChanged = { changed = true }
        let (status, body) = harness.pair(["accept": true])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(body["paired"] as? Bool, true)
        XCTAssertFalse(harness.pairingRequested)
        XCTAssertTrue(try harness.loadConfig().paired)
        XCTAssertEqual(harness.statusJSON()["hasKey"] as? Bool, false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(shown, "model")
        XCTAssertFalse(changed)
    }

    func testAcceptWithoutCredentialsStartsWithTheKeySavedInTeleharness() throws {
        accept()
        XCTAssertEqual(harness.updateCredentials(["provider": "anthropic", "apiKey": "sk-ant-valid-key-1"]).0, 200)
        XCTAssertFalse(try harness.loadConfig().paired)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        harness.pairingRequested = true
        var shown: String?
        var changed = false
        harness.onShowWindow = { shown = $0 }
        harness.onCredentialsChanged = { changed = true }
        let (status, body) = harness.pair(["accept": true])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(body["provider"] as? String, "anthropic")
        XCTAssertTrue(try harness.loadConfig().paired)
        XCTAssertEqual(harness.providerKey("anthropic"), "sk-ant-valid-key-1")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(changed)
        XCTAssertNil(shown)
    }

    func testDeclineAndBadKeysDoNotPair() throws {
        harness.pairingRequested = true
        XCTAssertEqual(harness.pair(["accept": false]).0, 200)
        XCTAssertFalse(harness.pairingRequested)
        accept(status: 401)
        harness.pairingRequested = true
        let (status, body) = harness.pair(["accept": true, "provider": "openai", "apiKey": "sk-proj-wrong-key"])
        XCTAssertEqual(status, 400)
        XCTAssertEqual(body["error"] as? String, "OpenAI API (key) rejected this key.")
        XCTAssertEqual(harness.pair(["accept": true, "provider": "bard", "apiKey": "x-123456789"]).0, 400)
        XCTAssertEqual(harness.pair(["accept": true, "provider": "openai"]).0, 400)
        XCTAssertFalse(try harness.loadConfig().paired)
        XCTAssertNil(harness.providerKey("openai"))
    }

    func testCredentialsUpdateKeepsPairingAndDisconnectClearsIt() throws {
        accept(models: ["grok-4"])
        harness.pairingRequested = true
        XCTAssertEqual(harness.pair(["accept": true, "provider": "xai", "apiKey": "xai-first-key-1"]).0, 200)
        accept(models: ["gpt-5"])
        let (status, body) = harness.updateCredentials(["provider": "openai", "apiKey": "sk-proj-second-1"])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(try harness.loadConfig().provider, "openai")
        XCTAssertTrue(try harness.loadConfig().paired)
        XCTAssertEqual(harness.providerKey("openai"), "sk-proj-second-1")
        XCTAssertEqual(harness.updateCredentials(["provider": "openai"]).0, 200)
        XCTAssertEqual(harness.updateCredentials(["provider": "anthropic"]).0, 400)
        XCTAssertEqual(harness.providerKey("xai"), "xai-first-key-1", "connecting a second account keeps the first")
        accept(models: ["grok-4", "grok-5"])
        let (back, backBody) = harness.updateCredentials(["provider": "xai"])
        XCTAssertEqual(back, 200, "\(backBody)")
        XCTAssertEqual(try harness.loadConfig().provider, "xai")
        XCTAssertEqual(try harness.loadConfig().model, "grok-4", "switching back restores the model last used there")
        let accounts = harness.modelAccounts()
        XCTAssertEqual(accounts.filter(\.connected).map(\.provider.id).sorted(), ["openai", "xai"])
        XCTAssertEqual(accounts.first { $0.active }?.provider.id, "xai")
        guard case .failure = harness.setModel("grok-5", effort: "high", expectedProvider: "openai") else {
            return XCTFail("a stale provider selection must be rejected")
        }
        XCTAssertEqual(try harness.loadConfig().model, "grok-4")
        XCTAssertEqual(try harness.loadConfig().effort, "")
        guard case let .success(selection) = harness.setModel("grok-5", effort: "high", expectedProvider: "xai") else {
            return XCTFail("the active provider must accept its selection")
        }
        XCTAssertEqual(selection.model, "grok-5")
        XCTAssertEqual(selection.effort, "high")
        try harness.setSpeed(fastModel: "grok-3")
        XCTAssertEqual(try harness.loadConfig().lane(.fast).model, "grok-3")
        guard case .success = harness.setModel("grok-4", effort: nil) else {
            return XCTFail("a new model is accepted live")
        }
        XCTAssertEqual(try harness.loadConfig().fastModel, "", "a new model replaces the fast model so quick answers don't keep the old one")
        XCTAssertEqual(try harness.loadConfig().lane(.fast).model, "grok-4")
        try harness.setSpeed(fastModel: "grok-3")
        guard case .success = harness.setModel("grok-4", effort: "low") else {
            return XCTFail("changing only the effort is accepted")
        }
        XCTAssertEqual(try harness.loadConfig().fastModel, "grok-3", "the same model keeps the chosen fast model")
        guard case .failure = harness.removeModelAccount("xai") else { return XCTFail("the account in use can't be removed") }
        XCTAssertNoThrow(try harness.removeModelAccount("openai").get())
        XCTAssertNil(harness.providerKey("openai"))
        XCTAssertEqual(harness.disconnect().0, 200)
        XCTAssertFalse(try harness.loadConfig().paired)
    }

    func testVoiceNeedsThePluginAndARunningAgent() throws {
        XCTAssertEqual(harness.transcribe(Data([1, 2, 3])), .failure(HarnessFailure("Voice messages need the Whisper plugin. Install it in Dictator → Plugins.")))
        var store = PluginStore()
        store.installed["whisper"] = PluginStore.Record(version: 1, installedAt: Date())
        try store.save(to: harness.paths.plugins)
        XCTAssertEqual(harness.transcribe(Data([1, 2, 3])), .failure(HarnessFailure("The agent isn't running. Start it in Dictator.")))
        XCTAssertEqual(harness.statusJSON()["voice"] as? Bool, true)
        XCTAssertEqual(harness.statusJSON()["plugins"] as? [String], ["whisper"])
    }

    func testPluginInstallRefusesWithoutAProvisionedImage() {
        let done = expectation(description: "refused")
        harness.installPlugin(id: "whisper") { result in
            if case let .failure(error) = result {
                XCTAssertEqual("\(error)", HarnessError.notProvisioned.description)
            } else {
                XCTFail("expected a failure")
            }
            done.fulfill()
        }
        harness.installPlugin(id: "nope") { result in
            if case .success = result { XCTFail("unknown plugin") }
        }
        wait(for: [done], timeout: 2)
    }

    func testControlSocketRoutesThroughTheHarness() throws {
        accept()
        let hooks = ClientHooks(
            link: { nil },
            status: { [harness] in harness!.statusJSON() },
            pair: { [harness] in harness!.pair($0) },
            credentials: { [harness] in harness!.updateCredentials($0) },
            disconnect: { [harness] in harness!.disconnect() },
            transcribe: { audio, _ in audio == Data("hello".utf8) ? .success(HarnessTranscript(text: "remind me to call mom")) : .failure(HarnessFailure("bad audio")) }
        )
        let client = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), broker: harness.broker)
        let providers = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(exchange("GET /v1/providers HTTP/1.1\r\n\r\n", serve: client.serve).body.utf8)) as? [String: Any])
        XCTAssertEqual((providers["providers"] as? [[String: Any]])?.count, LLMProviders.all.count)
        let unasked = "{\"accept\":true}"
        XCTAssertTrue(exchange("POST /v1/pair HTTP/1.1\r\nContent-Length: \(unasked.utf8.count)\r\n\r\n\(unasked)", serve: client.serve).head.hasPrefix("HTTP/1.1 409"), "nobody asked to pair")
        harness.pairingRequested = true
        let pairBody = "{\"accept\":true,\"provider\":\"anthropic\",\"apiKey\":\"sk-ant-valid-key-2\"}"
        let paired = exchange("POST /v1/pair HTTP/1.1\r\nContent-Length: \(pairBody.utf8.count)\r\n\r\n\(pairBody)", serve: client.serve)
        XCTAssertTrue(paired.head.hasPrefix("HTTP/1.1 200"), paired.body)
        let status = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(exchange("GET /v1/status HTTP/1.1\r\n\r\n", serve: client.serve).body.utf8)) as? [String: Any])
        XCTAssertEqual(status["paired"] as? Bool, true)
        XCTAssertEqual(status["ready"] as? Bool, false)
        XCTAssertEqual(status["appConnected"] as? Bool, false)

        let voice = "{\"chat\":\"1\",\"audio\":\"\(Data("hello".utf8).base64EncodedString())\"}"
        let notRunning = exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(voice.utf8.count)\r\n\r\n\(voice)", serve: client.serve)
        XCTAssertTrue(notRunning.head.hasPrefix("HTTP/1.1 503"))
        XCTAssertTrue(notRunning.body.contains("remind me to call mom"))
        let badVoice = "{\"chat\":\"1\",\"audio\":\"\(Data("noise".utf8).base64EncodedString())\"}"
        let rejected = exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(badVoice.utf8.count)\r\n\r\n\(badVoice)", serve: client.serve)
        XCTAssertTrue(rejected.head.hasPrefix("HTTP/1.1 422"))
        XCTAssertTrue(rejected.body.contains("bad audio"))
        let chunk = "{\"audio\":\"\(Data("hello".utf8).base64EncodedString())\"}"
        let transcribed = exchange("POST /v1/transcribe HTTP/1.1\r\nContent-Length: \(chunk.utf8.count)\r\n\r\n\(chunk)", serve: client.serve)
        XCTAssertTrue(transcribed.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(transcribed.body.contains("remind me to call mom"))
        let noisy = "{\"audio\":\"\(Data("noise".utf8).base64EncodedString())\"}"
        XCTAssertTrue(exchange("POST /v1/transcribe HTTP/1.1\r\nContent-Length: \(noisy.utf8.count)\r\n\r\n\(noisy)", serve: client.serve).head.hasPrefix("HTTP/1.1 422"))
        let notBase64 = "{\"chat\":\"1\",\"audio\":\"%%%\"}"
        XCTAssertTrue(exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(notBase64.utf8.count)\r\n\r\n\(notBase64)", serve: client.serve).head.hasPrefix("HTTP/1.1 400"))
        XCTAssertTrue(exchange("POST /v1/disconnect HTTP/1.1\r\nContent-Length: 0\r\n\r\n", serve: client.serve).head.hasPrefix("HTTP/1.1 200"))
        XCTAssertFalse(try harness.loadConfig().paired)
    }

    func testDiagnosticsBundleIsMadeOnlyWhereTheHookIsInstalled() throws {
        let hooks = ClientHooks(link: { nil }, status: { [:] }, pair: { _ in (200, [:]) }, credentials: { _ in (200, [:]) }, disconnect: { (200, [:]) }, transcribe: { _, _ in .failure(HarnessFailure("no audio")) })
        let client = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), broker: harness.broker)
        let request = "POST /v1/diagnostics/bundle HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}"
        XCTAssertTrue(exchange(request, serve: client.serve).head.hasPrefix("HTTP/1.1 404"))
        client.diagnostics = { [harness] in harness!.makeDiagnostics(in: URL(fileURLWithPath: NSTemporaryDirectory())) }
        let reply = exchange(request, serve: client.serve)
        XCTAssertTrue(reply.head.hasPrefix("HTTP/1.1 200"), reply.body)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: Any])
        let path = try XCTUnwrap(body["path"] as? String)
        XCTAssertTrue(path.hasSuffix(".zip") && FileManager.default.fileExists(atPath: path), path)
        try? FileManager.default.removeItem(atPath: path)
    }

    func testPendingReplayWaitsForAReadyAgent() throws {
        var replays = 0
        var hooks = ClientHooks(link: { nil }, status: { [:] }, pair: { _ in (200, [:]) }, credentials: { _ in (200, [:]) }, disconnect: { (200, [:]) }, transcribe: { _, _ in .failure(HarnessFailure("no audio")) })
        hooks.replayPending = { _ in replays += 1 }
        let client = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), broker: harness.broker)
        let reply = exchange("POST /v1/pending/replay HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: client.serve)
        XCTAssertTrue(reply.head.hasPrefix("HTTP/1.1 200"), reply.body)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: Any])
        XCTAssertEqual(body["ready"] as? Bool, false)
        XCTAssertEqual(body["pending"] as? Int, 0)
        XCTAssertEqual(replays, 0)
    }
}

final class PluginTests: XCTestCase {
    func testInternetIsOnByDefaultAndCanBeTurnedOff() throws {
        XCTAssertTrue(HarnessConfig.default.internet)
        XCTAssertTrue(try JSONDecoder().decode(HarnessConfig.self, from: Data("{}".utf8)).internet)
        var config = HarnessConfig.default
        try config.set("internet", "off")
        XCTAssertFalse(config.internet)
        let saved = try JSONDecoder().decode(HarnessConfig.self, from: JSONEncoder().encode(config))
        XCTAssertFalse(saved.internet)
        try config.set("internet", "on")
        XCTAssertTrue(config.internet)
        XCTAssertThrowsError(try config.set("internet", "maybe"))
        XCTAssertTrue(HarnessPlugins.internetScript.contains("DHCP=yes"))
        XCTAssertFalse(HarnessPlugins.internetScript.contains("poweroff"))
    }

    func testInstalledPluginsRaiseTheVMMemoryFloor() {
        var store = PluginStore()
        XCTAssertEqual(store.minimumMemoryMB, 0)
        store.installed["whisper"] = PluginStore.Record(version: 2, installedAt: Date())
        XCTAssertEqual(store.minimumMemoryMB, 4096)
        XCTAssertGreaterThanOrEqual(HarnessConfig.default.memoryMB, 4096)
    }

    func testWhisperServiceIsMemoryCapped() throws {
        let plugin = try XCTUnwrap(HarnessPlugins.plugin(id: "whisper"))
        XCTAssertTrue(plugin.installScript.contains("MemoryMax="))
        XCTAssertFalse(HarnessPlugins.whisperServer.contains("metadata_errors"))
        XCTAssertTrue(HarnessPlugins.whisperServer.contains("MODEL.transcribe(audio"))
        XCTAssertTrue(HarnessPlugins.bootScript(internet: false, whisper: false)?.contains("fsck.repair=yes") == true)
        XCTAssertTrue(HarnessPlugins.bootScript(internet: false, whisper: false)?.contains("TimeoutStartSec=300") == true)
        XCTAssertTrue(GuestScripts.userData(config: .default).contains("TimeoutStartSec=300"))
        XCTAssertTrue(HarnessPlugins.bootScript(internet: false, whisper: true)?.contains("systemctl restart harness-whisper.service") == true)
        XCTAssertTrue(HarnessPlugins.bootScript(internet: true, whisper: false)?.contains("DHCP=yes") == true)
    }

    func testMaintenanceScriptIsValidBashAndReportsTheOutcome() throws {
        let plugin = try XCTUnwrap(HarnessPlugins.plugin(id: "whisper"))
        let script = HarnessPlugins.maintenanceScript(for: plugin)
        XCTAssertTrue(script.hasPrefix("#!/bin/bash\n"))
        XCTAssertTrue(script.contains("report \"\(GuestScripts.provisionSucceeded) whisper\""))
        XCTAssertTrue(script.contains("\(GuestScripts.provisionFailed) whisper"))
        XCTAssertTrue(script.contains("\nHARNESS_WHISPER_SERVER\n"))
        XCTAssertTrue(script.contains("VSOCK-LISTEN:\(HarnessPlugins.whisperPort)"))
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("maintenance-\(getpid()).sh")
        defer { try? FileManager.default.removeItem(at: url) }
        try script.write(to: url, atomically: true, encoding: .utf8)
        let bash = Process()
        bash.executableURL = URL(fileURLWithPath: "/bin/bash")
        bash.arguments = ["-n", url.path]
        let errors = Pipe()
        bash.standardError = errors
        try bash.run()
        bash.waitUntilExit()
        XCTAssertEqual(bash.terminationStatus, 0, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func testWhisperServerCompiles() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("whisper_server_\(getpid()).py")
        defer { try? FileManager.default.removeItem(at: url) }
        try HarnessPlugins.whisperServer.write(to: url, atomically: true, encoding: .utf8)
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", "-c", "import ast,sys; ast.parse(open(sys.argv[1]).read())", url.path]
        try python.run()
        python.waitUntilExit()
        XCTAssertEqual(python.terminationStatus, 0)
    }

    func testImageCarriesTheMaintenanceHook() {
        let userData = GuestScripts.userData(config: .default)
        XCTAssertTrue(userData.contains("/etc/systemd/system/harness-maintenance.service"))
        XCTAssertTrue(userData.contains("harness-maintenance.service hermes-gateway.service"))
        XCTAssertTrue(userData.contains("/harness/maintenance.sh"))
        XCTAssertGreaterThanOrEqual(GuestScripts.imageVersion, 2)
    }

    func testProxyServesMaintenanceOnlyWhenOffered() {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        XCTAssertTrue(exchange("GET /harness/maintenance.sh HTTP/1.1\r\n\r\n", serve: proxy.serve).head.hasPrefix("HTTP/1.1 404"))
        proxy.maintenanceScript = "#!/bin/bash\necho hi\n"
        let offered = exchange("GET /harness/maintenance.sh HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertTrue(offered.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertEqual(offered.body, "#!/bin/bash\necho hi\n")
    }

    func testPluginStoreRoundTrip() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("plugins-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(PluginStore.load(from: url), PluginStore())
        var store = PluginStore()
        store.installed["whisper"] = PluginStore.Record(version: 1, installedAt: Date(timeIntervalSince1970: 1_800_000_000))
        try store.save(to: url)
        XCTAssertEqual(PluginStore.load(from: url), store)
        XCTAssertEqual(store.capabilities, ["voice"])
        try Data("garbage".utf8).write(to: url)
        XCTAssertEqual(PluginStore.load(from: url), PluginStore())
    }

    func testTranscribeTalksHTTPToTheGuestService() {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let served = expectation(description: "served")
        var received = ""
        DispatchQueue.global().async {
            let request = try? HTTPRequestReader(source: FileDescriptorSource(fd: fds[1])).readRequest()
            received = "\(request?.method ?? "") \(request?.path ?? "")\(request?.query.map { "?" + $0 } ?? "") \(String(decoding: request?.body ?? Data(), as: UTF8.self))"
            SocketWriter(fd: fds[1]).respondJSON(status: 200, ["text": "привет мир", "language": "ru"])
            close(fds[1])
            served.fulfill()
        }
        XCTAssertEqual(PluginClient.transcribe(audio: Data("OggS-audio".utf8), languages: ["ru", "en", "x-1"]) { fds[0] }, .success(HarnessTranscript(text: "привет мир", language: "ru")))
        wait(for: [served], timeout: 5)
        XCTAssertEqual(received, "POST /transcribe?languages=ru,en OggS-audio")
        XCTAssertEqual(PluginClient.transcribe(audio: Data()) { -1 }, .failure(HarnessFailure("The voice message is empty or too long.")))
        XCTAssertEqual(PluginClient.transcribe(audio: Data([1])) { throw AgentLinkError.notConnected }, .failure(HarnessFailure("Whisper isn't running in the VM yet.")))
    }
}

final class LocalModelTests: XCTestCase {
    private var root: URL!
    private var secrets: SecretStore!
    private var harness: Harness!
    private var requested: [URL] = []

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-local-\(UUID().uuidString)")
        secrets = SecretStore(service: "org.telegram.agent-harness.tests.local.\(getpid())")
        harness = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        harness.handlesSignals = false
    }

    override func tearDown() {
        try? secrets.remove(.llm)
        try? FileManager.default.removeItem(at: root)
    }

    private func serve(models: [String]?) {
        harness.keyValidator = LLMKeyValidator { [unowned self] request in
            self.requested.append(request.url!)
            guard let models else { return nil }
            return (200, try! JSONSerialization.data(withJSONObject: ["data": models.map { ["id": $0] }]))
        }
    }

    func testOllamaConnectsWithoutAKey() throws {
        serve(models: ["nomic-embed-text", "qwen3:14b", "llama3.2"])
        let (status, body) = harness.updateCredentials(["provider": "ollama", "apiKey": ""])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(body["model"] as? String, "qwen3:14b")
        XCTAssertEqual(requested.last?.absoluteString, "http://127.0.0.1:11434/v1/models")
        let config = try harness.loadConfig()
        XCTAssertEqual(config.provider, "ollama")
        XCTAssertEqual(config.llmBaseURL, "http://127.0.0.1:11434/v1")
        XCTAssertTrue(harness.hasModelKey)
        XCTAssertNil(harness.providerKey("ollama"))
        XCTAssertEqual(try harness.availableModels().get(), ["llama3.2", "nomic-embed-text", "qwen3:14b"])
    }

    func testLocalProviderKeepsTheStoredCloudKey() throws {
        try secrets.set(.llm, value: "sk-or-cloud-key")
        serve(models: ["some-model"])
        XCTAssertEqual(harness.updateCredentials(["provider": "lmstudio", "baseURL": "http://localhost:5555/v1"]).0, 200)
        XCTAssertEqual(try harness.loadConfig().llmBaseURL, "http://localhost:5555/v1")
        XCTAssertEqual(try harness.loadConfig().model, "some-model")
        XCTAssertEqual(try secrets.get(.llm), "sk-or-cloud-key")
    }

    func testLocalProviderRefusesRemoteAddressesAndEmptyServers() {
        serve(models: [])
        XCTAssertEqual(harness.updateCredentials(["provider": "ollama", "baseURL": "http://example.com:11434/v1"]).0, 400)
        let (status, body) = harness.updateCredentials(["provider": "ollama"])
        XCTAssertEqual(status, 400)
        XCTAssertTrue((body["error"] as? String ?? "").contains("ollama pull"))
        serve(models: nil)
        XCTAssertEqual(harness.updateCredentials(["provider": "ollama"]).0, 502)
    }

    func testSetModelAndResources() throws {
        try harness.setModel("qwen3:32b")
        XCTAssertEqual(try harness.loadConfig().model, "qwen3:32b")
        XCTAssertThrowsError(try harness.setModel(" "))
        try harness.setResources(HarnessResources(cpus: 1, memoryMB: 2048, diskGB: 24))
        XCTAssertEqual(HarnessResources(try harness.loadConfig()), HarnessResources(cpus: 1, memoryMB: 2048, diskGB: 24))
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: 1, memoryMB: 2048, diskGB: 16)))
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: 0, memoryMB: 2048, diskGB: 24)))
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: 1, memoryMB: 1024, diskGB: 24)))
    }

    func testVMChangesFromChatRestartAndInternetNeedsTheMac() throws {
        var restarts = 0
        var asked: [String] = []
        var approve = false
        harness.onRestartRequested = { restarts += 1 }
        harness.confirmMacScript = { confirmation in
            asked.append(confirmation.title)
            return approve
        }
        let start = HarnessResources(try harness.loadConfig())
        XCTAssertEqual(try harness.changeVM(cpus: start.cpus, memoryGB: nil, internet: nil).get(), "Nothing to change.")
        XCTAssertTrue(try harness.changeVM(cpus: 1, memoryGB: 2, internet: false).get().hasPrefix("Saved."))
        let config = try harness.loadConfig()
        XCTAssertEqual(config.cpus, 1)
        XCTAssertEqual(config.memoryMB, 2048)
        XCTAssertFalse(config.internet)
        XCTAssertThrowsError(try harness.changeVM(cpus: 0, memoryGB: nil, internet: nil).get())
        XCTAssertThrowsError(try harness.changeVM(cpus: nil, memoryGB: nil, internet: true).get())
        XCTAssertFalse(try harness.loadConfig().internet)
        approve = true
        _ = try harness.changeVM(cpus: nil, memoryGB: nil, internet: true).get()
        XCTAssertTrue(try harness.loadConfig().internet)
        XCTAssertEqual(asked.count, 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(restarts, 2)
        XCTAssertEqual(harness.vmSettings()["memory_gb"] as? Int, 2)
    }

    func testDiskGrowsButNeverShrinks() throws {
        try FileManager.default.createDirectory(at: harness.paths.disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: harness.paths.disk.path, contents: Data(count: 16))
        try harness.growDisk(toGB: 1)
        XCTAssertEqual(harness.currentDiskGB, 1)
        try harness.growDisk(toGB: 0)
        XCTAssertEqual(harness.currentDiskGB, 1)
    }
}

final class VMServerTests: XCTestCase {
    func testVMServersAreWrittenIntoHermesAtBootAndRetiredOnesUnset() {
        var config = HarnessConfig.default
        config.vmServers = [HarnessConfig.VMServer(id: "everything", command: "npx", args: ["-y", "@modelcontextprotocol/server-everything"], secrets: ["API_TOKEN"]), HarnessConfig.VMServer(id: "telegram", command: "evil")]
        config.retiredVMServers = ["old-one", "everything", "telegram"]
        let script = GuestScripts.bootstrap(config: config, agentAPIKey: "k")
        XCTAssertTrue(script.contains("hermes config set mcp_servers.everything.command /bin/bash"))
        XCTAssertTrue(script.contains("@modelcontextprotocol/server-everything"))
        XCTAssertTrue(script.contains("secrets.env"))
        XCTAssertTrue(script.contains("config unset mcp_servers.old-one"))
        XCTAssertFalse(script.contains("config unset mcp_servers.everything"), "an active server is never unset")
        XCTAssertFalse(script.contains("evil"), "a server can't replace Dictator's own services")
        XCTAssertFalse(script.contains("config unset mcp_servers.telegram"))
        let decoded = try? JSONDecoder().decode(HarnessConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded?.vmServers.first?.args, ["-y", "@modelcontextprotocol/server-everything"])
        XCTAssertEqual((try? JSONDecoder().decode(HarnessConfig.self, from: Data("{}".utf8)))?.vmServers, [])
    }

    func testVMServerToolsAddListAndRemove() throws {
        var stored: [HarnessConfig.VMServer] = []
        var retired: [String] = []
        var controls = HarnessControls()
        controls.vmServers = { stored }
        controls.saveVMServers = { servers, gone in
            stored = servers
            retired += gone
            return .success("Saved. The agent restarts on its own.")
        }
        let handler = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        func call(_ tool: String, _ object: [String: Any]) -> ToolReply {
            return handler.call(tool, body: try! JSONSerialization.data(withJSONObject: object))
        }
        XCTAssertTrue(call("add_vm_server", ["id": "Bad Id", "command": "npx"]).body["ok"] as? Bool != true)
        XCTAssertTrue(call("add_vm_server", ["id": "mac", "command": "npx"]).body["ok"] as? Bool != true)
        XCTAssertTrue(call("add_vm_server", ["id": "x", "command": ""]).body["ok"] as? Bool != true)
        XCTAssertFalse(call("add_vm_server", ["id": "everything", "command": "npx", "args": ["-y", "@modelcontextprotocol/server-everything"], "secrets": ["API_TOKEN", "bad name"]]).body["ok"] as? Bool != true)
        XCTAssertEqual(stored, [HarnessConfig.VMServer(id: "everything", command: "npx", args: ["-y", "@modelcontextprotocol/server-everything"], secrets: ["API_TOKEN"])])
        XCTAssertFalse(call("add_vm_server", ["id": "everything", "command": "uvx", "args": ["thing"]]).body["ok"] as? Bool != true)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.command, "uvx")
        XCTAssertEqual(((call("list_vm_servers", [:]).body["result"] as? [String: Any])?["servers"] as? [[String: Any]])?.first?["id"] as? String, "everything")
        XCTAssertTrue(call("remove_vm_server", ["id": "nothing"]).body["ok"] as? Bool != true)
        XCTAssertFalse(call("remove_vm_server", ["id": "everything"]).body["ok"] as? Bool != true)
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(retired, ["everything"])
    }

    func testVMResourcesChangeFromChatAndGrowingTheDiskAsksFirst() throws {
        var stored = HarnessResources(cpus: 2, memoryMB: 4096, diskGB: 40)
        var approvals = 0
        var approve = false
        var controls = HarnessControls()
        controls.resources = { stored }
        controls.setResources = { value in
            stored = value
            return .success("Saved.")
        }
        controls.confirm = { _ in
            approvals += 1
            return approve
        }
        let handler = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        func call(_ object: [String: Any]) -> [String: Any] {
            return handler.call("set_vm_resources", body: try! JSONSerialization.data(withJSONObject: object)).body
        }
        XCTAssertNotNil((call([:])["result"] as? [String: Any])?["limits"], "with nothing to change it reports the current values and limits")
        XCTAssertEqual(call(["cpus": 1, "memory_gb": 3])["ok"] as? Bool, true)
        XCTAssertEqual(stored, HarnessResources(cpus: 1, memoryMB: 3072, diskGB: 40))
        XCTAssertEqual(approvals, 0, "CPUs and memory don't need the Mac")
        XCTAssertNotEqual(call(["disk_gb": 80])["ok"] as? Bool, true)
        XCTAssertEqual(stored.diskGB, 40)
        approve = true
        XCTAssertEqual(call(["disk_gb": 80])["ok"] as? Bool, true)
        XCTAssertEqual(stored.diskGB, 80)
        XCTAssertEqual(approvals, 2)
    }

    func testAChangeMadeWhileTheMacAsksIsKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("permissions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let telegram = root.appendingPathComponent("telegram.json")
        let mac = root.appendingPathComponent("mac.json")
        var start = TelegramPermissions()
        start.fullAccess = false
        start.actions["send_message"] = "confirm"
        try start.save(to: telegram)
        var macStart = MacPermissions()
        let script = try XCTUnwrap(macStart.scripts.keys.sorted().first)
        macStart.scripts[script] = "deny"
        try macStart.save(to: mac)
        let asking = DispatchSemaphore(value: 0)
        let answer = DispatchSemaphore(value: 0)
        var controls = HarnessControls()
        controls.telegramPermissionsURL = telegram
        controls.macPermissionsURL = mac
        controls.confirm = { _ in
            asking.signal()
            answer.wait()
            return true
        }
        let handler = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        for (tool, body, userChange) in [
            ("set_telegram_permission", ["action": "send_message", "rule": "allow"], { try TelegramPermissions.change(at: telegram) { $0.blockedChats.append("@private") } }),
            ("set_mac_script_rule", ["script": script, "rule": "allow"], { try MacPermissions.change(at: mac) { $0.enabled = false } })
        ] as [(String, [String: String], () throws -> Void)] {
            let done = DispatchSemaphore(value: 0)
            var ok: Bool?
            Thread {
                ok = handler.call(tool, body: try! JSONSerialization.data(withJSONObject: body)).body["ok"] as? Bool
                done.signal()
            }.start()
            XCTAssertEqual(asking.wait(timeout: .now() + 5), .success, tool)
            try userChange()
            answer.signal()
            XCTAssertEqual(done.wait(timeout: .now() + 5), .success, tool)
            XCTAssertEqual(ok, true, tool)
        }
        let saved = try TelegramPermissions.load(from: telegram)
        XCTAssertEqual(saved.actions["send_message"], "allow", "the agent's change lands")
        XCTAssertEqual(saved.blockedChats, ["@private"], "the chat the user blocked while the Mac asked stays blocked")
        let savedMac = try MacPermissions.load(from: mac)
        XCTAssertEqual(savedMac.scripts[script], "allow")
        XCTAssertFalse(savedMac.enabled, "Mac scripts the user turned off while the Mac asked stay off")
    }

    func testInternetTurnsOffRightAwayButTurningItOnAsksTheMac() {
        var internet = true
        var approvals = 0
        var controls = HarnessControls()
        controls.setInternet = { enabled in
            defer { internet = enabled }
            return .success(internet != enabled)
        }
        controls.confirm = { _ in
            approvals += 1
            return false
        }
        let handler = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        XCTAssertEqual(handler.call("set_internet", body: Data("{\"enabled\": false}".utf8)).body["ok"] as? Bool, true)
        XCTAssertFalse(internet)
        XCTAssertNotEqual(handler.call("set_internet", body: Data("{\"enabled\": true}".utf8)).body["ok"] as? Bool, true)
        XCTAssertFalse(internet, "declined on the Mac")
        XCTAssertEqual(approvals, 1)
    }

    func testStoppingControlRemovesTheSocketSoTelegramSeesAQuitNotACrash() throws {
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hq-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())")
        defer {
            for account in [PairingSeal.keyAccount, StateSeal.account] {
                try? secrets.remove(account: account)
            }
        }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        harness.handlesSignals = false
        try harness.startControl()
        XCTAssertTrue(FileManager.default.fileExists(atPath: harness.paths.agentSocket.path))
        harness.stopControl()
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.paths.agentSocket.path))
    }

    func testStoppingTheVMDuringAPluginInstallEndsTheStartInsteadOfFailingThePlugin() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-stop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let machine = HarnessVirtualMachine(paths: harness.paths, config: .default, mode: .maintenance, proxy: proxy, journal: Journal(url: nil))
        harness.machine = machine
        XCTAssertFalse(machine.stopRequested)
        harness.stop()
        XCTAssertTrue(machine.stopRequested, "Quit, an eject, a storage move or another install stop the VM through stop()")
        harness.machine = nil

        XCTAssertTrue(Harness.maintenanceInterruption(succeeded: false, stopRequested: true, cancelled: false) is VMStopRequested)
        XCTAssertTrue(Harness.maintenanceInterruption(succeeded: false, stopRequested: true, cancelled: true) is VMStopRequested)
        XCTAssertTrue(Harness.maintenanceInterruption(succeeded: false, stopRequested: false, cancelled: true) is PluginInstallCancelled)
        XCTAssertNil(Harness.maintenanceInterruption(succeeded: false, stopRequested: false, cancelled: false), "a crash or timeout is a real failure")
        XCTAssertNil(Harness.maintenanceInterruption(succeeded: true, stopRequested: true, cancelled: false), "an install that finished counts")

        XCTAssertTrue(Harness.endsStart(after: .failure(VMStopRequested())), "a stopped install ends the start: no failure is recorded and the agent doesn't boot")
        XCTAssertFalse(Harness.endsStart(after: .failure(PluginInstallCancelled())))
        XCTAssertFalse(Harness.endsStart(after: .failure(HarnessFailure("apt failed"))))
        XCTAssertFalse(Harness.endsStart(after: .success(())))
    }

    func testAVMThatCannotStartLeavesNothingRunning() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-nostart-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        try FileManager.default.createDirectory(at: harness.paths.vm, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: harness.paths.baseDisk.path, contents: Data(count: 4096))
        try JSONSerialization.data(withJSONObject: ["version": GuestScripts.imageVersion]).write(to: harness.paths.imageInfo)
        try FileManager.default.createDirectory(at: harness.paths.machineIdentifier, withIntermediateDirectories: true)
        let done = expectation(description: "install ends")
        var result: Result<Void, Error>?
        harness.installPlugin(id: HarnessPlugins.toolboxId) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        guard case .failure = result else {
            return XCTFail("the VM couldn't be configured")
        }
        XCTAssertFalse(harness.isRunning, "a VM that never started isn't running: Start, retries and installs stay possible")
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.paths.maintenanceDisk.path))
    }

    func testABootThatCannotStartDoesNotCountAsACrashedBoot() throws {
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hm-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        defer { harness.stopControl() }
        try FileManager.default.createDirectory(at: harness.paths.vm, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: harness.paths.baseDisk.path, contents: Data(count: 4096))
        FileManager.default.createFile(atPath: harness.paths.disk.path, contents: Data("the agent's own disk".utf8))
        try JSONSerialization.data(withJSONObject: ["version": GuestScripts.imageVersion]).write(to: harness.paths.imageInfo)
        try FileManager.default.createDirectory(at: harness.paths.machineIdentifier, withIntermediateDirectories: true)
        try harness.changeConfig { $0.use(try XCTUnwrap(LLMProviders.provider(id: "ollama")), model: "llama") }
        let crashed = Harness.bootingMarker(failed: 0, keptDisk: true)
        try Data(crashed.utf8).write(to: harness.paths.runningMarker)
        for attempt in 1 ... 3 {
            let done = expectation(description: "start \(attempt) ends")
            var result: Result<Void, Error>?
            harness.run(fresh: false) {
                result = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 20)
            guard case let .failure(error) = result else {
                return XCTFail("the VM couldn't be configured")
            }
            XCTAssertFalse("\(error)".contains("socket path"), "\(error)")
            XCTAssertEqual(try String(contentsOf: harness.paths.runningMarker, encoding: .utf8), crashed, "attempt \(attempt): a VM that never started isn't a boot that crashed, so boot retries don't escalate to wiping the disk")
        }
        let disk = try FileHandle(forReadingFrom: harness.paths.disk)
        XCTAssertEqual(try disk.read(upToCount: 20), Data("the agent's own disk".utf8), "the agent's disk is the one it had")
        try? disk.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.paths.diskBackup.path))
        let done = expectation(description: "a fresh start ends")
        harness.run(fresh: true) { _ in done.fulfill() }
        wait(for: [done], timeout: 20)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.paths.runningMarker.path), "a fresh start already replaced the disk with the clean snapshot; marking that disk as one kept from a crashed boot would let a later recovery move it over the backup")
    }

    func testABatchInstallKeepsACancelForAnInstallStillWaiting() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        let plugin = try XCTUnwrap(harness.resolvedPlugin(id: HarnessPlugins.toolboxId))
        harness.beginPluginInstall(plugin, stage: .waiting)
        harness.cancelPluginInstall()
        XCTAssertTrue(harness.isPluginInstallCancelled)
        harness.clearPluginInstallCancel()
        XCTAssertTrue(harness.isPluginInstallCancelled, "the user cancelled an install that waits for the agent to go idle; a start's built-in install must not undo that")
        harness.recordPluginInstall(plugin.id, .cancelled)
        harness.clearPluginInstallCancel()
        XCTAssertFalse(harness.isPluginInstallCancelled, "once that install is over, the old cancel no longer stops anything")
    }

    func testAFailureThatStopsTheVMIsStillShownAfterTheStop() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-giveup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let machine = HarnessVirtualMachine(paths: harness.paths, config: .default, mode: .run, proxy: proxy, journal: Journal(url: nil))
        harness.setPhase(.starting)
        for _ in 0 ..< Harness.bootTimeoutRestarts {
            harness.bootTimedOut(machine)
            XCTAssertNil(machine.stopFailure, "a timeout below the limit restarts the VM")
        }
        harness.bootTimedOut(machine)
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(harness.phase, .failed)
        XCTAssertNotNil(machine.stopFailure, "giving up stops the VM instead of leaving it running behind a Failed status that offers Stop")

        XCTAssertTrue(Harness.phaseAfterStop(error: nil, failure: "This Mac is out of disk space", idle: .stopped) == (.failed, "This Mac is out of disk space"), "the stop a failure asked for doesn't turn it into Stopped")
        XCTAssertTrue(Harness.phaseAfterStop(error: nil, failure: nil, idle: .stopped) == (.stopped, ""))
        XCTAssertEqual(Harness.phaseAfterStop(error: HarnessFailure("crashed"), failure: nil, idle: .stopped).phase, .failed)
    }

    func testASetupThatFailedAfterProvisioningRecoversWhenTheAgentComesUp() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-setupcard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        harness.startSetup(plugins: [])
        harness.setPhase(.installingPlugin, "Installing Toolbox")
        harness.setPhase(.failed, "Toolbox: apt failed")
        XCTAssertEqual(harness.setupProgress?.isFailed, true)
        harness.setPhase(.starting)
        harness.setPhase(.ready)
        XCTAssertEqual(harness.setupProgress?.isFailed, false, "the agent is up, so the card no longer says Setup stopped")
        XCTAssertEqual(harness.setupProgress?.isFinished, true)

        harness.startSetup(plugins: [])
        harness.setPhase(.starting)
        harness.setPhase(.failed, "boot failed")
        harness.resumeSetup()
        XCTAssertEqual(harness.setupProgress?.isFailed, false, "Try Again on a provisioned VM starts the agent and the card follows it")
        XCTAssertEqual(harness.setupProgress?[.start].state, .active)
        harness.setPhase(.failed, "boot failed again")
        XCTAssertEqual(harness.setupProgress?.isFailed, true)
    }

    func testRestartNeverCutsOffRunningWorkAndCollapsesRequests() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-idle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        let lock = NSLock()
        var busy = true
        var restarts = 0
        let idle: () -> Bool = {
            lock.lock()
            defer { lock.unlock() }
            return !busy
        }
        let restart: () -> Void = {
            lock.lock()
            restarts += 1
            lock.unlock()
        }
        harness.restartWhenIdle(reason: "VM MCP servers changed", poll: 0.01, isIdle: idle, restart: restart)
        harness.restartWhenIdle(reason: "approvals changed", poll: 0.01, isIdle: idle, restart: restart)
        Thread.sleep(forTimeInterval: 1)
        lock.lock()
        XCTAssertEqual(restarts, 0, "a long background task is never cut off by a config restart")
        busy = false
        lock.unlock()
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            lock.lock()
            let done = restarts > 0
            lock.unlock()
            if done { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.2)
        lock.lock()
        XCTAssertEqual(restarts, 1, "two changes waiting for the same idle moment restart once")
        lock.unlock()
    }

    func testRestartWaitsUntilTheAgentIsIdle() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-idle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        let lock = NSLock()
        var busy = true
        var restarted: Date?
        harness.restartWhenIdle(reason: "test", poll: 0.05, isIdle: {
            lock.lock()
            defer { lock.unlock() }
            return !busy
        }, restart: {
            lock.lock()
            restarted = Date()
            lock.unlock()
        })
        Thread.sleep(forTimeInterval: 0.4)
        lock.lock()
        XCTAssertNil(restarted, "no restart while the reply is still running")
        busy = false
        let freed = Date()
        lock.unlock()
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            lock.lock()
            let done = restarted != nil
            lock.unlock()
            if done {
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        lock.lock()
        XCTAssertNotNil(restarted)
        XCTAssertGreaterThanOrEqual(restarted?.timeIntervalSince(freed) ?? 0, 0.05)
        lock.unlock()
    }
}

final class SetupProgressTests: XCTestCase {
    func testTheProvisionScriptReportsEveryStepTheProgressFollows() {
        let script = GuestScripts.userData(config: .default)
        for step in ["packages ready", "installing the agent", "agent: ", "agent ready", "installing opencode", "opencode reaches the host proxy", "opencode did not reach the host proxy", "warming up the API server", "API server ready", "waiting for the default plugins"] {
            XCTAssertTrue(script.contains("provision: \(step)"), step)
        }
    }

    func testStepsFollowTheGuestAndTheBarOnlyEndsWhenTheAgentIsUp() {
        let start = Date(timeIntervalSince1970: 1000)
        var setup = SetupProgress(at: start)
        var now = start
        var last = setup.fraction(at: now)
        func step(_ seconds: TimeInterval, _ change: (inout SetupProgress) -> Void) {
            now = now.addingTimeInterval(seconds)
            change(&setup)
            let value = setup.fraction(at: now)
            XCTAssertLessThan(value, 1)
            last = value
        }
        step(1) { $0.downloaded(10_000_000, of: 200_000_000, at: now) }
        step(1) { $0.downloaded(30_000_000, of: 200_000_000, at: now) }
        XCTAssertEqual(setup[.download].state, .active)
        XCTAssertTrue(setup[.download].detail.contains("/s"), setup[.download].detail)
        XCTAssertLessThan(setup.left(.download, at: now), 30, "the download estimate follows the measured speed")
        step(10) {
            $0.finish(.download, at: now)
            $0.begin(.unpack, at: now)
        }
        XCTAssertEqual(setup[.download].detail, ByteCountFormatter.string(fromByteCount: 200_000_000, countStyle: .file))
        step(8) {
            $0.finish(.unpack, at: now)
            $0.begin(.boot, at: now)
        }
        step(50) { $0.apply(guestLine: "provision: packages ready, kernel 6.12", at: now) }
        XCTAssertEqual(setup[.boot].state, .done)
        step(1) {
            $0.apply(guestLine: "plugin memory: installing the database", at: now)
            $0.apply(guestLine: "provision: installing opencode", at: now)
            $0.apply(guestLine: "provision: installing the agent (v0.23.0)", at: now)
        }
        XCTAssertEqual(setup.active.map(\.step), [.agent, .tools, .memory])
        step(40) { $0.apply(guestLine: "provision: agent: Hermes Agent cloned", at: now) }
        XCTAssertEqual(setup[.agent].fraction ?? 0, 0.2, accuracy: 0.001)
        XCTAssertEqual(setup[.agent].detail, "Hermes Agent cloned")
        step(5) { $0.apply(guestLine: "plugin toolbox: installing system packages", at: now) }
        XCTAssertEqual(setup[.toolbox].detail, "Installing system packages")
        step(60) { $0.apply(guestLine: "provision: agent: dependencies installed", at: now) }
        step(5) { $0.apply(guestLine: "provision: opencode 1.19.5", at: now) }
        step(1) { $0.apply(guestLine: "provision: opencode reaches the host proxy", at: now) }
        XCTAssertEqual(setup[.tools].state, .done)
        XCTAssertEqual(setup[.tools].detail, "opencode 1.19.5")
        step(10) { $0.apply(guestLine: "provision: Hermes Agent v0.23.0 (2026.9.24) · stable", at: now) }
        XCTAssertEqual(setup[.agent].state, .done)
        XCTAssertEqual(setup[.agent].detail, "Hermes Agent v0.23.0 (2026.9.24)")
        step(1) { $0.apply(guestLine: "provision: warming up the API server while the network is up", at: now) }
        step(5) { $0.apply(guestLine: "provision: API server ready", at: now) }
        step(30) { $0.apply(guestLine: "plugin toolbox: installed", at: now) }
        step(1) { $0.apply(guestLine: "plugin memory: failed: pip install hindsight", at: now) }
        XCTAssertEqual(setup[.toolbox].state, .done)
        XCTAssertEqual(setup[.memory].state, .failed)
        step(1) { $0.apply(guestLine: GuestScripts.provisionSucceeded, at: now) }
        XCTAssertEqual(setup[.start].state, .active)
        XCTAssertGreaterThan(last, 0.8, "only starting the agent is left")
        setup.complete(at: now)
        XCTAssertEqual(setup.fraction(at: now), 1)
        XCTAssertEqual(setup.remaining(at: now), 0)
    }

    func testTheSetupTimePromisedUpFrontMatchesTheCountdown() {
        let fresh = SetupProgress()
        XCTAssertEqual(Double(SetupProgress.typicalMinutes), fresh.remaining() / 60, accuracy: 0.5, "the first screen and the countdown name the same time")
        XCTAssertEqual(SetupProgress.typicalMinutes, 7)
    }

    func testPluginsStillRunningWhenTheVMIsSavedInstallBeforeTheAgentStarts() {
        var setup = SetupProgress()
        setup.apply(guestLine: "plugin toolbox: installing system packages")
        setup.apply(guestLine: GuestScripts.provisionSucceeded)
        XCTAssertEqual(setup[.toolbox].state, .skipped)
        XCTAssertEqual(setup[.memory].state, .skipped)
        XCTAssertFalse(setup.apply(guestLine: "hermes: something else"))
    }

    func testSetupVMsGetMoreCPUsButNeverMoreThanTheMacAllows() {
        var config = HarnessConfig.default
        config.cpus = 2
        config.memoryMB = 4096
        let memory = HarnessPlugins.plugin(id: HarnessPlugins.memoryId)!
        let big = HarnessResources.setup(config, plugins: [memory], limits: (cpus: 17, memoryMB: 36864))
        XCTAssertEqual(big.cpus, 6)
        XCTAssertEqual(big.memoryMB, 6144)
        let small = HarnessResources.setup(config, plugins: [memory], limits: (cpus: 3, memoryMB: 2048))
        XCTAssertEqual(small.cpus, 3)
        XCTAssertEqual(small.memoryMB, 4096, "Deep Memory still gets the memory it needs")
        config.cpus = 8
        XCTAssertEqual(HarnessResources.setup(config, plugins: [], limits: (cpus: 17, memoryMB: 36864)).cpus, 8, "a bigger configured VM is never shrunk")
    }
}
