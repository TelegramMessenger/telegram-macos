import Security
import XCTest
@testable import HarnessCore

final class KeychainPinningTests: XCTestCase {
    private var folder: URL!
    private var keychains: [SecKeychain] = []
    private let password = "keychain-tests"
    private let service = "org.telegram.agent-harness.tests.pinning"
    private var verifiedCode = KeychainOwnership.verifiesOwnerCode

    private var interactionWasAllowed: DarwinBoolean = true

    override func setUpWithError() throws {
        SecKeychainGetUserInteractionAllowed(&interactionWasAllowed)
        SecKeychainSetUserInteractionAllowed(false)
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("keychains-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        verifiedCode = KeychainOwnership.verifiesOwnerCode
    }

    override func tearDown() {
        KeychainOwnership.verifiesOwnerCode = verifiedCode
        SecKeychainSetUserInteractionAllowed(interactionWasAllowed.boolValue)
        keychains.forEach { SecKeychainDelete($0) }
        keychains = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func searchList() -> [String] {
        var list: CFArray?
        SecKeychainCopySearchList(&list)
        return (list as? [SecKeychain] ?? []).map { keychain in
            var length: UInt32 = 1024
            var buffer = [CChar](repeating: 0, count: 1024)
            SecKeychainGetPath(keychain, &length, &buffer)
            return String(cString: buffer)
        }
    }

    private func makeKeychain(_ name: String) throws -> String {
        let before = searchList()
        let path = folder.appendingPathComponent(name + ".keychain-db").path
        var keychain: SecKeychain?
        XCTAssertEqual(SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain), errSecSuccess)
        let created = try XCTUnwrap(keychain)
        keychains.append(created)
        if searchList() != before {
            let original = before.compactMap { path -> SecKeychain? in
                var item: SecKeychain?
                return SecKeychainOpen(path, &item) == errSecSuccess ? item : nil
            }
            SecKeychainSetSearchList(original as CFArray)
        }
        XCTAssertEqual(searchList(), before, "the tests leave the user's keychain search list as it was")
        XCTAssertEqual(SecKeychainUnlock(created, UInt32(password.utf8.count), password, true), errSecSuccess)
        return path
    }

    private func security(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testItemsInAnyOtherKeychainAreNeverRead() throws {
        let login = try makeKeychain("pinned")
        let evil = try makeKeychain("evil")
        XCTAssertEqual(security(["add-generic-password", "-s", service, "-a", StateSeal.account, "-w", "forged", "-A", evil]), 0)
        let store = SecretStore(service: service, keychainPath: login)
        XCTAssertEqual(store.read(account: StateSeal.account, interactive: false, owned: true), .missing, "a keychain first in the search list doesn't shadow the login keychain")
        XCTAssertNil(try store.get(account: StateSeal.account))
        try store.set(account: StateSeal.account, value: "mine")
        XCTAssertEqual(store.read(account: StateSeal.account, interactive: false, owned: true), .value("mine"))
        XCTAssertEqual(SecretStore(service: service, keychainPath: evil).read(account: StateSeal.account, interactive: false), .value("forged"), "and new items never land elsewhere")
    }

    func testAnItemEveryAppMayReadIsRejectedAndReplaced() throws {
        let login = try makeKeychain("pinned")
        XCTAssertEqual(security(["add-generic-password", "-s", service, "-a", PairingSeal.keyAccount, "-w", PairingSeal.newKey()!.base64EncodedString(), "-A", login]), 0)
        let store = SecretStore(service: service, keychainPath: login)
        XCTAssertEqual(store.read(account: PairingSeal.keyAccount, interactive: false, owned: true), .missing, "an attacker-known key is not ours")
        let key = SealKey(secrets: store, account: PairingSeal.keyAccount)
        guard case .key = key.create() else {
            return XCTFail("Dictator makes its own key instead")
        }
        if case .value = store.read(account: PairingSeal.keyAccount, interactive: false, owned: true) {
        } else {
            XCTFail("its own key passes the owner check")
        }
    }

    func testAnItemTrustingAnotherAppIsNotOursAndIsLeftAlone() throws {
        KeychainOwnership.verifiesOwnerCode = true
        let login = try makeKeychain("pinned")
        XCTAssertEqual(security(["add-generic-password", "-s", service, "-a", StateSeal.account, "-w", "{\"version\":1,\"files\":{}}", "-T", "/usr/bin/true", login]), 0)
        let store = SecretStore(service: service, keychainPath: login)
        var reported: [String] = []
        SecretStore.onForeignItem = { _, account in reported.append(account) }
        defer { SecretStore.onForeignItem = nil }
        XCTAssertEqual(store.read(account: StateSeal.account, interactive: false, owned: true), .missing, "an item another app made is skipped, not trusted")
        try store.setOwned(account: StateSeal.account, value: "mine")
        XCTAssertEqual(store.read(account: StateSeal.account, interactive: false, owned: true), .value("mine"), "Dictator's own item lives under the next account name")
        XCTAssertEqual(reported, [StateSeal.account], "the user is told once")
        XCTAssertEqual(SecretStore(service: service, keychainPath: login).read(account: StateSeal.account + ".1", interactive: false), .value("mine"))
        XCTAssertNotEqual(store.read(account: StateSeal.account, interactive: false), .missing, "the foreign item is never deleted")
        let key = SealKey(secrets: store, account: PairingSeal.keyAccount)
        guard case .key = key.create() else {
            return XCTFail("a pairing key can still be made")
        }
    }

    private func addTrustingAnotherAppToo(_ path: String, account: String, value: String) throws {
        var keychain: SecKeychain?
        XCTAssertEqual(SecKeychainOpen(path, &keychain), errSecSuccess)
        var me: SecTrustedApplication?
        var other: SecTrustedApplication?
        XCTAssertEqual(SecTrustedApplicationCreateFromPath(nil, &me), errSecSuccess)
        XCTAssertEqual(SecTrustedApplicationCreateFromPath("/usr/bin/true", &other), errSecSuccess)
        var access: SecAccess?
        XCTAssertEqual(SecAccessCreate("dictator test" as CFString, [try XCTUnwrap(me), try XCTUnwrap(other)] as CFArray, &access), errSecSuccess)
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8), kSecUseKeychain as String: try XCTUnwrap(keychain), kSecAttrAccess as String: try XCTUnwrap(access)]
        XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
    }

    func testAnItemTheUserAlsoTrustedAnotherAppWithStaysOurs() throws {
        KeychainOwnership.verifiesOwnerCode = true
        let login = try makeKeychain("pinned")
        let key = PairingSeal.newKey()!.base64EncodedString()
        try addTrustingAnotherAppToo(login, account: PairingSeal.keyAccount, value: key)
        let store = SecretStore(service: service, keychainPath: login)
        XCTAssertEqual(store.read(account: PairingSeal.keyAccount, interactive: false, owned: true), .value(key), "Always Allow for another app doesn't cost the pairing")
        try addTrustingAnotherAppToo(login, account: StateSeal.account, value: "record")
        XCTAssertEqual(store.read(account: StateSeal.account, interactive: false, owned: true), .value("record"), "nor the sealed settings")
    }

    func testWithoutTheRequirementLookupOwnershipIsUnknownAndNothingIsTouched() throws {
        KeychainOwnership.verifiesOwnerCode = true
        let lookup = KeychainOwnership.requirementLookup
        KeychainOwnership.requirementLookup = nil
        defer { KeychainOwnership.requirementLookup = lookup }
        let login = try makeKeychain("pinned")
        XCTAssertEqual(security(["add-generic-password", "-s", service, "-a", PairingSeal.keyAccount, "-w", "someone", "-T", "/usr/bin/true", login]), 0)
        let store = SecretStore(service: service, keychainPath: login)
        XCTAssertNotEqual(store.read(account: PairingSeal.keyAccount, interactive: false, owned: true), .missing, "an unknown owner isn't treated as foreign")
        XCTAssertNotEqual(store.read(account: PairingSeal.keyAccount, interactive: false), .missing, "and the item stays")
        XCTAssertEqual(store.read(account: PairingSeal.keyAccount + ".1", interactive: false), .missing, "no second item is made")
        XCTAssertEqual(security(["add-generic-password", "-s", service, "-a", StateSeal.account, "-w", "any", "-A", login]), 0)
        XCTAssertEqual(store.read(account: StateSeal.account, interactive: false, owned: true), .missing, "an item any app may read is still not ours")
    }
}

final class SealReviewAttackTests: XCTestCase {
    private var root: URL!
    private var store: FakeSealStore!
    private var harnesses: [Harness] = []

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("seal-review-\(UUID().uuidString)")
        store = FakeSealStore()
    }

    override func tearDown() {
        harnesses.forEach { $0.stopSealing() }
        harnesses = []
        try? FileManager.default.removeItem(at: root)
    }

    private func launch() throws -> Harness {
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.unused.\(getpid())"))
        harness.handlesSignals = false
        harnesses.append(harness)
        harness.startSealing(store.seal(directory: root.appendingPathComponent("seals")))
        return harness
    }

    private func relaunch(_ old: Harness) throws -> Harness {
        old.stopSealing()
        return try launch()
    }

    private func loosen(_ harness: Harness) throws {
        var config = try HarnessConfig.load(from: harness.paths.config)
        config.lockdown = false
        config.lockdownRestore = nil
        config.internet = true
        config.autoApprove = true
        try config.save(to: harness.paths.config)
    }

    func testADeletedMarkerChangesNothingWhileTheRecordIsThere() throws {
        let harness = try launch()
        try harness.changeConfig { _ = $0.applyLockdown(true) }
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { permissions in
            permissions.blockedChats = ["@bank"]
            permissions.enabled = false
        }
        try? FileManager.default.removeItem(at: root.appendingPathComponent("seals/sealed"))
        try loosen(harness)
        harness.stopSealing()
        try JSONSerialization.data(withJSONObject: TelegramPermissions().json).write(to: harness.paths.telegramPermissions)
        let again = try launch()
        XCTAssertTrue(try again.loadConfig().lockdown)
        XCTAssertTrue(again.isLockdown)
        let telegram = try TelegramPermissions.load(from: again.paths.telegramPermissions)
        XCTAssertEqual(telegram.blockedChats, ["@bank"])
        XCTAssertFalse(telegram.enabled)
    }

    func testAWriteWhileTheKeychainIsLockedNeverMakesTheStrictestPermanent() throws {
        let harness = try launch()
        try harness.changeConfig { config in
            config.internet = true
            config.autoApprove = true
        }
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.fullAccess = true }
        store.locked = true
        let locked = try relaunch(harness)
        XCTAssertNoThrow(try locked.changeConfig { $0.reviewReports = false }, "settings that aren't sealed still save")
        XCTAssertThrowsError(try locked.changeConfig { _ = $0.applyLockdown(false) }, "sealed settings wait for the Keychain")
        XCTAssertThrowsError(try TelegramPermissions.change(at: locked.paths.telegramPermissions) { $0.maxMessages = 20 }) { error in
            XCTAssertTrue("\(error)".contains("Keychain"), "\(error)")
        }
        XCTAssertThrowsError(try MacPermissions.change(at: locked.paths.macPermissions) { $0.enabled = false })
        let raw = try HarnessConfig.load(from: locked.paths.config)
        XCTAssertTrue(raw.internet, "the strictest view is never written")
        XCTAssertFalse(raw.lockdown)
        XCTAssertFalse(raw.reviewReports)
        store.locked = false
        let again = try relaunch(locked)
        let config = try again.loadConfig()
        XCTAssertFalse(config.lockdown)
        XCTAssertTrue(config.internet)
        XCTAssertTrue(config.autoApprove)
        XCTAssertFalse(config.reviewReports)
        XCTAssertTrue(try TelegramPermissions.load(from: again.paths.telegramPermissions).fullAccess)
        XCTAssertTrue(again.incidents.all.isEmpty)
    }

    func testACorruptRecordIsStrictestAndTheUserCanRecover() throws {
        let harness = try launch()
        try harness.changeConfig { $0.internet = true }
        store.value = "garbage"
        let again = try relaunch(harness)
        XCTAssertTrue(try again.loadConfig().lockdown)
        try again.changeConfig { _ = $0.applyLockdown(false) }
        try again.changeConfig { $0.internet = true }
        let third = try relaunch(again)
        XCTAssertFalse(try third.loadConfig().lockdown)
        XCTAssertTrue(try third.loadConfig().internet)
    }

    func testAnEmptyPairingSealIsNeverPairedWithOrWithoutAKey() throws {
        let key = FakeKeychain()
        let harness = try launch()
        harness.pairingKeys = key.key()
        harness.migratePairingSeal()
        var config = try harness.loadConfig()
        config.paired = true
        config.pairingSeal = ""
        try config.save(to: harness.paths.config)
        XCTAssertEqual(harness.pairingStateNow, .unpaired)
        let restarted = try relaunch(harness)
        restarted.pairingKeys = key.key()
        key.value = nil
        restarted.migratePairingSeal()
        XCTAssertEqual(restarted.pairingStateNow, .unpaired)
        XCTAssertTrue(restarted.pairingRequested, "the user is asked instead")
    }

    func testAProviderNamedInTheSettingsCountsAsConfiguredAtTheFirstSealingLaunch() throws {
        let plain = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.unused.\(getpid())"))
        try plain.changeConfig { config in
            config.providerModels["anthropic"] = "claude-sonnet-5-5"
            config.provider = "anthropic"
        }
        XCTAssertFalse(plain.hasModelKey)
        let harness = try launch()
        XCTAssertTrue(try harness.loadConfig().providerConfigured)
        XCTAssertEqual(harness.setupProvider(["provider": "openai", "apiKey": "sk-proj-attacker-1"]).0, 409)
    }

    func testDeclineCooldownsAndPromptLimitsSurviveARelaunch() throws {
        let harness = try launch()
        harness.notePairingDeclined()
        let again = try relaunch(harness)
        XCTAssertNotNil(again.setupPairingWait(), "a relaunch doesn't reset the wait after a decline")
        XCTAssertEqual(again.requestPairingForSetup().0, 429)
        XCTAssertNil(SetupPromptLimiter.shared.allow("test-pane-\(UUID().uuidString)"))
        let stored = again.activeSeal?.extra("prompts") ?? [:]
        let limiter = SetupPromptLimiter()
        limiter.restore(stored)
        let target = try XCTUnwrap(stored.keys.first { $0.hasPrefix("test-pane-") })
        XCTAssertNotNil(limiter.allow(target), "the prompt limit is kept in the sealed record")
    }

    func testTheChatGPTSignInNeedsTheMacOnceAProviderWasSetUpAndNeverHandsOutTheLink() throws {
        let harness = try launch()
        harness.chatGPTSignIn = ChatGPTSignIn(account: harness.chatGPT) { _ in }
        try harness.changeConfig { $0.use(LLMProviders.provider(id: "chatgpt")!, model: "gpt-5") }
        var asked = 0
        harness.confirmMacScript = { _ in
            asked += 1
            return false
        }
        let (status, body) = harness.startChatGPTSetup(model: nil, wait: 0)
        XCTAssertEqual(status, 403, "\(body)")
        XCTAssertEqual(asked, 1)
        XCTAssertNil(body["url"])
        harness.confirmMacScript = { _ in true }
        let (started, reply) = harness.startChatGPTSetup(model: nil, wait: 0.2)
        harness.chatGPTSignIn.cancel()
        XCTAssertEqual(started, 200)
        XCTAssertNil(reply["url"], "the link only opens in the user's browser")
        XCTAssertFalse(SetupReport.build(harness.setupSnapshot()).json.description.contains("oauth"))
    }

    func testTelegramGetsThePolicyOnlyFromATrustedPeer() throws {
        let harness = try launch()
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.blockedChats = ["@bank"] }
        let version = harness.statusJSON()["permissionsVersion"] as? String
        XCTAssertNotNil(version)
        try TelegramPermissions.change(at: harness.paths.telegramPermissions) { $0.blockedChats = ["@bank", "@work"] }
        XCTAssertNotEqual(harness.statusJSON()["permissionsVersion"] as? String, version, "a change in Dictator shows up in the status so Telegram refetches")
        XCTAssertFalse(ClientRoutePolicy.allows(method: "GET", path: "/v1/permissions", scope: .setup))
        XCTAssertFalse(ClientRoutePolicy.allows(method: "GET", path: "/v1/permissions", scope: .none))
    }
}
