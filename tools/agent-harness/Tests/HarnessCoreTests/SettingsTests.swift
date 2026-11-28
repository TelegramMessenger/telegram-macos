import XCTest
@testable import HarnessCore

final class SettingsTests: XCTestCase {
    private var root: URL!
    private var harness: Harness!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        let paths = HarnessPaths(root: root)
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.settings.\(getpid())"))
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
    }

    override func tearDownWithError() throws {
        try? harness?.secrets.remove(account: Harness.keyAccount("openai"))
        harness = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testTheDailyLimitAcceptsUnlimitedOrASensibleNumber() throws {
        try harness.setDailyLimit(0)
        XCTAssertEqual(try harness.loadConfig().dailyRequestLimit, 0)
        try harness.setDailyLimit(500)
        XCTAssertEqual(try harness.loadConfig().dailyRequestLimit, 500)
        XCTAssertThrowsError(try harness.setDailyLimit(5))
        XCTAssertThrowsError(try harness.setDailyLimit(-1))
        XCTAssertEqual(try harness.loadConfig().dailyRequestLimit, 500, "a refused value changes nothing")
    }

    func testVMResourcesStayWithinTheMacAndTheDiskOnlyGrows() throws {
        let limits = HarnessResources.limits
        let config = try harness.loadConfig()
        try harness.setResources(HarnessResources(cpus: 1, memoryMB: 2048, diskGB: config.diskGB + 8))
        XCTAssertEqual(try harness.loadConfig().cpus, 1)
        XCTAssertEqual(try harness.loadConfig().diskGB, config.diskGB + 8)
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: limits.cpus + 1, memoryMB: 2048, diskGB: config.diskGB + 8)))
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: 1, memoryMB: 1024, diskGB: config.diskGB + 8)), "less than 2 GB of memory")
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: 1, memoryMB: 2048, diskGB: config.diskGB)), "the disk can't shrink")
        XCTAssertThrowsError(try harness.setResources(HarnessResources(cpus: 1, memoryMB: 2048, diskGB: 513)))
    }

    func testLockdownKeepsTheVMOfflineAndCommandsAsking() throws {
        _ = try harness.setInternet(false)
        _ = try harness.setAutoApprove(false)
        XCTAssertTrue(try harness.setInternet(true))
        XCTAssertFalse(try harness.setInternet(true), "no change, nothing to restart")
        XCTAssertTrue(try harness.setInternet(false))
        var config = try harness.loadConfig()
        config.lockdown = true
        try config.save(to: harness.paths.config)
        XCTAssertThrowsError(try harness.setInternet(true))
        XCTAssertThrowsError(try harness.setAutoApprove(true))
        XCTAssertFalse(try harness.loadConfig().internet)
        XCTAssertFalse(try harness.loadConfig().autoApprove)
        XCTAssertNoThrow(try harness.setInternet(false), "turning things off always works")
    }

    func testLockdownTurnedOnWhileAKeyIsCheckedStaysOn() throws {
        let checking = DispatchSemaphore(value: 0)
        let answer = DispatchSemaphore(value: 0)
        harness.keyValidator = LLMKeyValidator(fetch: { _ in
            checking.signal()
            answer.wait()
            return (200, Data(#"{"data":[{"id":"gpt-5.5"}]}"#.utf8))
        })
        XCTAssertTrue(try harness.loadConfig().internet)
        let harness = harness!
        let done = DispatchSemaphore(value: 0)
        var status = 0
        Thread {
            status = harness.updateCredentials(["provider": "openai", "apiKey": "sk-test-0123456789"]).0
            done.signal()
        }.start()
        XCTAssertEqual(checking.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(try harness.setLockdown(true, source: "test").get(), true)
        answer.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(status, 200)
        let config = try harness.loadConfig()
        XCTAssertEqual(config.provider, "openai", "the new key is used")
        XCTAssertTrue(config.lockdown, "Lockdown turned on during the key check stays on")
        XCTAssertFalse(config.internet, "and the VM stays offline")
        XCTAssertEqual(config.lockdownRestore?.internet, true, "turning Lockdown off later brings the internet back")
    }

    func testLockdownThatCouldNotBeSavedIsNotEnforcedOrLiftedInMemory() throws {
        XCTAssertFalse(harness.isLockdown)
        let folder = harness.paths.config.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        guard case .failure = harness.setLockdown(true, source: "test") else {
            return XCTFail("the settings folder is read-only")
        }
        XCTAssertFalse(harness.isLockdown, "the tools follow the saved setting, not one that never reached the disk")
        XCTAssertFalse(try harness.loadConfig().lockdown)
    }

    func testReviewPrioritySpeedAndApprovals() throws {
        try harness.setReviewReports(false)
        XCTAssertFalse(try harness.loadConfig().reviewReports)
        XCTAssertThrowsError(try harness.setPriority(true), "priority speed is only for the ChatGPT plan")
        var config = try harness.loadConfig()
        config.use(LLMProviders.provider(id: "chatgpt")!, model: "gpt-6.1-sol")
        try config.save(to: harness.paths.config)
        XCTAssertTrue(try harness.setPriority(true))
        XCTAssertEqual(try harness.loadConfig().serviceTier, "priority")
        XCTAssertFalse(try harness.setPriority(false))
        XCTAssertEqual(try harness.loadConfig().serviceTier, "")
        try harness.setSpeed(auto: false, fastModel: "  gpt-mini  ")
        XCTAssertFalse(try harness.loadConfig().autoSpeed)
        XCTAssertEqual(try harness.loadConfig().fastModel, "gpt-mini")
        _ = try harness.setAutoApprove(false)
        harness.confirmMacScript = { _ in false }
        guard case .failure = harness.changeApprovals(autoApprove: true) else {
            return XCTFail("a chat can't turn off approvals without the user saying yes on the Mac")
        }
        XCTAssertFalse(try harness.loadConfig().autoApprove)
        guard case let .success(message) = harness.changeApprovals(autoApprove: false) else {
            return XCTFail("asking for what is already set just says so")
        }
        XCTAssertTrue(message.contains("already"))
    }

    func testAChatCommandChangingTheVMIsCheckedAndCantCrashIt() throws {
        _ = try harness.setInternet(false)
        harness.confirmMacScript = { _ in false }
        guard case .failure = harness.changeVM(cpus: nil, memoryGB: nil, internet: true) else {
            return XCTFail("turning the VM's internet back on needs a yes on the Mac")
        }
        guard case .failure = harness.changeVM(cpus: nil, memoryGB: Int.max, internet: nil) else {
            return XCTFail("an absurd memory size is refused, not multiplied into a crash")
        }
        guard case let .success(nothing) = harness.changeVM(cpus: nil, memoryGB: nil, internet: false) else {
            return XCTFail("no change is fine")
        }
        XCTAssertEqual(nothing, "Nothing to change.")
        guard case .success = harness.changeVM(cpus: 1, memoryGB: 2, internet: nil) else {
            return XCTFail("a valid change is saved")
        }
        XCTAssertEqual(try harness.loadConfig().cpus, 1)
        XCTAssertEqual(harness.vmSettings()["memory_gb"] as? Int, 2)
    }
}

final class ChatGPTConnectTests: XCTestCase {
    func testSigningOutOfTheModelWhileTheAgentRunsStopsItInsteadOfStartingForever() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chatgpt-signout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.chatgpt-signout.\(getpid())"))
        harness.handlesSignals = false
        let credentials = ChatGPTCredentials(clientId: "oaiapp_1", hostId: "urn:uuid:host", email: "a@b.c", accessToken: "plan-access", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600), scopes: ["openid", ChatGPTAccount.planScope])
        harness.chatGPT = ChatGPTAccount(store: MemoryChatGPTStore(credentials), fetch: { _ in nil })
        try harness.changeConfig { $0.provider = "chatgpt" }
        XCTAssertTrue(harness.hasModelKey)
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let machine = HarnessVirtualMachine(paths: harness.paths, config: .default, mode: .run, proxy: proxy, journal: Journal(url: nil))
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: { throw HarnessError.invalidArgument("no VM") })
        harness.machine = machine
        harness.stateLock.lock()
        harness.currentLink = link
        harness.stateLock.unlock()
        _ = harness.signOutChatGPT()
        XCTAssertNotEqual(harness.phase, .starting, "nothing would ever finish this start: the controller doesn't start without a model")
        XCTAssertTrue(machine.stopRequested, "the agent can't answer without a model, so its VM stops; its tasks resume after the next sign-in")
        harness.machine = nil
    }

    func testAnEndedSignInIsReportedSoTheAppsAskToSignInAgainInsteadOfChoosingAModel() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chatgpt-ended-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.chatgpt-ended.\(getpid())"))
        harness.handlesSignals = false
        harness.chatGPT = ChatGPTAccount(store: MemoryChatGPTStore(nil), fetch: { _ in nil })
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, false, "no sign-in provider is chosen: there is still a model to choose")
        try harness.changeConfig { $0.provider = "chatgpt" }
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, true, "ChatGPT is only ever chosen after a sign-in, so one that can't be read any more is asked for again, not a model")
        let credentials = ChatGPTCredentials(clientId: "oaiapp_1", hostId: "urn:uuid:host", email: "a@b.c", accessToken: "plan-access", refreshToken: "r", expiresAt: Date().addingTimeInterval(-10), scopes: ["openid", ChatGPTAccount.planScope])
        harness.chatGPT = harness.watching(ChatGPTAccount(store: MemoryChatGPTStore(credentials), fetch: { _ in (400, Data("{\"error\":\"refresh_token_reused\"}".utf8)) }))
        XCTAssertEqual(harness.statusJSON()["hasKey"] as? Bool, true)
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, false)
        let told = expectation(description: "the app is told")
        harness.onCredentialsChanged = { told.fulfill() }
        _ = harness.chatGPT.accessToken()
        wait(for: [told], timeout: 5)
        harness.onCredentialsChanged = nil
        XCTAssertEqual(harness.statusJSON()["hasKey"] as? Bool, false)
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, true)
        let account = harness.modelAccounts().first { $0.provider.id == "chatgpt" }
        XCTAssertEqual(account?.active, true)
        XCTAssertEqual(account?.connected, false, "the Model page must not call this account in use")
        XCTAssertEqual(account?.detail, "a@b.c")
        try harness.changeConfig { $0.provider = "openrouter" }
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, false, "another provider is in use now")
        try harness.changeConfig { $0.provider = "chatgpt" }
        harness.chatGPT = harness.watching(ChatGPTAccount(store: MemoryChatGPTStore(credentials), fetch: { _ in nil }))
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, false)
        _ = harness.signOutChatGPT()
        XCTAssertEqual(harness.statusJSON()["signInEnded"] as? Bool, true, "signed out on purpose while ChatGPT is still the chosen provider: the way back is the same sign-in")
    }

    func testConnectingAndSigningOutOfTheChatGPTPlan() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chatgpt-connect-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.chatgpt-connect.\(getpid())"))
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        let credentials = ChatGPTCredentials(clientId: "oaiapp_1", hostId: "urn:uuid:host", email: "a@b.c", accessToken: "plan-access", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600), scopes: ["openid", ChatGPTAccount.planScope])
        harness.chatGPT = ChatGPTAccount(store: MemoryChatGPTStore(credentials), fetch: { _ in nil })
        harness.keyValidator = LLMKeyValidator(fetch: { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer plan-access")
            return (200, Data(#"{"models":[{"slug":"gpt-6.1-sol","visibility":"list"},{"slug":"hidden","visibility":"hide"}]}"#.utf8))
        })
        XCTAssertTrue(harness.chatGPTSummary.contains("Signed in to ChatGPT as a@b.c"))
        let (status, body) = harness.connectChatGPT(pairing: true)
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(body["model"] as? String, "gpt-6.1-sol")
        let config = try harness.loadConfig()
        XCTAssertEqual(config.provider, "chatgpt")
        XCTAssertTrue(config.paired)
        XCTAssertTrue(harness.chatGPTSummary.contains("The agent uses your ChatGPT plan"))
        XCTAssertTrue(harness.signOutChatGPT().contains("Pick another provider"))
        XCTAssertFalse(harness.chatGPT.isSignedIn)
        XCTAssertEqual(harness.chatGPTSummary, "Not signed in to ChatGPT.")
    }
}
