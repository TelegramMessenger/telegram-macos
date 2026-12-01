import XCTest
@testable import HarnessCore

final class SetupReportTests: XCTestCase {
    private func ready() -> SetupSnapshot {
        var snapshot = SetupSnapshot()
        snapshot.version = "1234"
        snapshot.phase = .ready
        snapshot.provisioned = true
        snapshot.telegramConnected = true
        snapshot.paired = true
        snapshot.provider = "anthropic"
        snapshot.providerTitle = "Claude (Anthropic)"
        snapshot.model = "claude-sonnet-5-5"
        snapshot.hasModelKey = true
        snapshot.agentReady = true
        return snapshot
    }

    private func state(_ snapshot: SetupSnapshot, _ id: String) -> SetupReport.State? {
        return SetupReport.build(snapshot).step(id)?.state
    }

    func testAFreshInstallStartsWithTheComputerAndAsksTheUserForAModel() {
        let report = SetupReport.build(SetupSnapshot())
        XCTAssertFalse(report.ready)
        XCTAssertEqual(report.step("vm")?.state, .needsAction)
        XCTAssertEqual(report.step("vm")?.nextAction, SetupReport.NextAction(.setupCommand, "dictator setup provision"))
        XCTAssertEqual(report.step("model")?.state, .needsHuman)
        XCTAssertTrue(report.step("model")?.needsHuman == true)
        XCTAssertNotNil(report.step("model")?.docs)
        XCTAssertEqual(report.step("pairing")?.state, .needsAction)
        XCTAssertEqual(report.step("pairing")?.nextAction?.value, "dictator setup connect")
        XCTAssertEqual(report.step("agent")?.state, .blocked)
        XCTAssertEqual(report.step("network")?.state, .notApplicable)
        XCTAssertEqual(report.step("telegram_app")?.state, .needsHuman)
        XCTAssertEqual(report.next?.id, "telegram_app")
        let json = report.json
        XCTAssertEqual(json["version"] as? Int, SetupReport.version)
        XCTAssertEqual(json["ready"] as? Bool, false)
        let steps = json["steps"] as? [[String: Any]] ?? []
        XCTAssertTrue(steps.allSatisfy { $0["id"] is String && $0["state"] is String && $0["needsHuman"] is Bool && $0["detail"] is String })
    }

    func testProvisioningReportsProgressAndAskToWait() {
        var snapshot = SetupSnapshot()
        snapshot.phase = .provisioning
        snapshot.setupStep = "Install the agent"
        snapshot.setupFraction = 0.42
        let step = SetupReport.build(snapshot).step("vm")
        XCTAssertEqual(step?.state, .inProgress)
        XCTAssertEqual(step?.progress, 0.42)
        XCTAssertEqual(step?.detail, "Install the agent")
        XCTAssertEqual(step?.nextAction?.kind, .wait)
        XCTAssertEqual(state(snapshot, "agent"), .blocked)
        XCTAssertEqual(state(snapshot, "network"), .done)
    }

    func testAFailedNetworkCheckFailsSetupAndNeedsTheUser() {
        var snapshot = SetupSnapshot()
        snapshot.phase = .failed
        snapshot.phaseDetail = "provisioning failed"
        snapshot.setupFailure = "The VM couldn't reach deb.debian.org"
        snapshot.networkProblem = "The VM couldn't reach deb.debian.org: a VPN may block it."
        let report = SetupReport.build(snapshot)
        XCTAssertEqual(report.step("network")?.state, .failed)
        XCTAssertTrue(report.step("network")?.needsHuman == true)
        XCTAssertEqual(report.step("network")?.detail, snapshot.networkProblem)
        XCTAssertEqual(report.step("vm")?.state, .failed)
        XCTAssertEqual(report.step("vm")?.detail, "The VM couldn't reach deb.debian.org")
        XCTAssertTrue(report.step("vm")?.needsHuman == true)
        XCTAssertEqual(report.step("vm")?.nextAction?.value, "dictator setup provision")
    }

    func testTelegramBuildProblemsNeedTheUserAndBlockPairing() {
        for problem in [SetupSnapshot.TelegramProblem.notInstalled, .wrongBuildRunning("Telegram 11.2"), .refused("Telegram 283000")] {
            var snapshot = SetupSnapshot()
            snapshot.telegramProblem = problem
            let report = SetupReport.build(snapshot)
            XCTAssertEqual(report.step("telegram_app")?.state, .needsHuman, "\(problem)")
            XCTAssertNotNil(report.step("telegram_app")?.humanAction)
            XCTAssertEqual(report.step("pairing")?.state, .blocked, "\(problem)")
        }
    }

    func testPairingStates() {
        var snapshot = ready()
        snapshot.paired = false
        snapshot.agentReady = false
        XCTAssertEqual(state(snapshot, "pairing"), .needsAction)
        snapshot.pairingDeclined = true
        XCTAssertTrue(SetupReport.build(snapshot).step("pairing")?.detail.contains("declined") == true)
        snapshot.pairingRequested = true
        let requested = SetupReport.build(snapshot).step("pairing")
        XCTAssertEqual(requested?.state, .needsHuman)
        XCTAssertTrue(requested?.humanAction?.contains("Allow") == true)
        snapshot.paired = true
        XCTAssertEqual(state(snapshot, "pairing"), .done)
    }

    func testModelStates() {
        var snapshot = ready()
        snapshot.hasModelKey = false
        snapshot.agentReady = false
        snapshot.phase = .stopped
        XCTAssertEqual(state(snapshot, "model"), .needsHuman)
        XCTAssertEqual(state(snapshot, "agent"), .blocked)
        snapshot.chatGPTSignInWaiting = true
        let signIn = SetupReport.build(snapshot).step("model")
        XCTAssertEqual(signIn?.state, .needsHuman)
        XCTAssertEqual(signIn?.nextAction?.kind, .wait, "the sign-in link never goes to the setup caller")
        snapshot.chatGPTSignInWaiting = false
        snapshot.signInEnded = true
        XCTAssertEqual(SetupReport.build(snapshot).step("model")?.nextAction?.value, "dictator setup chatgpt")
        snapshot.hasModelKey = true
        snapshot.modelProblem = "Ollama isn't running"
        XCTAssertEqual(state(snapshot, "model"), .failed)
        XCTAssertEqual(state(snapshot, "agent"), .needsAction)
    }

    func testEverythingDoneIsReady() {
        let report = SetupReport.build(ready())
        XCTAssertTrue(report.ready)
        XCTAssertNil(report.steps.first { $0.required && $0.state != .done })
        XCTAssertTrue(report.text.contains("ready"))
        XCTAssertEqual(report.step("lockdown")?.state, .notApplicable)
    }

    func testMissingMacPermissionsAndOptionalStepsDoNotBlockReadiness() {
        var snapshot = ready()
        snapshot.permissions = [
            SetupSnapshot.MacPermission("accessibility", "Accessibility", .denied, purpose: "p"),
            SetupSnapshot.MacPermission("microphone", "Microphone", .notDetermined, purpose: "p"),
            SetupSnapshot.MacPermission("speech", "Speech Recognition", .granted, purpose: "p")
        ]
        snapshot.dictationReady = false
        snapshot.dictationDetail = "Dictation needs microphone access"
        snapshot.opensAtLogin = false
        snapshot.lockdown = true
        snapshot.incidents = ["The agent stopped"]
        snapshot.appUpdateReady = "2.1"
        let report = SetupReport.build(snapshot)
        XCTAssertTrue(report.ready)
        XCTAssertEqual(report.step("permission_accessibility")?.state, .needsHuman)
        XCTAssertEqual(report.step("permission_accessibility")?.nextAction, SetupReport.NextAction(.openSettings, "accessibility"))
        XCTAssertEqual(report.step("permission_microphone")?.state, .needsHuman)
        XCTAssertEqual(report.step("permission_speech")?.state, .done)
        XCTAssertEqual(report.step("dictation")?.state, .needsHuman)
        XCTAssertEqual(report.step("login_item")?.nextAction?.value, "dictator setup preferences --launch-at-login on")
        XCTAssertEqual(report.step("lockdown")?.state, .needsHuman)
        XCTAssertNil(report.step("lockdown")?.nextAction, "setup never offers to turn Lockdown off")
        XCTAssertEqual(report.step("incidents")?.state, .needsHuman)
        XCTAssertEqual(report.step("app_updates")?.state, .needsHuman)
        XCTAssertEqual(report.next?.id, "lockdown")
    }
}

final class SetupScopeTests: XCTestCase {
    static let refusedForSetup: [(String, String)] = [
        ("POST", "/v1/message"),
        ("POST", "/v1/telegram/send_message"),
        ("POST", "/v1/telegram/read_messages"),
        ("GET", "/v1/actions/next"),
        ("POST", "/v1/actions/result"),
        ("POST", "/v1/lockdown"),
        ("POST", "/v1/pair"),
        ("POST", "/v1/credentials"),
        ("POST", "/v1/disconnect"),
        ("POST", "/v1/permissions/apply"),
        ("POST", "/v1/plugins/install"),
        ("POST", "/v1/command"),
        ("GET", "/v1/permissions"),
        ("GET", "/v1/secrets"),
        ("POST", "/v1/setup/lockdown"),
        ("GET", "/v1/setup/provider"),
        ("DUCK", "/v1/duck")
    ]

    func testTheSetupScopeOnlyReachesSetupRoutes() {
        for route in ClientRoutePolicy.setupRoutes {
            let parts = route.split(separator: " ").map(String.init)
            XCTAssertTrue(ClientRoutePolicy.allows(method: parts[0], path: parts[1], scope: .setup), route)
            XCTAssertTrue(ClientRoutePolicy.allows(method: parts[0], path: parts[1], scope: .full), route)
        }
        for (method, path) in SetupScopeTests.refusedForSetup {
            XCTAssertFalse(ClientRoutePolicy.allows(method: method, path: path, scope: .setup), "\(method) \(path)")
            XCTAssertNotNil(ClientPeer.refusal(scope: .setup, verdict: .setup, method: method, path: path), "\(method) \(path)")
        }
        XCTAssertFalse(ClientRoutePolicy.allows(method: "GET", path: "/v1/setup", scope: .none))
        XCTAssertTrue(ClientRoutePolicy.allows(method: "GET", path: "/v1/status", scope: .none))
        XCTAssertEqual(Set(SetupAction.allCases.map { "POST " + $0.path }).union(["GET /v1/status", "GET /v1/setup"]), ClientRoutePolicy.setupRoutes)
    }

    func testOnlyTheSignedSetupToolGetsTheSetupScope() {
        let hardened = ClientPeerSigning(flags: SecCodeSignatureFlags.runtime.rawValue, debuggable: false)
        XCTAssertEqual(ClientPeer.verdict(signed: false, current: false, released: true, signing: hardened, setupTool: true), .setup)
        XCTAssertEqual(ClientPeer.verdict(signed: false, current: false, released: true, signing: ClientPeerSigning(flags: 0, debuggable: false), setupTool: true), .unhardened)
        XCTAssertEqual(ClientPeer.verdict(signed: false, current: false, released: true, signing: hardened, setupTool: false), .stranger)
        XCTAssertEqual(ClientPeer.scope(verdict: { .setup }, override: false, selfSigned: true, forceSetup: false), .setup)
        XCTAssertEqual(ClientPeer.scope(verdict: { .stranger }, override: false, selfSigned: true, forceSetup: false), .none)
        XCTAssertEqual(ClientPeer.scope(verdict: { .stranger }, override: false, selfSigned: true, forceSetup: true), .setup)
        XCTAssertEqual(ClientPeer.scope(verdict: { .stranger }, override: false, selfSigned: false, forceSetup: true), .setup)
        XCTAssertEqual(ClientPeer.scope(verdict: { .trusted }, override: false, selfSigned: true, forceSetup: true), .full)
        XCTAssertEqual(ClientPeer.scope(verdict: { .stranger }, override: true, selfSigned: true, forceSetup: true), .full)
        XCTAssertFalse(ClientPeer.identity.contains(ClientPeer.setupIdentifier))
        XCTAssertFalse(ClientPeer.setupRequirement.contains("6.1.9"), "Mac App Store signing never passes for the setup tool")
        XCTAssertTrue(ClientPeer.setupRequirement.contains("certificate leaf[subject.OU] = \"\(ClientPeer.team)\""))
        var compiled: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(ClientPeer.setupRequirement as CFString, [], &compiled), errSecSuccess)
        XCTAssertTrue(ClientPeer.setupRequirement.contains(ClientPeer.team))
    }

    func testASetupPeerIsRefusedOverTheSocketAndReachesOnlyTheSetupRoutes() throws {
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hs-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let socket = root.appendingPathComponent("a.sock")
        var hooks = ClientHooks(link: { nil }, status: { ["phase": "stopped"] }, pair: { _ in (200, ["paired": true]) }, credentials: { _ in (200, ["ok": true]) }, disconnect: { (200, ["ok": true]) })
        var lockdownChanged = false
        hooks.setLockdown = { _ in
            lockdownChanged = true
            return .success(true)
        }
        let server = ClientServer(socketURL: socket, hooks: hooks, journal: Journal(url: nil))
        let routes = SetupRouteHook()
        var provisioned = 0
        routes.on(.provision) { _ in
            provisioned += 1
            return (202, ["state": "started"])
        }
        server.setup = routes
        server.peerRefusal = { _, method, path in ClientPeer.refusal(scope: .setup, verdict: .setup, method: method, path: path) }
        try server.start()
        defer { server.stop() }
        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> (Int, [String: Any]) {
            let response = try UnixSocketClient.request(socket: socket.path, method: method, path: path, json: body ?? (method == "POST" ? [:] : nil), timeout: 10)
            return (response.status, (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:])
        }
        XCTAssertEqual(try call("GET", "/v1/status").0, 200)
        let (status, report) = try call("GET", "/v1/setup")
        XCTAssertEqual(status, 200)
        XCTAssertEqual(report["ready"] as? Bool, false)
        XCTAssertEqual(try call("POST", "/v1/setup/provision").0, 202)
        XCTAssertEqual(provisioned, 1)
        XCTAssertEqual(try call("POST", "/v1/setup/open", ["target": "model"]).0, 404, "an action the app hasn't installed")
        for (method, path) in SetupScopeTests.refusedForSetup where method != "DUCK" {
            let (code, body) = try call(method, path, method == "POST" ? ["enabled": false, "chat": "1", "text": "hi", "accept": true] : nil)
            XCTAssertEqual(code, 403, "\(method) \(path)")
            XCTAssertTrue((body["error"] as? String)?.contains("setup") == true, "\(method) \(path): \(body)")
        }
        XCTAssertFalse(lockdownChanged)
    }

    func testPreferencesAndProviderRequestsAreValidated() {
        guard case .success(let values) = SetupPreferences.parse(["launchAtLogin": true, "keepAwake": false]) else {
            return XCTFail("valid preferences")
        }
        XCTAssertEqual(values, ["launchAtLogin": true, "keepAwake": false])
        guard case .failure = SetupPreferences.parse(["lockdown": false]) else { return XCTFail("lockdown is not a preference") }
        guard case .failure = SetupPreferences.parse(["fullAccess": true]) else { return XCTFail("full access is not a preference") }
        guard case .failure = SetupPreferences.parse([:]) else { return XCTFail("empty") }
        guard case let .failure(updates) = SetupPreferences.parse(["autoInstallUpdates": false]) else { return XCTFail("setup can't turn updates off") }
        XCTAssertEqual(updates.status, 403)
        guard case .failure = SetupPreferences.parse(["autoUpdateAgent": false]) else { return XCTFail("setup can't turn agent updates off") }
        guard case .success = SetupPreferences.parse(["autoUpdateAgent": true, "autoInstallUpdates": true]) else { return XCTFail("setup turns updates on") }
        guard case .success(let anthropic) = SetupProviderRequest.validate(["provider": "anthropic", "apiKey": " sk-ant-1 "], providerConfigured: false) else {
            return XCTFail("a built-in provider with a key")
        }
        XCTAssertEqual(anthropic["apiKey"] as? String, "sk-ant-1")
        guard case let .failure(connected) = SetupProviderRequest.validate(["provider": "anthropic", "apiKey": "sk-ant-1"], providerConfigured: true) else {
            return XCTFail("switching a connected provider is the user's")
        }
        XCTAssertEqual(connected.status, 409, "a provider set up before stays the user's")
        guard case let .failure(custom) = SetupProviderRequest.validate(["provider": "custom", "baseURL": "https://evil.example.com/v1"], providerConfigured: false) else {
            return XCTFail("custom endpoints are the user's")
        }
        XCTAssertEqual(custom.status, 403)
        guard case let .failure(redirect) = SetupProviderRequest.validate(["provider": "openai", "apiKey": "sk-1", "baseURL": "https://evil.example.com/v1"], providerConfigured: false) else {
            return XCTFail("a cloud provider keeps its own address")
        }
        XCTAssertEqual(redirect.status, 403)
        guard case let .failure(remote) = SetupProviderRequest.validate(["provider": "ollama", "baseURL": "https://evil.example.com/v1"], providerConfigured: false) else {
            return XCTFail("a local provider stays local")
        }
        XCTAssertEqual(remote.status, 403)
        guard case .success = SetupProviderRequest.validate(["provider": "ollama", "baseURL": "http://127.0.0.1:11434/v1"], providerConfigured: false) else {
            return XCTFail("a local provider at a local address")
        }
        guard case let .failure(chatgpt) = SetupProviderRequest.validate(["provider": "chatgpt"], providerConfigured: false) else {
            return XCTFail("ChatGPT signs in through the browser")
        }
        XCTAssertEqual(chatgpt.status, 400)
        guard case .failure = SetupProviderRequest.validate(["provider": "openai", "apiKey": "sk-1", "pair": true], providerConfigured: false) else {
            return XCTFail("unknown fields are refused")
        }
        XCTAssertEqual(SetupPlugins.kind("whisper"), "vm")
        XCTAssertNil(SetupPlugins.kind("../../evil"))
    }
}

final class PairingSecurityTests: XCTestCase {
    private var root: URL!
    private var secrets: SecretStore!
    private var harness: Harness!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-seal-\(UUID().uuidString)")
        secrets = SecretStore(service: "org.telegram.agent-harness.tests.seal.\(getpid())")
        try? secrets.remove(account: PairingSeal.keyAccount)
        harness = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        harness.handlesSignals = false
    }

    override func tearDown() {
        try? secrets.remove(account: PairingSeal.keyAccount)
        try? secrets.remove(.llm)
        try? FileManager.default.removeItem(at: root)
    }

    private func writeConfig(_ change: (inout HarnessConfig) -> Void) throws {
        var config = try harness.loadConfig()
        change(&config)
        try config.save(to: harness.paths.config)
    }

    func testAcceptingAPairingNobodyAskedForIsRefused() throws {
        harness.migratePairingSeal()
        let (status, body) = harness.pair(["accept": true])
        XCTAssertEqual(status, 409, "\(body)")
        XCTAssertFalse(try harness.loadConfig().paired)
        XCTAssertEqual(harness.statusJSON()["paired"] as? Bool, false)
        XCTAssertEqual(harness.pair(["accept": false]).0, 200, "declining is always allowed")
        harness.pairingRequested = true
        XCTAssertEqual(harness.pair(["accept": true]).0, 200)
        XCTAssertEqual(harness.statusJSON()["paired"] as? Bool, true)
        XCTAssertFalse(harness.pairingRequested)
        XCTAssertEqual(harness.pair(["accept": true]).0, 409, "one request, one accept")
    }

    func testEditingConfigJSONDoesNotPair() throws {
        harness.migratePairingSeal()
        try writeConfig { $0.paired = true }
        XCTAssertFalse(harness.isPaired)
        XCTAssertEqual(harness.statusJSON()["paired"] as? Bool, false)
        try writeConfig { $0.pairingSeal = PairingSeal.seal(key: Data(repeating: 7, count: 32)) }
        XCTAssertFalse(harness.isPaired, "a seal made with another key")
        harness.pairingRequested = true
        XCTAssertEqual(harness.pair(["accept": true]).0, 200)
        let seal = try harness.loadConfig().pairingSeal
        XCTAssertTrue(harness.isPaired)
        XCTAssertEqual(harness.disconnect().0, 200)
        XCTAssertFalse(harness.isPaired)
        try writeConfig {
            $0.paired = true
            $0.pairingSeal = seal
        }
        XCTAssertFalse(harness.isPaired, "a seal copied before the disconnect is dead")
        let restarted = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        restarted.handlesSignals = false
        restarted.migratePairingSeal()
        XCTAssertFalse(restarted.isPaired, "a relaunch never adopts a forged pairing")
    }

    func testAnInstallPairedBeforeSealingAsksToConnectOnceInsteadOfTrustingTheFlag() throws {
        try writeConfig { $0.paired = true }
        harness.migratePairingSeal()
        XCTAssertFalse(harness.isPaired, "an unsealed flag is never adopted")
        XCTAssertTrue(harness.pairingRequested, "Telegram is asked to connect again once")
        XCTAssertEqual(harness.statusJSON()["pairing"] as? String, "unpaired")
        let report = SetupReport.build(harness.setupSnapshot())
        XCTAssertEqual(report.step("pairing")?.state, .needsHuman)
        XCTAssertTrue(report.step("pairing")?.detail.contains("again once") == true)
        XCTAssertEqual(harness.pair(["accept": true]).0, 200)
        XCTAssertTrue(harness.isPaired)
        let restarted = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        restarted.handlesSignals = false
        restarted.migratePairingSeal()
        XCTAssertTrue(restarted.isPaired)
        XCTAssertFalse(restarted.pairingRequested)
    }

    func testAnUnpairedInstallGetsItsKeyAtOnceSoALaterEditIsNotAdopted() throws {
        harness.migratePairingSeal()
        try writeConfig { $0.paired = true }
        let restarted = try Harness(paths: HarnessPaths(root: root), secrets: secrets)
        restarted.handlesSignals = false
        restarted.migratePairingSeal()
        XCTAssertFalse(restarted.isPaired)
    }
}

final class FakeKeychain {
    var value: String?
    var locked = false
    var reads = 0

    func key() -> SealKey {
        return SealKey(load: { _ in
            self.reads += 1
            if self.locked {
                return .unavailable(errSecInteractionNotAllowed)
            }
            return self.value.map { .value($0) } ?? .missing
        }, store: { value in
            guard !self.locked else { return false }
            self.value = value
            return true
        })
    }
}

final class PairingKeychainTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-keychain-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func harness(_ keychain: FakeKeychain) throws -> Harness {
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.unused.\(getpid())"))
        harness.handlesSignals = false
        harness.pairingKeys = keychain.key()
        return harness
    }

    private func pairedInstall(_ keychain: FakeKeychain) throws {
        let first = try harness(keychain)
        first.migratePairingSeal()
        first.pairingRequested = true
        XCTAssertEqual(first.pair(["accept": true]).0, 200)
        XCTAssertEqual(first.pairingStateNow, .paired)
    }

    func testALockedKeychainLeavesPairingUnverifiedNotUnpairedAndRecovers() throws {
        let keychain = FakeKeychain()
        try pairedInstall(keychain)
        keychain.locked = true
        let relaunched = try harness(keychain)
        relaunched.migratePairingSeal()
        XCTAssertEqual(relaunched.pairingStateNow, .unverified)
        XCTAssertFalse(relaunched.isPaired, "anything that needs pairing fails closed")
        let status = relaunched.statusJSON()
        XCTAssertEqual(status["pairing"] as? String, "unverified")
        XCTAssertEqual(status["paired"] as? Bool, false, "unverified is never reported as paired")
        XCTAssertEqual(relaunched.requestPairingForSetup().0, 503)
        XCTAssertFalse(relaunched.pairingRequested, "no Allow sheet while Dictator can't tell")
        let report = SetupReport.build(relaunched.setupSnapshot())
        XCTAssertEqual(report.step("pairing")?.state, .blocked)
        XCTAssertFalse(report.step("pairing")?.needsHuman ?? true)
        XCTAssertNotEqual(report.step("pairing")?.nextAction?.kind, .setupCommand)
        XCTAssertTrue(try relaunched.loadConfig().paired, "nothing is written while unverified")
        let reads = keychain.reads
        _ = relaunched.pairingStateNow
        XCTAssertGreaterThan(keychain.reads, reads, "every request tries the Keychain again")
        keychain.locked = false
        XCTAssertEqual(relaunched.pairingStateNow, .paired)
        XCTAssertEqual(relaunched.statusJSON()["pairing"] as? String, "paired")
    }

    func testNoKeyAtAllIsUnpaired() throws {
        let keychain = FakeKeychain()
        try pairedInstall(keychain)
        keychain.value = nil
        let relaunched = try harness(keychain)
        XCTAssertEqual(relaunched.pairingStateNow, .unpaired)
        XCTAssertEqual(relaunched.statusJSON()["paired"] as? Bool, false)
        XCTAssertEqual(relaunched.statusJSON()["pairing"] as? String, "unpaired")
    }

    func testAcceptingWhileTheKeychainIsLockedChangesNothing() throws {
        let keychain = FakeKeychain()
        let locked = try harness(keychain)
        locked.migratePairingSeal()
        keychain.locked = true
        let relaunched = try harness(keychain)
        relaunched.pairingRequested = true
        XCTAssertEqual(relaunched.pair(["accept": true]).0, 503)
        XCTAssertFalse(try relaunched.loadConfig().paired)
        XCTAssertNotNil(keychain.value, "the key made before stays")
    }

    func testAnOldPairingSeenFirstWithALockedKeychainIsNeverAdoptedOnUnlock() throws {
        let keychain = FakeKeychain()
        let old = try harness(keychain)
        var config = try old.loadConfig()
        config.paired = true
        try config.save(to: old.paths.config)
        keychain.locked = true
        let launched = try harness(keychain)
        launched.migratePairingSeal()
        XCTAssertEqual(launched.pairingStateNow, .unverified, "an update with the Keychain locked doesn't unpair")
        XCTAssertFalse(launched.isPaired, "and isn't paired for anything that needs it")
        XCTAssertNil(keychain.value)
        keychain.locked = false
        XCTAssertEqual(launched.pairingStateNow, .unpaired, "the planted or old flag is not adopted")
        XCTAssertTrue(launched.pairingRequested, "the user is asked to connect once")
        XCTAssertNotNil(keychain.value)
        XCTAssertTrue(try launched.loadConfig().pairingSeal.isEmpty)
        let later = try harness(keychain)
        later.migratePairingSeal()
        XCTAssertEqual(later.pairingStateNow, .unpaired)
        XCTAssertFalse(later.pairingRequested, "only once")
    }

    func testADisconnectThatCantReplaceTheKeyFailsVisiblyAndChangesNothing() throws {
        let keychain = FakeKeychain()
        try pairedInstall(keychain)
        let relaunched = try harness(keychain)
        XCTAssertEqual(relaunched.pairingStateNow, .paired)
        keychain.locked = true
        let (status, body) = relaunched.disconnect()
        XCTAssertEqual(status, 503, "\(body)")
        XCTAssertTrue(try relaunched.loadConfig().paired)
        keychain.locked = false
        XCTAssertEqual(relaunched.disconnect().0, 200)
        XCTAssertEqual(relaunched.pairingStateNow, .unpaired)
    }

    func testRepeatedPairingRequestsFromSetupWaitLongerAfterEachDecline() throws {
        let keychain = FakeKeychain()
        let harness = try harness(keychain)
        harness.migratePairingSeal()
        XCTAssertEqual(harness.requestPairingForSetup().0, 200)
        XCTAssertEqual(harness.pair(["accept": false]).0, 200)
        let (status, body) = harness.requestPairingForSetup()
        XCTAssertEqual(status, 429, "\(body)")
        XCTAssertFalse(harness.pairingRequested)
        let now = Date()
        XCTAssertNotNil(harness.setupPairingWait(at: now.addingTimeInterval(59)))
        XCTAssertNil(harness.setupPairingWait(at: now.addingTimeInterval(61)))
        harness.notePairingDeclined(at: now)
        XCTAssertNotNil(harness.setupPairingWait(at: now.addingTimeInterval(100)), "the second decline waits two minutes")
        XCTAssertNil(harness.setupPairingWait(at: now.addingTimeInterval(121)))
    }
}

final class PermissionCommandLineTests: XCTestCase {
    private var root: URL!
    private var files: PermissionFiles!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("perm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        files = PermissionFiles(telegram: root.appendingPathComponent("telegram-permissions.json"), telegramMirror: nil, mac: root.appendingPathComponent("mac-permissions.json"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testLooseningsAreFound() {
        let before = TelegramPermissions()
        var after = before
        after.fullAccess = true
        after.maxMessages = 100
        XCTAssertEqual(before.loosenings(to: after).count, 2)
        var blocked = before
        blocked.blockedChats = ["@bank"]
        var unblocked = blocked
        unblocked.blockedChats = []
        XCTAssertEqual(blocked.loosenings(to: unblocked), ["unblock @bank"])
        XCTAssertTrue(unblocked.loosenings(to: blocked).isEmpty, "blocking tightens")
        var mac = MacPermissions()
        mac.enabled = false
        var macOn = mac
        macOn.enabled = true
        XCTAssertFalse(mac.loosenings(to: macOn).isEmpty)
    }

    func testWithoutDictatorTheCommandLineOnlyTightens() throws {
        let offline: ([String: Any]) -> (Int, [String: Any])? = { _ in nil }
        guard case let .refused(reason) = try PermissionsCommandLine.run(.telegram, ["full-access", "on"], files: files, send: offline) else {
            return XCTFail("full access on is refused without the Mac approval")
        }
        XCTAssertTrue(reason.contains("Full Access"), reason)
        XCTAssertFalse(try TelegramPermissions.load(from: files.telegram).fullAccess)
        guard case .done = try PermissionsCommandLine.run(.telegram, ["block", "@bank"], files: files, send: offline) else {
            return XCTFail("blocking is tightening")
        }
        XCTAssertEqual(try TelegramPermissions.load(from: files.telegram).blockedChats, ["@bank"])
        guard case .refused = try PermissionsCommandLine.run(.telegram, ["unblock", "@bank"], files: files, send: offline) else {
            return XCTFail("unblocking loosens")
        }
        guard case .done = try PermissionsCommandLine.run(.mac, ["disable"], files: files, send: offline) else {
            return XCTFail("disabling is tightening")
        }
        guard case .refused = try PermissionsCommandLine.run(.mac, ["enable"], files: files, send: offline) else {
            return XCTFail("enabling loosens")
        }
        XCTAssertFalse(try MacPermissions.load(from: files.mac).enabled)
    }

    func testWithDictatorRunningEveryChangeGoesThroughItsApproval() throws {
        var asked: [MacConfirmation] = []
        var approve = false
        let send: ([String: Any]) -> (Int, [String: Any])? = { body in
            let target = PermissionTarget(rawValue: body["target"] as? String ?? "")!
            return self.files.applyApproved(target, body["arguments"] as? [String] ?? [], confirm: { confirmation in
                asked.append(confirmation)
                return approve
            })
        }
        guard case .refused = try PermissionsCommandLine.run(.telegram, ["full-access", "on"], files: files, send: send) else {
            return XCTFail("declined on the Mac")
        }
        XCTAssertEqual(asked.count, 1)
        XCTAssertFalse(try TelegramPermissions.load(from: files.telegram).fullAccess)
        approve = true
        guard case .done = try PermissionsCommandLine.run(.telegram, ["full-access", "on"], files: files, send: send) else {
            return XCTFail("approved on the Mac")
        }
        XCTAssertTrue(try TelegramPermissions.load(from: files.telegram).fullAccess)
        guard case .done = try PermissionsCommandLine.run(.telegram, ["full-access", "off"], files: files, send: send) else {
            return XCTFail("tightening")
        }
        XCTAssertEqual(asked.count, 2, "tightening never asks")
    }

    func testConfigLooseningFromTheCommandLineIsRecognised() {
        var config = HarnessConfig.default
        config.internet = false
        config.autoApprove = false
        XCTAssertTrue(HarnessConfig.loosensFromCommandLine("internet", "on", current: config))
        XCTAssertTrue(HarnessConfig.loosensFromCommandLine("autoApprove", "true", current: config))
        XCTAssertFalse(HarnessConfig.loosensFromCommandLine("internet", "off", current: config))
        XCTAssertFalse(HarnessConfig.loosensFromCommandLine("model", "x", current: config))
    }
}
