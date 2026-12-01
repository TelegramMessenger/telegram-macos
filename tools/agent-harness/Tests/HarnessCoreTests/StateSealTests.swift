import XCTest
@testable import HarnessCore

final class FakeSealStore {
    var value: String?
    var locked = false
    var failWrites = false

    func seal(directory: URL) -> StateSeal {
        return StateSeal(directory: directory, journal: nil, load: { [unowned self] _ in
            if self.locked {
                return .unavailable(errSecInteractionNotAllowed)
            }
            return self.value.map { .value($0) } ?? .missing
        }, store: { [unowned self] value in
            guard !self.locked, !self.failWrites else { return false }
            self.value = value
            return true
        })
    }
}

final class StateSealTests: XCTestCase {
    private var root: URL!
    private var store: FakeSealStore!
    private var harnesses: [Harness] = []

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-seal-state-\(UUID().uuidString)")
        store = FakeSealStore()
    }

    override func tearDown() {
        harnesses.forEach { $0.stopSealing() }
        harnesses = []
        try? FileManager.default.removeItem(at: root)
    }

    private func launch(sealing: Bool = true) throws -> Harness {
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.unused.\(getpid())"))
        harness.handlesSignals = false
        harnesses.append(harness)
        if sealing {
            harness.startSealing(store.seal(directory: root.appendingPathComponent("seals")))
        }
        return harness
    }

    private func relaunch(_ old: Harness) throws -> Harness {
        old.stopSealing()
        return try launch()
    }

    private func writeRaw(_ object: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: url, options: .atomic)
    }

    private func rawTelegram(_ harness: Harness, _ change: (inout [String: Any]) -> Void) throws {
        var object = (try TelegramPermissions.loadUnsealed(from: harness.paths.telegramPermissions)).json
        change(&object)
        try writeRaw(object, to: harness.paths.telegramPermissions)
    }

    private func looseConfig(_ harness: Harness) throws {
        var config = try HarnessConfig.load(from: harness.paths.config)
        config.lockdown = false
        config.lockdownRestore = nil
        config.internet = true
        config.autoApprove = true
        config.dailyRequestLimit = UsageCounter.unlimited
        try config.save(to: harness.paths.config)
    }

    private func rejected(_ harness: Harness) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: harness.paths.root.path)) ?? []
        return files.filter { $0.contains(".rejected-") }
    }

    func testTheFirstSealingLaunchKeepsEverySettingAsItWas() throws {
        let before = try launch(sealing: false)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var telegram = TelegramPermissions()
        telegram.fullAccess = true
        telegram.blockedChats = ["@bank"]
        try telegram.save(to: before.paths.telegramPermissions)
        var mac = MacPermissions()
        mac.scripts[mac.scripts.keys.sorted()[0]] = "allow"
        try mac.save(to: before.paths.macPermissions)
        try before.changeConfig { config in
            config.internet = true
            config.autoApprove = true
            config.dailyRequestLimit = UsageCounter.unlimited
        }
        let launched = try launch()
        XCTAssertTrue(try TelegramPermissions.load(from: launched.paths.telegramPermissions).fullAccess)
        XCTAssertEqual(try MacPermissions.load(from: launched.paths.macPermissions), mac)
        let config = try launched.loadConfig()
        XCTAssertTrue(config.internet)
        XCTAssertTrue(config.autoApprove)
        XCTAssertEqual(config.dailyRequestLimit, UsageCounter.unlimited)
        XCTAssertTrue(rejected(launched).isEmpty)
        XCTAssertTrue(launched.incidents.all.isEmpty)
        let again = try relaunch(launched)
        XCTAssertTrue(try TelegramPermissions.load(from: again.paths.telegramPermissions).fullAccess)
        XCTAssertTrue(again.incidents.all.isEmpty)
    }

    func testAFreshInstallKeepsTheDefaultRules() throws {
        let harness = try launch()
        XCTAssertEqual(try TelegramPermissions.load(from: harness.paths.telegramPermissions), TelegramPermissions())
        XCTAssertEqual(try MacPermissions.load(from: harness.paths.macPermissions), MacPermissions())
        XCTAssertFalse(try harness.loadConfig().lockdown)
        XCTAssertTrue(harness.incidents.all.isEmpty)
    }

    func testAHandEditThatLoosensIsIgnoredKeptAsideAndReported() throws {
        let harness = try launch()
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.blockedChats = ["@bank"] }
        try rawTelegram(harness) { object in
            object["fullAccess"] = true
            object["blockedChats"] = []
        }
        let loaded = try TelegramPermissions.load(from: harness.paths.telegramPermissions)
        XCTAssertFalse(loaded.fullAccess)
        XCTAssertEqual(loaded.blockedChats, ["@bank"])
        XCTAssertFalse(try TelegramPermissions.loadUnsealed(from: harness.paths.telegramPermissions).fullAccess, "the file is put back")
        XCTAssertEqual(rejected(harness).count, 1)
        XCTAssertEqual(harness.incidents.all.count, 1)
        _ = try TelegramPermissions.load(from: harness.paths.telegramPermissions)
        XCTAssertEqual(harness.incidents.all.first?.count, 1, "reported once")
        let script = MacPermissions().scripts.keys.sorted()[0]
        try MacPermissions.change(at: harness.paths.macPermissions) { $0.scripts[script] = "deny" }
        try writeRaw(["enabled": true, "scripts": [script: "allow"]], to: harness.paths.macPermissions)
        XCTAssertEqual(try MacPermissions.load(from: harness.paths.macPermissions).scripts[script], "deny")
        try harness.changeConfig { _ = $0.applyLockdown(true) }
        try looseConfig(harness)
        let resolved = try harness.loadConfig()
        XCTAssertTrue(resolved.lockdown)
        XCTAssertFalse(resolved.internet)
        XCTAssertFalse(resolved.autoApprove)
        XCTAssertNotNil(resolved.lockdownRestore)
    }

    func testAHandEditThatTightensIsKept() throws {
        let harness = try launch()
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.fullAccess = true }
        try rawTelegram(harness) { object in
            object["fullAccess"] = false
            object["blockedChats"] = ["@work"]
            object["maxMessages"] = 10
        }
        let loaded = try TelegramPermissions.load(from: harness.paths.telegramPermissions)
        XCTAssertFalse(loaded.fullAccess)
        XCTAssertEqual(loaded.blockedChats, ["@work"])
        XCTAssertEqual(loaded.maxMessages, 10)
        XCTAssertTrue(rejected(harness).isEmpty)
        XCTAssertTrue(harness.incidents.all.isEmpty)
        var config = try HarnessConfig.load(from: harness.paths.config)
        config.internet = false
        try config.save(to: harness.paths.config)
        XCTAssertFalse(try harness.loadConfig().internet)
        let again = try relaunch(harness)
        XCTAssertEqual(try TelegramPermissions.load(from: again.paths.telegramPermissions).blockedChats, ["@work"], "the tightening was sealed")
        XCTAssertFalse(try again.loadConfig().internet)
        XCTAssertTrue(again.incidents.all.isEmpty)
    }

    func testAnOldFileCopiedBackIsIgnored() throws {
        let harness = try launch()
        let file = harness.paths.telegramPermissions
        try TelegramPermissions.change(at: file) { $0.fullAccess = true }
        let oldFile = try Data(contentsOf: file)
        try TelegramPermissions.change(at: file) { $0.fullAccess = false }
        try oldFile.write(to: file, options: .atomic)
        XCTAssertFalse(try TelegramPermissions.load(from: file).fullAccess)
        try TelegramPermissions.change(at: file) { $0.fullAccess = false }
        try oldFile.write(to: file, options: .atomic)
        let again = try relaunch(harness)
        XCTAssertFalse(try TelegramPermissions.load(from: again.paths.telegramPermissions).fullAccess, "after a relaunch too")
    }

    func testDeletingSealFilesChangesNothing() throws {
        let harness = try launch()
        try harness.changeConfig { _ = $0.applyLockdown(true) }
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { permissions in
            permissions.blockedChats = ["@bank"]
            permissions.enabled = false
        }
        let seals = root.appendingPathComponent("seals")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: seals.path)) ?? [] where name != StateSeal.markerName {
            try FileManager.default.removeItem(at: seals.appendingPathComponent(name))
        }
        try Data("{}".utf8).write(to: seals.appendingPathComponent("telegram-permissions.seal.json"))
        harness.stopSealing()
        try writeRaw(TelegramPermissions().json, to: harness.paths.telegramPermissions)
        try looseConfig(harness)
        let again = try launch()
        let resolved = try again.loadConfig()
        XCTAssertTrue(resolved.lockdown, "Lockdown survives a deleted or corrupt seal file")
        XCTAssertFalse(resolved.internet)
        let loaded = try TelegramPermissions.load(from: again.paths.telegramPermissions)
        XCTAssertEqual(loaded.blockedChats, ["@bank"], "blocks survive")
        XCTAssertFalse(loaded.enabled, "actions stay off")
    }

    func testALostKeychainRecordAfterSealingMeansTheStrictestSettings() throws {
        let harness = try launch()
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.fullAccess = true }
        try harness.changeConfig { $0.internet = true }
        store.value = nil
        try looseConfig(harness)
        let again = try relaunch(harness)
        let config = try again.loadConfig()
        XCTAssertTrue(config.lockdown, "a lost record is tampering, not a fresh install")
        XCTAssertFalse(config.internet)
        XCTAssertFalse(config.autoApprove)
        XCTAssertEqual(config.lockdownRestore, HarnessConfig.LockdownRestore(internet: false, autoApprove: false))
        XCTAssertNotEqual(config.dailyRequestLimit, UsageCounter.unlimited)
        let telegram = try TelegramPermissions.load(from: again.paths.telegramPermissions)
        XCTAssertFalse(telegram.fullAccess)
        XCTAssertFalse(telegram.actions.values.contains("allow"), "every action asks or is denied")
        XCTAssertFalse(MacPermissions.load(fromSealed: again).scripts.values.contains("allow"))
        XCTAssertFalse(again.incidents.all.isEmpty, "the user is told")
        try again.changeConfig { _ = $0.applyLockdown(false) }
        let later = try relaunch(again)
        XCTAssertFalse(try later.loadConfig().lockdown, "the user restores it in Dictator and it sticks")
    }

    func testALockedKeychainUsesTheStrictestSettingsWithoutWriting() throws {
        let harness = try launch()
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.fullAccess = true }
        try harness.changeConfig { _ = $0.applyLockdown(true) }
        try looseConfig(harness)
        store.locked = true
        let locked = try relaunch(harness)
        let config = try locked.loadConfig()
        XCTAssertTrue(config.lockdown, "a forged file isn't used while the Keychain is locked")
        XCTAssertFalse(config.internet)
        XCTAssertTrue(locked.isLockdown)
        XCTAssertFalse(try TelegramPermissions.load(from: locked.paths.telegramPermissions).fullAccess)
        XCTAssertTrue(try TelegramPermissions.loadUnsealed(from: locked.paths.telegramPermissions).fullAccess, "nothing is written while locked")
        XCTAssertTrue(rejected(locked).isEmpty)
        store.locked = false
        XCTAssertTrue(try TelegramPermissions.load(from: locked.paths.telegramPermissions).fullAccess, "the sealed state is back once it opens")
        XCTAssertTrue(try locked.loadConfig().lockdown)
    }

    func testAnUnreadableConfigNeverSealsTheDefaults() throws {
        let harness = try launch()
        try harness.changeConfig { _ = $0.applyLockdown(true) }
        try Data("not json".utf8).write(to: harness.paths.config)
        let first = try harness.loadConfig()
        XCTAssertTrue(first.lockdown)
        XCTAssertFalse(first.internet)
        try harness.changeConfig { $0.reviewReports = false }
        try Data("not json".utf8).write(to: harness.paths.config)
        let again = try relaunch(harness)
        XCTAssertTrue(try again.loadConfig().lockdown)
        XCTAssertTrue(again.isLockdown, "isLockdown at launch reads the sealed value")
    }

    func testAFailedKeychainWriteKeepsTheChangeInMemoryAndSealsItLater() throws {
        let harness = try launch()
        store.failWrites = true
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.fullAccess = true }
        XCTAssertTrue(try TelegramPermissions.load(from: harness.paths.telegramPermissions).fullAccess, "Dictator's own write is trusted while it runs")
        store.failWrites = false
        _ = try TelegramPermissions.load(from: harness.paths.telegramPermissions)
        let again = try relaunch(harness)
        XCTAssertTrue(try TelegramPermissions.load(from: again.paths.telegramPermissions).fullAccess, "sealed once the Keychain took it")
    }

    func testMeetsNeverLoosen() {
        var open = TelegramPermissions()
        open.fullAccess = true
        open.maxMessages = 100
        var closed = TelegramPermissions()
        closed.blockedChats = ["@a"]
        let meet = open.meet(closed)
        XCTAssertFalse(meet.fullAccess)
        XCTAssertEqual(meet.maxMessages, 30)
        XCTAssertEqual(meet.blockedChats, ["@a"])
        XCTAssertEqual(HarnessToolHandler.stricter("allow", "confirm"), "confirm")
        XCTAssertEqual(HarnessToolHandler.stricter("allow", "bogus"), "deny")
        var config = HarnessConfig.default
        config.internet = true
        config.autoApprove = true
        var locked = config
        _ = locked.applyLockdown(true)
        let guards = ConfigGuards(config).meet(ConfigGuards(locked))
        XCTAssertTrue(guards.lockdown)
        XCTAssertFalse(guards.internet)
        var loose = locked
        loose.lockdownRestore = HarnessConfig.LockdownRestore(internet: true, autoApprove: true)
        var strict = locked
        strict.lockdownRestore = HarnessConfig.LockdownRestore(internet: false, autoApprove: false)
        XCTAssertEqual(ConfigGuards(loose).meet(ConfigGuards(strict)).lockdownRestore, HarnessConfig.LockdownRestore(internet: false, autoApprove: false))
        var unlimited = config
        unlimited.dailyRequestLimit = UsageCounter.unlimited
        var capped = config
        capped.dailyRequestLimit = 200
        XCTAssertEqual(ConfigGuards(unlimited).meet(ConfigGuards(capped)).dailyRequestLimit, 200)
        XCTAssertTrue(ConfigGuards(unlimited).strictest().lockdown)
        XCTAssertFalse(TelegramPermissions().strictest().actions.values.contains("allow"))
    }
}

extension MacPermissions {
    static func load(fromSealed harness: Harness) -> MacPermissions {
        return (try? MacPermissions.load(from: harness.paths.macPermissions)) ?? MacPermissions()
    }
}

final class SetupProviderHardeningTests: XCTestCase {
    private var root: URL!
    private var harness: Harness!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-provider-\(UUID().uuidString)")
        harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.provider.\(getpid())"))
        harness.handlesSignals = false
        harness.keyValidator = LLMKeyValidator { _ in (200, try! JSONSerialization.data(withJSONObject: ["data": [["id": "llama3"]]])) }
    }

    override func tearDown() {
        for provider in LLMProviders.all {
            try? SecretStore(service: "org.telegram.agent-harness.tests.provider.\(getpid())").remove(account: Harness.keyAccount(provider.id))
        }
        try? FileManager.default.removeItem(at: root)
    }

    func testAProviderSetUpOnceStaysTheUsersEvenWhenItsKeyIsGone() throws {
        try harness.changeConfig { $0.use(LLMProviders.provider(id: "anthropic")!, model: "claude-sonnet-5-5") }
        XCTAssertFalse(harness.hasModelKey, "the key lapsed or can't be read")
        let (status, body) = harness.setupProvider(["provider": "openai", "apiKey": "sk-proj-attacker-1"])
        XCTAssertEqual(status, 409, "\(body)")
        XCTAssertEqual(try harness.loadConfig().provider, "anthropic")
        XCTAssertEqual(harness.startChatGPTSetup(model: nil, wait: 0).0, 409)
    }

    func testALocalModelNeedsTheMacApproval() throws {
        var asked: [MacConfirmation] = []
        harness.confirmMacScript = { confirmation in
            asked.append(confirmation)
            return false
        }
        let (status, _) = harness.setupProvider(["provider": "ollama", "baseURL": "http://127.0.0.1:11434/v1"])
        XCTAssertEqual(status, 403)
        XCTAssertEqual(asked.count, 1)
        XCTAssertFalse(try harness.loadConfig().providerConfigured)
        harness.confirmMacScript = { _ in true }
        XCTAssertEqual(harness.setupProvider(["provider": "ollama"]).0, 200)
        XCTAssertTrue(try harness.loadConfig().providerConfigured)
        XCTAssertEqual(harness.setupProvider(["provider": "lmstudio"]).0, 409, "only the first time")
    }

    func testTheSetupPromptLimiterSlowsRepeatedPrompts() {
        let limiter = SetupPromptLimiter()
        let now = Date()
        XCTAssertNil(limiter.allow("microphone", now: now))
        XCTAssertNotNil(limiter.allow("microphone", now: now.addingTimeInterval(30)))
        XCTAssertNil(limiter.allow("accessibility", now: now))
        XCTAssertNil(limiter.allow("microphone", now: now.addingTimeInterval(61)))
        XCTAssertNotNil(limiter.allow("microphone", now: now.addingTimeInterval(150)), "the wait doubles")
    }
}
