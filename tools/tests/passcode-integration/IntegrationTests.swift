import XCTest
import LocalAuthentication
import BuildConfig
@testable import PasscodeCore

final class IntegrationStorage: PasscodeStorage {
    var items: [String: Data] = [:]
    var failCredentialWrite = false
    var failAfterCredentialWrite = false
    var failCredentialRead = false
    var hideAfterCredentialWrite = false
    var onCredentialRead: (() -> Void)?

    func read(_ account: String, context: LAContext?) throws -> Data? {
        if account == "credential" { onCredentialRead?() }
        if account == "credential", failCredentialRead { throw PasscodeError.unavailable }
        return items[account]
    }
    func write(_ data: Data, account: String, biometric: Bool) throws {
        if account == "credential", failCredentialWrite { throw PasscodeError.unavailable }
        items[account] = data
        if account == "credential", hideAfterCredentialWrite { failCredentialRead = true }
        if account == "credential", failAfterCredentialWrite { throw PasscodeError.unavailable }
    }
    func remove(_ account: String) throws { items.removeValue(forKey: account) }
}

final class IntegrationPreferences {
    private let lock = NSLock()
    private var values: [String: Bool] = [:]
    func set(_ value: Bool, forKey key: String) { lock.lock(); values[key] = value; lock.unlock() }
    func bool(forKey key: String) -> Bool { lock.lock(); defer { lock.unlock() }; return values[key] ?? false }
}

enum IntegrationEnvironment {
    static var storage = IntegrationStorage()
    static var store = PasscodeCredentialStore(storage: storage, iterations: { PasscodeCrypto.minimumIterations })
    static var preferences = IntegrationPreferences()
    static var resetCount = 0
}

enum ApiEnvironment { static var containerURL: URL? }
final class IntegrationAppDelegate {
    var appEncryption: AppEncryptionParameters?
    init(encryption: AppEncryptionParameters) { appEncryption = encryption }
}
var appDelegate: IntegrationAppDelegate?
struct Logger {
    static let shared = Logger()
    static var messages: [String] = []
    func log(_ category: String, _ message: String) { Self.messages.append(category + ": " + message) }
}
enum ScopeMigration { case keychainLocked, failed, migrated, nothingToMigrate }
func migrateWalletKeychainScope() -> ScopeMigration { .nothingToMigrate }
func resetWalletLocalSecrets() throws {
    IntegrationEnvironment.resetCount += 1
    try IntegrationEnvironment.store.resetCredential(removingProtectedData: {})
}
func setWalletBiometricsEnabled(_ enabled: Bool, session: PasscodeSession, context: LAContext) throws { throw PasscodeError.unavailable }
struct TestStrings {
    let deviceKeyRecoveryWaiting = "Waiting for macOS to unlock your keychain…"
    let deviceKeyRecoveryAutomaticContinuation = "Telegram will continue automatically."
    let coldStartPasslockControllerKeyUnavailable = "KeyUnavailable"
    let coldStartPasslockControllerTryAgain = "TryAgain"
    let coldStartPasslockControllerKeyMissing = "KeyMissing"
    let coldStartPasslockControllerKeyMismatch = "KeyMismatch"
    let coldStartPasslockControllerKeyDamaged = "KeyDamaged"
    let coldStartPasslockControllerEncryptionKeyDamaged = "EncryptionKeyDamaged"
    let coldStartPasslockControllerDiskUnavailable = "DiskUnavailable"
    let coldStartRecoveryOpening = "Opening Telegram…"
    let coldStartRecoveryNotReady = "NotReady"
    let coldStartRecoveryReset = "Log Out and Reset…"
    let appDelegateQuit = "Quit"
    let walletBiometricsEnableReason = "synthetic test"
    let passcodeLockControllerKeyUnavailable = "unavailable"
    let passcodeLockControllerTryAgain = "retry"
    let passcodeLockControllerKeyMissing = "missing"
    let passcodeLockControllerKeyMismatch = "mismatch"
    let passcodeLockControllerKeyDamaged = "damaged"
    let passcodeLockControllerEncryptionKeyDamaged = "envelope damaged"
}
func strings() -> TestStrings { TestStrings() }

enum PostboxAccessChallengeData: Equatable {
    case none
    case plaintextPassword(value: String)
    case numericalPassword(value: String)
    case secured(id: String)
    var isLockable: Bool { if case .none = self { return false }; return true }
}
struct AccountManagerAccessChallenge {
    let prepare: (Bool) throws -> Void
    let resolve: (PostboxAccessChallengeData?, Bool) throws -> PostboxAccessChallengeData?
    let finishInitialization: () throws -> Void
}
enum ValueBoxDatabaseKeyState: Equatable {
    case missing
    case plaintext
    case current
    case previous
    case unreadable
    case unavailable(Int32)
}

enum IntegrationEntitlements {
    static var values: [String: Any] = [:]
    static var failingNames: Set<String> = []
    static var taskAvailable = true
    static func create(_ allocator: CFAllocator?) -> SecTask? {
        return taskAvailable ? SecTaskCreateFromSelf(allocator) : nil
    }
    static func copy(_ task: SecTask, _ name: CFString, _ error: UnsafeMutablePointer<Unmanaged<CFError>?>?) -> CFTypeRef? {
        if failingNames.contains(name as String) {
            error?.pointee = Unmanaged.passRetained(CFErrorCreate(nil, kCFErrorDomainOSStatus, Int(errSecNotAvailable), [kCFErrorDescriptionKey: "secret entitlement diagnostic"] as CFDictionary))
            return nil
        }
        return values[name as String] as CFTypeRef?
    }
}

final class IntegrationDeviceKeychain {
    enum Store: String {
        case dataProtection
        case file
    }

    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private(set) var searches: [[String: Any]] = []
    private(set) var inserts: [[String: Any]] = []
    var copyFailure: OSStatus?
    var addFailure: OSStatus?
    var addsDuplicateOf: Data?
    var dataProtectionFailure: OSStatus?
    var dataProtectionEntitled = true
    var failingDataProtectionCopies = 0
    var accessAvailable = true
    let access = NSObject()
    private(set) var deletes: [[String: Any]] = []
    var deleteFailures: [Store: OSStatus] = [:]

    func delete(_ query: [String: Any]) -> OSStatus {
        lock.lock(); defer { lock.unlock() }
        deletes.append(query)
        let store = Self.store(query)
        if let failure = deleteFailures[store] { return failure }
        if store == .dataProtection, !dataProtectionEntitled { return errSecMissingEntitlement }
        if store == .dataProtection, let failure = dataProtectionFailure { return failure }
        let slot = self.slot(query)
        guard items[slot] != nil else { return errSecItemNotFound }
        items[slot] = nil
        return errSecSuccess
    }

    private static func store(_ query: [String: Any]) -> Store {
        return query[kSecUseDataProtectionKeychain as String] as? Bool == true ? .dataProtection : .file
    }

    private func slot(_ query: [String: Any]) -> String {
        let store = Self.store(query)
        let service = query[kSecAttrService as String] as? String ?? ""
        let account = query[kSecAttrAccount as String] as? String ?? ""
        let group = store == .dataProtection ? query[kSecAttrAccessGroup as String] as? String ?? "" : ""
        return [store.rawValue, service, account, group].joined(separator: "|")
    }

    private func slot(_ store: Store, service: String, account: String, group: String) -> String {
        return [store.rawValue, service, account, store == .dataProtection ? group : ""].joined(separator: "|")
    }

    func value(service: String, account: String, store: Store = .dataProtection, group: String = "org.telegram.synthetic-passcode-tests") -> Data? {
        lock.lock(); defer { lock.unlock() }
        return items[slot(store, service: service, account: account, group: group)]
    }

    func set(_ data: Data?, service: String, account: String, store: Store = .dataProtection, group: String = "org.telegram.synthetic-passcode-tests") {
        lock.lock(); defer { lock.unlock() }
        items[slot(store, service: service, account: account, group: group)] = data
    }

    func searches(in store: Store) -> Int {
        lock.lock(); defer { lock.unlock() }
        return searches.filter { Self.store($0) == store }.count
    }

    var keychain: DatabaseDeviceKeychain {
        return DatabaseDeviceKeychain(copy: { query in
            self.lock.lock(); defer { self.lock.unlock() }
            self.searches.append(query)
            if let failure = self.copyFailure { return (failure, nil) }
            if Self.store(query) == .dataProtection, !self.dataProtectionEntitled { return (errSecMissingEntitlement, nil) }
            if Self.store(query) == .dataProtection, self.failingDataProtectionCopies > 0 {
                self.failingDataProtectionCopies -= 1
                return (errSecInteractionNotAllowed, nil)
            }
            if Self.store(query) == .dataProtection, let failure = self.dataProtectionFailure { return (failure, nil) }
            guard let data = self.items[self.slot(query)] else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, data)
        }, add: { query in
            self.lock.lock(); defer { self.lock.unlock() }
            self.inserts.append(query)
            if let failure = self.addFailure { return failure }
            if Self.store(query) == .dataProtection, !self.dataProtectionEntitled { return errSecMissingEntitlement }
            if Self.store(query) == .dataProtection, let failure = self.dataProtectionFailure { return failure }
            if let existing = self.addsDuplicateOf {
                self.items[self.slot(query)] = existing
                return errSecDuplicateItem
            }
            guard self.items[self.slot(query)] == nil else { return errSecDuplicateItem }
            self.items[self.slot(query)] = query[kSecValueData as String] as? Data
            return errSecSuccess
        }, random: {
            var key = Data(count: 32)
            _ = key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
            return key
        }, access: {
            return self.accessAvailable ? self.access : nil
        }, dataProtectionEntitled: { _ in
            return self.dataProtectionEntitled
        })
    }
}

enum IntegrationDeviceKeys {
    static let environment: PasscodeEnvironment = {
        let environment = PasscodeEnvironment()
        try! environment.configure(PasscodeConfiguration(appGroupIdentifier: "org.telegram.synthetic-passcode-tests", processRole: .mainApp), privateAccessGroup: { "org.telegram.synthetic-passcode-tests" })
        return environment
    }()
    static var keychain = IntegrationDeviceKeychain()

    static func install(owner: Bool = true) {
        let keychain = IntegrationDeviceKeychain()
        self.keychain = keychain
        AppEncryptionParameters.setDeviceKeyProvider({ rootPath, create in
            return readDatabaseDeviceKey(rootPath: rootPath, create: create && owner, environment: environment, keychain: keychain.keychain)
        }, owner: owner)
    }

    static func uninstall() {
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
    }
}

final class WalletResetPrompts {
    var errors: [PasscodeCredentialSyncError] = []
}

final class ActualPasscodeHookIntegrationTests: XCTestCase {
    private var directory: URL!
    private var originalKey: Data!
    private var envelopeURL: URL {
        let current = directory.appendingPathComponent(".tempkeyEncrypted.v2")
        return FileManager.default.fileExists(atPath: current.path) ? current : directory.appendingPathComponent(".tempkeyEncrypted")
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: "org.telegram.synthetic-passcode-tests", processRole: .mainApp), privateAccessGroup: { "org.telegram.synthetic-passcode-tests" })
        PasscodeSession.setApplicationAvailable(true)
        IntegrationEnvironment.storage = IntegrationStorage()
        IntegrationEnvironment.store = PasscodeCredentialStore(storage: IntegrationEnvironment.storage, iterations: { PasscodeCrypto.minimumIterations })
        IntegrationEnvironment.preferences = IntegrationPreferences()
        IntegrationEnvironment.resetCount = 0
        appDelegate = nil
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("actual-passcode-hooks-\(UUID().uuidString)")
        ApiEnvironment.containerURL = directory
        configureDatabasePasscodeTransactions()
        IntegrationDeviceKeys.install()
        originalKey = try XCTUnwrap(AppEncryptionParameters(path: directory.path).decrypt()).key
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(".tempkeyEncrypted.v2")).prefix(8), Data("TGKEY003".utf8))
        installPasscodeUIHooks()
    }

    override func tearDownWithError() throws {
        IntegrationDeviceKeys.uninstall()
        PasscodeSession.setApplicationAvailable(false)
        appDelegate = nil
        ApiEnvironment.containerURL = nil
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private func operation(_ body: (@escaping PasscodeCredentialSyncCompletion) -> Void) -> Result<Void, PasscodeCredentialSyncError> {
        let completed = expectation(description: "hook completion on main queue")
        var value: Result<Void, PasscodeCredentialSyncError> = .failure(.failed)
        body { result in
            XCTAssertTrue(Thread.isMainThread)
            value = result
            completed.fulfill()
        }
        wait(for: [completed], timeout: 15)
        return value
    }

    private func succeeded(_ result: Result<Void, PasscodeCredentialSyncError>, file: StaticString = #filePath, line: UInt = #line) {
        if case let .failure(error) = result { XCTFail("unexpected failure: \(error)", file: file, line: line) }
    }

    private func rejected(_ result: Result<Void, PasscodeCredentialSyncError>, file: StaticString = #filePath, line: UInt = #line) {
        if case .success = result { XCTFail("unexpected success", file: file, line: line) }
    }

    private func failure(_ result: Result<Void, PasscodeCredentialSyncError>) -> PasscodeCredentialSyncError? {
        if case let .failure(error) = result { return error }
        return nil
    }

    private func recovering(current: String?, confirm: Bool, prompts: WalletResetPrompts, _ body: @escaping (@escaping PasscodeCredentialSyncCompletion) -> Void) -> Result<Void, PasscodeCredentialSyncError> {
        return operation { completion in
            PasscodeCredentialHooks.shared.recoveringWalletProtection(current: current, confirm: { error, decide in
                XCTAssertTrue(Thread.isMainThread)
                prompts.errors.append(error)
                decide(confirm)
            }, operation: body, completion: completion)
        }
    }

    private func makeWalletPasscodeWithoutDatabasePasscode() {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("2468", $0) })
        let encryption = AppEncryptionParameters(path: directory.path)
        encryption.applyPasscode("2468")
        XCTAssertTrue(encryption.change(AppEncryptionParameters.defaultKey()))
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPasscode())
        XCTAssertNotNil(try IntegrationEnvironment.store.protectionSettings().passcode)
    }

    private func makeWalletPasscodeMismatch() {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("2468", $0) })
        let encryption = AppEncryptionParameters(path: directory.path)
        encryption.applyPasscode("2468")
        XCTAssertTrue(encryption.change("5678"))
        XCTAssertEqual(decrypt("5678"), originalKey)
    }

    private func waitForManagedCredential() {
        let deadline = Date().addingTimeInterval(10)
        while !IntegrationEnvironment.preferences.bool(forKey: walletPasscodeCredentialManagedKey), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(IntegrationEnvironment.preferences.bool(forKey: walletPasscodeCredentialManagedKey))
    }

    private func decrypt(_ code: String? = nil) -> Data? {
        let encryption = AppEncryptionParameters(path: directory.path)
        if let code { encryption.applyPasscode(code) }
        return encryption.decrypt()?.key
    }

    func testInstallAndChangeRequestARotationThatTheNextVerifiedUnlockBegins() throws {
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).rotationRequested())
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let installed = AppEncryptionParameters(path: directory.path)
        installed.applyPasscode("1234")
        XCTAssertTrue(installed.rotationRequested())
        let unlocked = try XCTUnwrap(installed.decrypt())
        XCTAssertEqual(unlocked.key, originalKey)
        XCTAssertNil(unlocked.previousKey)

        let rotating = databaseKeyAfterUnlock(installed, unlocked: unlocked)
        XCTAssertEqual(rotating.previousKey, originalKey)
        XCTAssertEqual(rotating.previousSalt, unlocked.salt)
        XCTAssertNotEqual(rotating.key, originalKey)
        XCTAssertFalse(installed.rotationRequested())
        XCTAssertEqual(decrypt("1234"), rotating.key)
        XCTAssertNil(decrypt())

        let again = databaseKeyAfterUnlock(installed, unlocked: rotating)
        XCTAssertEqual(again.key, rotating.key)
        XCTAssertEqual(again.previousKey, originalKey)

        XCTAssertTrue(installed.finishRotation())
        let finished = try XCTUnwrap(installed.decrypt())
        XCTAssertEqual(finished.key, rotating.key)
        XCTAssertNil(finished.previousKey)
        XCTAssertEqual(databaseKeyAfterUnlock(installed, unlocked: finished).key, rotating.key)

        succeeded(operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "567890", $0) })
        let changed = AppEncryptionParameters(path: directory.path)
        changed.applyPasscode("567890")
        XCTAssertTrue(changed.rotationRequested())
        let second = databaseKeyAfterUnlock(changed, unlocked: try XCTUnwrap(changed.decrypt()))
        XCTAssertEqual(second.previousKey, rotating.key)
        XCTAssertNotEqual(second.key, rotating.key)
        XCTAssertTrue(changed.finishRotation())

        succeeded(operation { PasscodeCredentialHooks.shared.passcodeDisabled("567890", $0) })
        let disabled = AppEncryptionParameters(path: directory.path)
        XCTAssertEqual(disabled.decrypt()?.key, second.key)
        XCTAssertFalse(disabled.rotationRequested())
    }

    func testAPasscodeChangeDuringARotationKeepsThePreviousKeyAndRotatesAfterTheFinish() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let installed = AppEncryptionParameters(path: directory.path)
        installed.applyPasscode("1234")
        let rotating = databaseKeyAfterUnlock(installed, unlocked: try XCTUnwrap(installed.decrypt()))
        XCTAssertEqual(rotating.previousKey, originalKey)

        succeeded(operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "567890", $0) })
        let changed = AppEncryptionParameters(path: directory.path)
        changed.applyPasscode("567890")
        let unlocked = try XCTUnwrap(changed.decrypt())
        XCTAssertEqual(unlocked.key, rotating.key)
        XCTAssertEqual(unlocked.previousKey, originalKey)
        XCTAssertTrue(changed.rotationRequested())
        let kept = databaseKeyAfterUnlock(changed, unlocked: unlocked)
        XCTAssertEqual(kept.key, rotating.key)
        XCTAssertEqual(kept.previousKey, originalKey)
        XCTAssertFalse(changed.beginRotation())

        XCTAssertTrue(changed.finishRotation())
        XCTAssertTrue(changed.rotationRequested())
        let next = databaseKeyAfterUnlock(changed, unlocked: try XCTUnwrap(changed.decrypt()))
        XCTAssertEqual(next.previousKey, rotating.key)
        XCTAssertNotEqual(next.key, rotating.key)
    }

    func testUnlockWithoutARequestedRotationKeepsTheKey() throws {
        let encryption = AppEncryptionParameters(path: directory.path)
        let unlocked = try XCTUnwrap(encryption.decrypt())
        XCTAssertFalse(encryption.rotationRequested())
        let result = databaseKeyAfterUnlock(encryption, unlocked: unlocked)
        XCTAssertEqual(result.key, originalKey)
        XCTAssertNil(result.previousKey)
        XCTAssertEqual(decrypt(), originalKey)
    }

    func testActualInstallChangeDisableHooksPreserveDatabaseAndWalletKeys() throws {
        let walletKey = try IntegrationEnvironment.store.unprotectedSession(namespace: "wallet").withKey { $0 }
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt())
        XCTAssertEqual(try IntegrationEnvironment.store.verify("1234", scope: .resource(namespace: "wallet")).withKey { $0 }, walletKey)
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "567890", $0) })
        XCTAssertEqual(decrypt("567890"), originalKey)
        XCTAssertNil(decrypt("1234"))
        XCTAssertEqual(try IntegrationEnvironment.store.verify("567890", scope: .resource(namespace: "wallet")).withKey { $0 }, walletKey)
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeDisabled("567890", $0) })
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertNil(decrypt("567890"))
        XCTAssertEqual(try IntegrationEnvironment.store.unprotectedSession(namespace: "wallet").withKey { $0 }, walletKey)
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPasscode())
    }

    func testWrongCurrentCodeChangesNeitherDatabaseNorWalletCredential() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let before = try Data(contentsOf: envelopeURL)
        let credential = IntegrationEnvironment.storage.items["credential"]
        rejected(operation { PasscodeCredentialHooks.shared.passcodeChanged("0000", "5678", $0) })
        rejected(operation { PasscodeCredentialHooks.shared.passcodeDisabled("0000", $0) })
        XCTAssertEqual(try Data(contentsOf: envelopeURL), before)
        XCTAssertEqual(IntegrationEnvironment.storage.items["credential"], credential)
        XCTAssertEqual(decrypt("1234"), originalKey)
    }

    func testCredentialWriteFailureRollsBackInstallAndChange() throws {
        IntegrationEnvironment.storage.failCredentialWrite = true
        rejected(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertNil(decrypt("1234"))
        IntegrationEnvironment.storage.failCredentialWrite = false
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        IntegrationEnvironment.storage.failCredentialWrite = true
        rejected(operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "5678", $0) })
        IntegrationEnvironment.storage.failCredentialWrite = false
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt("5678"))
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
    }

    func testCommittedCredentialWithReportedWriteErrorStillCommitsDatabase() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        IntegrationEnvironment.storage.failAfterCredentialWrite = true
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "5678", $0) })
        IntegrationEnvironment.storage.failAfterCredentialWrite = false
        XCTAssertEqual(decrypt("5678"), originalKey)
        XCTAssertNil(decrypt("1234"))
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("5678", scope: .settings))
    }

    func testDisableFailurePreservesBothLocks() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        IntegrationEnvironment.storage.failCredentialWrite = true
        rejected(operation { PasscodeCredentialHooks.shared.passcodeDisabled("1234", $0) })
        IntegrationEnvironment.storage.failCredentialWrite = false
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt())
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).hasPasscode())
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
    }

    func testExistingLegacyDatabasePasscodeMigratesWalletWithoutLosingWalletKey() throws {
        let walletKey = try IntegrationEnvironment.store.unprotectedSession(namespace: "wallet").withKey { $0 }
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).change("2468"))
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeChanged("2468", "1357", $0) })
        XCTAssertEqual(decrypt("1357"), originalKey)
        XCTAssertEqual(try IntegrationEnvironment.store.verify("1357", scope: .resource(namespace: "wallet")).withKey { $0 }, walletKey)
    }

    func testMissingRootAndUninstalledHooksFailClosed() {
        ApiEnvironment.containerURL = nil
        rejected(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let defaults = PasscodeCredentialHooks()
        rejected(operation { defaults.passcodeInstalled("1234", $0) })
        rejected(operation { defaults.passcodeChanged("1234", "5678", $0) })
        rejected(operation { defaults.passcodeDisabled("1234", $0) })
    }

    func testReservedUnprotectedCodeIsNeverInstalled() {
        rejected(operation { PasscodeCredentialHooks.shared.passcodeInstalled(AppEncryptionParameters.defaultKey(), $0) })
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertNil(IntegrationEnvironment.storage.items["credential"])
    }

    func testAccountManagerReconcilesCommittedInstallAndDisableWithoutResettingAccounts() throws {
        let access = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false, isReadOnly: false)
        XCTAssertEqual(try access.resolve(nil, false), PostboxAccessChallengeData.none)
        XCTAssertNil(try access.resolve(PostboxAccessChallengeData.none, false))
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        XCTAssertEqual(try access.resolve(PostboxAccessChallengeData.none, false), .plaintextPassword(value: ""))
        XCTAssertNil(try access.resolve(.plaintextPassword(value: ""), false))
        XCTAssertNil(try access.resolve(.secured(id: "existing"), false))
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeDisabled("1234", $0) })
        XCTAssertEqual(try access.resolve(.plaintextPassword(value: ""), false), PostboxAccessChallengeData.none)
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(decrypt(), originalKey)
    }

    func testUnprotectedBootstrapPreservesBothLegacyChallengeKinds() throws {
        let access = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false, isReadOnly: false)
        for challenge in [PostboxAccessChallengeData.numericalPassword(value: "1234"), .plaintextPassword(value: "old password")] {
            XCTAssertNil(try access.resolve(challenge, false))
        }
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
    }

    func testLegacyStartupMigrationProtectsExistingKeyBeforeClearingEitherChallengeKind() throws {
        for challenge in [PostboxAccessChallengeData.numericalPassword(value: "1234"), .plaintextPassword(value: "old password")] {
            let encryption = AppEncryptionParameters(path: directory.path)
            XCTAssertTrue(migrateLegacyAccountPasscode(challenge, encryption: encryption))
            XCTAssertTrue(encryption.hasPasscode())
            XCTAssertEqual(encryption.decrypt()?.key, originalKey)
            XCTAssertNil(decrypt())
            XCTAssertTrue(encryption.change(AppEncryptionParameters.defaultKey()))
        }
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertNil(IntegrationEnvironment.storage.items["credential"])
    }

    func testFailedLegacyStartupMigrationPreservesChallengeAndKeyUntilRetry() throws {
        let challenge = PostboxAccessChallengeData.numericalPassword(value: "1234")
        let access = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false, isReadOnly: false)
        let encryption = AppEncryptionParameters(path: directory.path)
        let before = try Data(contentsOf: envelopeURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        XCTAssertFalse(migrateLegacyAccountPasscode(challenge, encryption: encryption))
        XCTAssertNil(try access.resolve(challenge, false))
        XCTAssertEqual(try Data(contentsOf: envelopeURL), before)
        XCTAssertEqual(encryption.decrypt()?.key, originalKey)
        XCTAssertFalse(encryption.hasPasscode())
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertTrue(migrateLegacyAccountPasscode(challenge, encryption: encryption))
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt())
    }

    func testStaleLegacyChallengeCannotReplaceAnAlreadyProtectedWrapper() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let challenge = PostboxAccessChallengeData.plaintextPassword(value: "stale password")
        let encryption = AppEncryptionParameters(path: directory.path)
        let before = try Data(contentsOf: envelopeURL)
        XCTAssertFalse(migrateLegacyAccountPasscode(challenge, encryption: encryption))
        encryption.applyPasscode("1234")
        XCTAssertTrue(migrateLegacyAccountPasscode(challenge, encryption: encryption))
        XCTAssertEqual(try Data(contentsOf: envelopeURL), before)
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt("stale password"))
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
    }

    func testReadOnlyLegacyUnlockRequiresCorrectCodeAndRetriesMigration() throws {
        let challenge = PostboxAccessChallengeData.numericalPassword(value: "1234")
        let encryption = AppEncryptionParameters(path: directory.path)
        encryption.applyPasscode("1234")
        XCTAssertNil(encryption.decrypt())
        let before = try Data(contentsOf: envelopeURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        for wrong in ["", "0000", AppEncryptionParameters.defaultKey()] {
            XCTAssertEqual(unlockLegacyPasscode(wrong, challenge: challenge, encryption: encryption), .rejected)
        }
        XCTAssertEqual(unlockLegacyPasscode("1234", challenge: challenge, encryption: encryption), .accepted(migrated: false))
        XCTAssertEqual(try Data(contentsOf: envelopeURL), before)
        XCTAssertEqual(encryption.decrypt()?.key, originalKey)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertEqual(unlockLegacyPasscode("1234", challenge: challenge, encryption: encryption), .accepted(migrated: true))
        waitForManagedCredential()
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt())
    }

    func testLegacyUnlockNeverAcceptsStaleChallengeForProtectedWrapper() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let encryption = AppEncryptionParameters(path: directory.path)
        let before = try Data(contentsOf: envelopeURL)
        let challenge = PostboxAccessChallengeData.plaintextPassword(value: "old password")
        XCTAssertEqual(unlockLegacyPasscode("old password", challenge: challenge, encryption: encryption), .rejected)
        XCTAssertEqual(try Data(contentsOf: envelopeURL), before)
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertNil(decrypt("old password"))
    }

    func testReadOnlyPlaintextLegacyProfileUnlocksWithoutCreatingOrReplacingKeys() throws {
        let original = try XCTUnwrap(AppEncryptionParameters(path: directory.path).decrypt())
        let payload = original.key + original.salt
        let legacyDirectory = directory.appendingPathComponent("legacy-profile")
        try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: false)
        let legacyKey = legacyDirectory.appendingPathComponent(".tempkey")
        try payload.write(to: legacyKey)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: legacyDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: legacyDirectory.path) }
        let encryption = AppEncryptionParameters(path: legacyDirectory.path)
        let challenge = PostboxAccessChallengeData.plaintextPassword(value: "old password")
        XCTAssertEqual(unlockLegacyPasscode("old password", challenge: challenge, encryption: encryption), .accepted(migrated: false))
        XCTAssertEqual(try Data(contentsOf: legacyKey), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDirectory.appendingPathComponent(".tempkeyEncrypted.v2").path))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: legacyDirectory.path)
        XCTAssertEqual(unlockLegacyPasscode("old password", challenge: challenge, encryption: encryption), .accepted(migrated: true))
        waitForManagedCredential()
        let migrated = try XCTUnwrap(encryption.decrypt())
        XCTAssertEqual(migrated.key + migrated.salt, payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyKey.path))
    }

    func testLegacyUnlockHookKeepsSharedAccessBeforeAndAfterMigration() throws {
        let retained = AppEncryptionParameters(path: directory.path)
        XCTAssertEqual(retained.decrypt()?.key, originalKey)
        appDelegate = IntegrationAppDelegate(encryption: retained)
        let preferences = IntegrationEnvironment.preferences
        let challenge = PostboxAccessChallengeData.numericalPassword(value: "1234")
        let candidate = AppEncryptionParameters(path: directory.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        XCTAssertEqual(unlockLegacyPasscode("1234", challenge: challenge, encryption: candidate), .accepted(migrated: false))
        PasscodeCredentialHooks.shared.passcodeUnlocked("1234", candidate)
        XCTAssertEqual(retained.decrypt()?.key, originalKey)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertEqual(unlockLegacyPasscode("1234", challenge: challenge, encryption: candidate), .accepted(migrated: true))
        XCTAssertNil(retained.decrypt())
        PasscodeCredentialHooks.shared.passcodeUnlocked("1234", candidate)
        XCTAssertEqual(retained.decrypt()?.key, originalKey)
        let deadline = Date().addingTimeInterval(10)
        while !preferences.bool(forKey: walletPasscodeCredentialManagedKey), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(preferences.bool(forKey: walletPasscodeCredentialManagedKey))
        XCTAssertNotNil(try IntegrationEnvironment.store.managedReference())
        XCTAssertTrue(retained.remove())
        XCTAssertEqual(decrypt(), originalKey)
    }

    func testUnlockHookWithUnresolvedJournalNeverReadsKeychainOnMain() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let retained = AppEncryptionParameters(path: directory.path)
        appDelegate = IntegrationAppDelegate(encryption: retained)
        retained.applyPasscode("1234")
        AppEncryptionParameters.setTransactionResolver { nil }
        XCTAssertFalse(retained.change("5678", credentialUpdate: { _ in true }))
        XCTAssertTrue(retained.hasPendingChange())
        let candidate = AppEncryptionParameters(path: directory.path)
        candidate.applyPasscode("5678")
        XCTAssertEqual(candidate.decrypt()?.key, originalKey)
        IntegrationEnvironment.preferences.set(false, forKey: walletPasscodeCredentialManagedKey)
        let lock = NSLock()
        var mainReads = 0
        var workerReads = 0
        AppEncryptionParameters.setTransactionResolver {
            lock.lock()
            if Thread.isMainThread { mainReads += 1 } else { workerReads += 1 }
            lock.unlock()
            return nil
        }
        PasscodeCredentialHooks.shared.passcodeUnlocked("5678", candidate)
        waitForManagedCredential()
        AppEncryptionParameters.setTransactionResolver { nil }
        lock.lock()
        let counts = (mainReads, workerReads)
        lock.unlock()
        XCTAssertEqual(counts.0, 0)
        XCTAssertGreaterThan(counts.1, 0)
        XCTAssertEqual(retained.decrypt()?.key, originalKey)
        XCTAssertTrue(retained.hasPendingChange())
    }

    func testLaunchCompletionWithUnresolvedJournalNeverReadsKeychainOnMain() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let encryption = AppEncryptionParameters(path: directory.path)
        encryption.applyPasscode("1234")
        IntegrationEnvironment.storage.failCredentialRead = true
        XCTAssertFalse(encryption.change("5678", credentialUpdate: { _ in true }))
        XCTAssertTrue(encryption.hasPendingChange())
        let candidate = AppEncryptionParameters(path: directory.path)
        candidate.applyPasscode("5678")
        XCTAssertEqual(candidate.decrypt()?.key, originalKey)
        let lock = NSLock()
        var mainReads = 0
        var workerReads = 0
        IntegrationEnvironment.storage.onCredentialRead = {
            lock.lock()
            if Thread.isMainThread { mainReads += 1 } else { workerReads += 1 }
            lock.unlock()
        }
        defer { IntegrationEnvironment.storage.onCredentialRead = nil }
        for challenge in [PostboxAccessChallengeData.numericalPassword(value: "1234"), .plaintextPassword(value: "1234")] {
            let completed = expectation(description: "launch UI continuation")
            var launches = 0
            runLaunchMetadataFixture(appEncryption: candidate, challenge: challenge) { updatedChallenge in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(updatedChallenge, .plaintextPassword(value: ""))
                launches += 1
                completed.fulfill()
            }
            wait(for: [completed], timeout: 10)
            XCTAssertEqual(launches, 1)
        }
        lock.lock()
        let counts = (mainReads, workerReads)
        lock.unlock()
        XCTAssertEqual(counts.0, 0)
        XCTAssertGreaterThan(counts.1, 0)
        XCTAssertEqual(candidate.decrypt()?.key, originalKey)
        XCTAssertTrue(candidate.hasPendingChange())
    }

    func testReadOnlyOrTemporaryBootstrapNeverResetsWalletSecrets() throws {
        for (temporary, readOnly) in [(true, false), (false, true), (true, true)] {
            let access = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("metadata-\(temporary)-\(readOnly)").path, isTemporary: temporary, isReadOnly: readOnly)
            try access.prepare(true)
        }
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
    }
    func testTransientMarkerReadFailurePreservesPendingCommittedCredentialForRecovery() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        IntegrationEnvironment.storage.hideAfterCredentialWrite = true
        let result = operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "5678", $0) }
        guard case .failure(.recoveryRequired) = result else { return XCTFail("pending commit needs a recovery-specific result") }
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).hasPendingChange())
        IntegrationEnvironment.storage.hideAfterCredentialWrite = false
        IntegrationEnvironment.storage.failCredentialRead = false
        XCTAssertEqual(decrypt("5678"), originalKey)
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("5678", scope: .settings))
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPendingChange())
    }

    func testInstallOverStaleWalletPasscodeIsDetectedAndRefusedWithoutConfirmation() throws {
        makeWalletPasscodeWithoutDatabasePasscode()
        let envelope = try Data(contentsOf: envelopeURL)
        let credential = IntegrationEnvironment.storage.items["credential"]
        for _ in 0 ..< 2 {
            XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1357", $0) }), .walletPasscodeWithoutDatabasePasscode)
        }
        let prompts = WalletResetPrompts()
        XCTAssertEqual(failure(recovering(current: nil, confirm: false, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeInstalled("1357", $0) }), .walletPasscodeWithoutDatabasePasscode)
        XCTAssertEqual(prompts.errors, [.walletPasscodeWithoutDatabasePasscode])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(try Data(contentsOf: envelopeURL), envelope)
        XCTAssertEqual(IntegrationEnvironment.storage.items["credential"], credential)
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPendingChange())
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertNil(decrypt("1357"))
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("2468", scope: .settings))
    }

    func testConfirmedWalletResetRecoversInstallOverStaleWalletPasscode() throws {
        makeWalletPasscodeWithoutDatabasePasscode()
        let prompts = WalletResetPrompts()
        succeeded(recovering(current: nil, confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeInstalled("1357", $0) })
        XCTAssertEqual(prompts.errors, [.walletPasscodeWithoutDatabasePasscode])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 1)
        XCTAssertEqual(decrypt("1357"), originalKey)
        XCTAssertNil(decrypt())
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1357", scope: .settings))
        XCTAssertThrowsError(try IntegrationEnvironment.store.verify("2468", scope: .settings))
        XCTAssertTrue(try IntegrationEnvironment.store.protectionSettings().enabled)
    }

    func testChangeAndDisableDetectWalletPasscodeMismatchWithoutTouchingEitherStore() throws {
        makeWalletPasscodeMismatch()
        let envelope = try Data(contentsOf: envelopeURL)
        let credential = IntegrationEnvironment.storage.items["credential"]
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.passcodeChanged("5678", "1357", $0) }), .walletPasscodeMismatch)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.passcodeDisabled("5678", $0) }), .walletPasscodeMismatch)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.passcodeChanged("0000", "1357", $0) }), .invalidCode)
        let prompts = WalletResetPrompts()
        XCTAssertEqual(failure(recovering(current: "5678", confirm: false, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeChanged("5678", "1357", $0) }), .walletPasscodeMismatch)
        XCTAssertEqual(failure(recovering(current: "5678", confirm: false, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeDisabled("5678", $0) }), .walletPasscodeMismatch)
        XCTAssertEqual(prompts.errors, [.walletPasscodeMismatch, .walletPasscodeMismatch])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(try Data(contentsOf: envelopeURL), envelope)
        XCTAssertEqual(IntegrationEnvironment.storage.items["credential"], credential)
        XCTAssertEqual(decrypt("5678"), originalKey)
        XCTAssertNil(decrypt("1357"))
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("2468", scope: .settings))
    }

    func testConfirmedWalletResetRecoversChangeAfterWalletPasscodeMismatch() throws {
        makeWalletPasscodeMismatch()
        let prompts = WalletResetPrompts()
        succeeded(recovering(current: "5678", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeChanged("5678", "1357", $0) })
        XCTAssertEqual(prompts.errors, [.walletPasscodeMismatch])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 1)
        XCTAssertEqual(decrypt("1357"), originalKey)
        XCTAssertNil(decrypt("5678"))
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1357", scope: .settings))
        XCTAssertThrowsError(try IntegrationEnvironment.store.verify("2468", scope: .settings))
    }

    func testConfirmedWalletResetRecoversDisableAfterWalletPasscodeMismatch() throws {
        makeWalletPasscodeMismatch()
        let prompts = WalletResetPrompts()
        succeeded(recovering(current: "5678", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeDisabled("5678", $0) })
        XCTAssertEqual(prompts.errors, [.walletPasscodeMismatch])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 1)
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPasscode())
        XCTAssertNil(try IntegrationEnvironment.store.protectionSettings().passcode)
        XCTAssertFalse(try IntegrationEnvironment.store.protectionSettings().enabled)
    }

    func testInSyncPasscodeFlowsNeverPromptOrResetWalletProtection() throws {
        let prompts = WalletResetPrompts()
        succeeded(recovering(current: nil, confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        succeeded(recovering(current: "1234", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeChanged("1234", "567890", $0) })
        XCTAssertEqual(failure(recovering(current: "0000", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeDisabled("0000", $0) }), .invalidCode)
        succeeded(recovering(current: "567890", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeDisabled("567890", $0) })
        XCTAssertEqual(prompts.errors, [])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(decrypt(), originalKey)
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPasscode())
    }

    func testWalletResetHookResetsOnlyAVerifiedDesync() throws {
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection("1234", $0) }), .invalidCode)
        succeeded(operation { PasscodeCredentialHooks.shared.resetWalletProtection(nil, $0) })
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let credential = IntegrationEnvironment.storage.items["credential"]
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection("0000", $0) }), .invalidCode)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection(AppEncryptionParameters.defaultKey(), $0) }), .invalidCode)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection(nil, $0) }), .failed)
        succeeded(operation { PasscodeCredentialHooks.shared.resetWalletProtection("1234", $0) })
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(IntegrationEnvironment.storage.items["credential"], credential)
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
    }

    func testWalletResetHookRefusesWhenTheWalletCredentialCannotBeChecked() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let credential = IntegrationEnvironment.storage.items["credential"]
        IntegrationEnvironment.storage.items["attempts"] = Data("damaged".utf8)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection("1234", $0) }), .failed)
        IntegrationEnvironment.storage.items.removeValue(forKey: "attempts")
        IntegrationEnvironment.storage.failCredentialRead = true
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection("1234", $0) }), .failed)
        IntegrationEnvironment.storage.failCredentialRead = false
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(IntegrationEnvironment.storage.items["credential"], credential)
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
    }

    func testWalletResetStillRecoversWhenDetectionStartsACooldown() throws {
        makeWalletPasscodeMismatch()
        for _ in 0 ..< 5 {
            XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.passcodeChanged("5678", "1357", $0) }), .walletPasscodeMismatch)
        }
        let prompts = WalletResetPrompts()
        succeeded(recovering(current: "5678", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeChanged("5678", "1357", $0) })
        XCTAssertEqual(prompts.errors, [.walletPasscodeMismatch])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 1)
        XCTAssertEqual(decrypt("1357"), originalKey)
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1357", scope: .settings))
    }

    func testUndecidedPasscodeChangeIsReportedAsRecoveryRatherThanWalletDesync() throws {
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        let credential = IntegrationEnvironment.storage.items["credential"]
        AppEncryptionParameters.setTransactionResolver { nil }
        defer { configureDatabasePasscodeTransactions() }
        let encryption = AppEncryptionParameters(path: directory.path)
        encryption.applyPasscode("1234")
        XCTAssertFalse(encryption.change("5678", credentialUpdate: { _ in true }))
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).hasPendingChange())
        XCTAssertEqual(decrypt("5678"), originalKey)
        let prompts = WalletResetPrompts()
        XCTAssertEqual(failure(recovering(current: "5678", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeChanged("5678", "1357", $0) }), .recoveryRequired)
        XCTAssertEqual(failure(recovering(current: "5678", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeDisabled("5678", $0) }), .recoveryRequired)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection("5678", $0) }), .recoveryRequired)
        XCTAssertEqual(failure(operation { PasscodeCredentialHooks.shared.resetWalletProtection(nil, $0) }), .recoveryRequired)
        XCTAssertEqual(prompts.errors, [])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
        XCTAssertEqual(IntegrationEnvironment.storage.items["credential"], credential)
        configureDatabasePasscodeTransactions()
        XCTAssertEqual(decrypt("1234"), originalKey)
        XCTAssertFalse(AppEncryptionParameters(path: directory.path).hasPendingChange())
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
    }

    func testWalletRecoveryPromptsAndResetsAtMostOnce() {
        var hooks = PasscodeCredentialHooks()
        var resets = 0
        var attempts = 0
        hooks.resetWalletProtection = { current, completion in
            XCTAssertEqual(current, "1234")
            resets += 1
            completion(.success(()))
        }
        let prompts = WalletResetPrompts()
        let result = operation { completion in
            hooks.recoveringWalletProtection(current: "1234", confirm: { error, decide in
                prompts.errors.append(error)
                decide(true)
            }, operation: { completion in
                attempts += 1
                completion(.failure(.walletPasscodeMismatch))
            }, completion: completion)
        }
        XCTAssertEqual(failure(result), .failed)
        XCTAssertEqual(prompts.errors, [.walletPasscodeMismatch])
        XCTAssertEqual(resets, 1)
        XCTAssertEqual(attempts, 2)

        hooks.resetWalletProtection = { _, completion in
            resets += 1
            completion(.failure(.invalidCode))
        }
        let refused = operation { completion in
            hooks.recoveringWalletProtection(current: "1234", confirm: { _, decide in decide(true) }, operation: { completion in
                attempts += 1
                completion(.failure(.walletPasscodeWithoutDatabasePasscode))
            }, completion: completion)
        }
        XCTAssertEqual(failure(refused), .invalidCode)
        XCTAssertEqual(resets, 2)
        XCTAssertEqual(attempts, 3)
    }

    func testLegacyUnlockMigrationAdoptsTheWalletCredentialForThatCode() throws {
        let challenge = PostboxAccessChallengeData.numericalPassword(value: "1234")
        let encryption = AppEncryptionParameters(path: directory.path)
        XCTAssertEqual(unlockLegacyPasscode("1234", challenge: challenge, encryption: encryption), .accepted(migrated: true))
        waitForManagedCredential()
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1234", scope: .settings))
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeChanged("1234", "5678", $0) })
        XCTAssertEqual(decrypt("5678"), originalKey)
        XCTAssertEqual(IntegrationEnvironment.resetCount, 0)
    }

    func testLegacyUnlockOverStaleWalletPasscodeIsRecoverableFromSettings() throws {
        makeWalletPasscodeWithoutDatabasePasscode()
        let challenge = PostboxAccessChallengeData.plaintextPassword(value: "old password")
        let encryption = AppEncryptionParameters(path: directory.path)
        IntegrationEnvironment.preferences.set(false, forKey: walletPasscodeCredentialManagedKey)
        XCTAssertEqual(unlockLegacyPasscode("old password", challenge: challenge, encryption: encryption), .accepted(migrated: true))
        waitForManagedCredential()
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("2468", scope: .settings))
        let prompts = WalletResetPrompts()
        succeeded(recovering(current: "old password", confirm: true, prompts: prompts) { PasscodeCredentialHooks.shared.passcodeChanged("old password", "1357", $0) })
        XCTAssertEqual(prompts.errors, [.walletPasscodeMismatch])
        XCTAssertEqual(IntegrationEnvironment.resetCount, 1)
        XCTAssertEqual(decrypt("1357"), originalKey)
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1357", scope: .settings))
    }

    func testAccessChallengeKeepsItsStateWhenTheDeviceKeyFlickers() throws {
        let challenge = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false, isReadOnly: false)
        IntegrationDeviceKeys.keychain.failingDataProtectionCopies = 2
        XCTAssertNil(try challenge.resolve(PostboxAccessChallengeData.none, true))
        XCTAssertEqual(IntegrationDeviceKeys.keychain.failingDataProtectionCopies, 0)
        XCTAssertNil(try challenge.resolve(PostboxAccessChallengeData.none, true))
        XCTAssertEqual(try challenge.resolve(PostboxAccessChallengeData.plaintextPassword(value: ""), true), PostboxAccessChallengeData.none)
    }

    func testDamagedDeviceKeyItemReachesTheAppAsItsOwnStatus() throws {
        let account = databaseDeviceKeyAccount(rootPath: directory.path)
        XCTAssertNotNil(IntegrationDeviceKeys.keychain.value(service: databaseDeviceKeyService, account: account))
        IntegrationDeviceKeys.keychain.set(Data(repeating: 2, count: 31), service: databaseDeviceKeyService, account: account)
        let encryption = AppEncryptionParameters(path: directory.path)
        XCTAssertNil(encryption.decrypt())
        XCTAssertEqual(encryption.status(), .deviceKeyDamaged)
        XCTAssertTrue(IntegrationDeviceKeys.keychain.inserts.count <= 1)
        XCTAssertEqual(IntegrationDeviceKeys.keychain.value(service: databaseDeviceKeyService, account: account), Data(repeating: 2, count: 31))
        let challenge = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false, isReadOnly: false)
        XCTAssertNil(try challenge.resolve(PostboxAccessChallengeData.none, true))
    }

    func testAccessChallengeKeepsItsStateWhileTheDeviceKeyIsUnavailable() throws {
        let challenge = makeAccountManagerAccessChallenge(basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false, isReadOnly: false)
        XCTAssertNil(try challenge.resolve(PostboxAccessChallengeData.none, true))
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        XCTAssertTrue(AppEncryptionParameters(path: directory.path).hasPasscode())
        XCTAssertNil(try challenge.resolve(PostboxAccessChallengeData.none, true))
        XCTAssertNil(try challenge.resolve(nil, true))
        IntegrationDeviceKeys.keychain.copyFailure = nil
        XCTAssertNil(try challenge.resolve(PostboxAccessChallengeData.none, true))
        succeeded(operation { PasscodeCredentialHooks.shared.passcodeInstalled("1234", $0) })
        XCTAssertEqual(try challenge.resolve(PostboxAccessChallengeData.none, true), .plaintextPassword(value: ""))
    }

    func testReservedPasscodeFailureReportsInvalidCode() {
        let result = operation { PasscodeCredentialHooks.shared.passcodeInstalled(AppEncryptionParameters.defaultKey(), $0) }
        guard case let .failure(error) = result else { return XCTFail("reserved passcode accepted") }
        XCTAssertEqual(error, .invalidCode)
    }

}

final class DatabaseDeviceKeyProviderTests: XCTestCase {
    private let root = "/synthetic/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/beta"
    private let group = "org.telegram.synthetic-passcode-tests"

    private func scopedEnvironment() throws -> PasscodeEnvironment {
        let environment = PasscodeEnvironment()
        try environment.configure(PasscodeConfiguration(appGroupIdentifier: group, processRole: .appExtension, keychainScope: "debug"))
        return environment
    }

    func testQueryUsesTheSharedDataProtectionKeychainAndAProfileItem() throws {
        let keychain = IntegrationDeviceKeychain()
        let created = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(created.status, .available)
        XCTAssertEqual(created.key?.count, 32)
        XCTAssertEqual(keychain.value(service: "org.telegram.database.device-key.v1", account: "profile.beta"), created.key)
        let insert = try XCTUnwrap(keychain.inserts.first)
        XCTAssertEqual(keychain.inserts.count, 1)
        XCTAssertEqual(insert[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertEqual(insert[kSecAttrAccessGroup as String] as? String, group)
        XCTAssertEqual(insert[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(insert[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlock as String)
        XCTAssertEqual(insert[kSecClass as String] as? String, kSecClassGenericPassword as String)
        for search in keychain.searches {
            if search[kSecUseDataProtectionKeychain as String] as? Bool == true {
                XCTAssertEqual(search[kSecAttrAccessGroup as String] as? String, group)
            } else {
                XCTAssertEqual(search[kSecUseDataProtectionKeychain as String] as? Bool, false)
                XCTAssertNil(search[kSecAttrAccessGroup as String])
            }
            XCTAssertEqual(search[kSecAttrSynchronizable as String] as? Bool, false)
            XCTAssertEqual(search[kSecAttrAccount as String] as? String, "profile.beta")
        }
        let again = readDatabaseDeviceKey(rootPath: root + "/", create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(again.key, created.key)
        XCTAssertEqual(keychain.inserts.count, 1)
        let other = readDatabaseDeviceKey(rootPath: "/synthetic/stable", create: false, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(other.status, .missing)
    }

    func testDebugScopeKeepsItsOwnDeviceKeyOutsideWalletAndPasscodeNames() throws {
        let keychain = IntegrationDeviceKeychain()
        let scoped = try scopedEnvironment()
        let release = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: scoped, keychain: keychain.keychain).status, .missing)
        let debug = readDatabaseDeviceKey(rootPath: root, create: true, environment: scoped, keychain: keychain.keychain)
        XCTAssertNotNil(keychain.value(service: "org.telegram.scoped.debug/org.telegram.database.device-key.v1", account: "profile.beta"))
        XCTAssertNotEqual(release.key, debug.key)
        for service in [databaseDeviceKeyService, PasscodeKeychainScope.service(databaseDeviceKeyService, environment: scoped)] {
            XCTAssertFalse(service.hasPrefix(PasscodeKeychainScope.service("org.telegram.ton-wallet.", environment: IntegrationDeviceKeys.environment)))
            XCTAssertFalse(service.hasPrefix(PasscodeKeychainScope.service("org.telegram.ton-wallet.", environment: scoped)))
            XCTAssertNotEqual(service, PasscodeKeychainScope.service(PasscodeKeychainScope.legacyPasscodeService, environment: scoped))
            XCTAssertNotEqual(service, PasscodeKeychainScope.legacyPasscodeService)
        }
    }

    func testEntitlementLookupFailureDoesNotPersistForTheProcess() throws {
        let cache = DatabaseDeviceKeychain.Entitlements()
        IntegrationEntitlements.values = [:]
        XCTAssertFalse(try cache.entitled("synthetic-group"))
        IntegrationEntitlements.values = ["keychain-access-groups": ["synthetic-group"]]
        XCTAssertTrue(try cache.entitled("synthetic-group"))
        IntegrationEntitlements.values = [:]
        XCTAssertTrue(try cache.entitled("synthetic-group"))
    }

    func testEntitlementInspectionFailureKeepsRecoveryRetryableWithoutCreatingAKey() {
        defer {
            IntegrationEntitlements.failingNames = []
            IntegrationEntitlements.taskAvailable = true
            IntegrationEntitlements.values = [:]
        }
        for failure in ["task", "keychain-access-groups", "com.apple.application-identifier", "application-identifier", "com.apple.security.application-groups"] {
            let cache = DatabaseDeviceKeychain.Entitlements()
            let keychain = IntegrationDeviceKeychain()
            let key = Data(repeating: 13, count: 32)
            keychain.set(key, service: databaseDeviceKeyService, account: "profile.beta")
            var provider = keychain.keychain
            provider.dataProtectionEntitled = cache.entitled
            IntegrationEntitlements.values = failure == "com.apple.security.application-groups" ? ["com.apple.application-identifier": "synthetic.identifier"] : [:]
            IntegrationEntitlements.failingNames = [failure]
            IntegrationEntitlements.taskAvailable = failure != "task"
            for create in [false, true] {
                Logger.messages = []
                XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: create, environment: IntegrationDeviceKeys.environment, keychain: provider).status, .unavailable, failure)
                XCTAssertTrue(keychain.inserts.isEmpty, failure)
                XCTAssertEqual(Logger.messages, [failure == "task" ? "DatabaseKey: entitlement task unavailable" : "DatabaseKey: entitlement \(failure) status \(errSecNotAvailable)"])
            }
            IntegrationEntitlements.failingNames = []
            IntegrationEntitlements.taskAvailable = true
            IntegrationEntitlements.values = ["keychain-access-groups": [group]]
            XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: IntegrationDeviceKeys.environment, keychain: provider).key, key, failure)
        }
    }

    func testShareInstallsLoggerBeforeItsFirstMetadataProbe() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PASSCODE_INTEGRATION_ROOT"]!)
        let source = try String(contentsOf: root.appendingPathComponent("TelegramShare/ShareViewController.swift"))
        let load = try XCTUnwrap(source.range(of: "override func viewDidLoad()"))
        let end = try XCTUnwrap(source.range(of: "private func refuseAccountsMetadata"))
        let body = String(source[load.lowerBound..<end.lowerBound])
        let install = try XCTUnwrap(body.range(of: "Logger.setSharedLogger(logger)"))
        let probe = try XCTUnwrap(body.range(of: "self.openAccountsMetadataAndLaunch(containerUrl: containerUrl)"))
        XCTAssertLessThan(install.lowerBound, probe.lowerBound)
        XCTAssertTrue(body.contains("logger.logToFile = true"))
    }

    func testSharedAccessGroupFailureRecoversAfterConfiguration() throws {
        let environment = PasscodeEnvironment()
        let keychain = IntegrationDeviceKeychain()
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: environment, keychain: keychain.keychain).status, .unavailable)
        try environment.configure(PasscodeConfiguration(appGroupIdentifier: "org.telegram.synthetic-passcode-tests", processRole: .appExtension))
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: environment, keychain: keychain.keychain).status, .missing)
    }

    func testFailedAddLogDoesNotContainTheGeneratedSecret() {
        Logger.messages = []
        let keychain = IntegrationDeviceKeychain()
        keychain.addFailure = errSecAuthFailed
        XCTAssertEqual(readDatabaseDeviceKey(service: "secret-service", account: "secret-account", accessGroup: "secret-group", create: true, keychain: keychain.keychain).status, .unavailable)
        XCTAssertEqual(Logger.messages, ["DatabaseKey: keychain add data-protection status -25293"])
    }

    func testProviderLogsOnlyOperationStoreAndExactStatus() {
        for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecNotAvailable, errSecMissingEntitlement, errSecDecode, OSStatus(-12345)] {
            Logger.messages = []
            let keychain = IntegrationDeviceKeychain()
            keychain.copyFailure = status
            XCTAssertEqual(readDatabaseDeviceKey(service: "secret-service", account: "secret-account", accessGroup: "secret-group", create: true, keychain: keychain.keychain).status, .unavailable)
            XCTAssertEqual(Set(Logger.messages), Set([
                "DatabaseKey: keychain read data-protection status \(status)",
                "DatabaseKey: keychain read file status \(status)"
            ]))
            XCTAssertTrue(keychain.inserts.isEmpty)
        }
    }

    func testStatusMappingNeverOverwritesAnExistingKey() {
        let keychain = IntegrationDeviceKeychain()
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .missing)
        XCTAssertTrue(keychain.inserts.isEmpty)
        keychain.copyFailure = errSecInteractionNotAllowed
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .unavailable)
        keychain.copyFailure = errSecMissingEntitlement
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .unavailable)
        XCTAssertTrue(keychain.inserts.isEmpty)
        keychain.copyFailure = nil
        keychain.set(Data(repeating: 1, count: 16), service: databaseDeviceKeyService, account: "profile.beta")
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .damaged)
        XCTAssertTrue(keychain.inserts.isEmpty)
        XCTAssertEqual(keychain.value(service: databaseDeviceKeyService, account: "profile.beta"), Data(repeating: 1, count: 16))
        keychain.set(nil, service: databaseDeviceKeyService, account: "profile.beta")
        keychain.addFailure = errSecInteractionNotAllowed
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .unavailable)
        keychain.addFailure = nil
        let racing = Data(repeating: 9, count: 32)
        keychain.addsDuplicateOf = racing
        let raced = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(raced.status, .available)
        XCTAssertEqual(raced.key, racing)
    }

    func testUnentitledBuildUsesLoginKeychainTrustingTheAppAndExtension() throws {
        let keychain = IntegrationDeviceKeychain()
        keychain.dataProtectionEntitled = false
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .missing)
        XCTAssertTrue(keychain.inserts.isEmpty)
        let created = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(created.status, .available)
        XCTAssertEqual(keychain.inserts.count, 1)
        let insert = try XCTUnwrap(keychain.inserts.first)
        XCTAssertEqual(insert[kSecUseDataProtectionKeychain as String] as? Bool, false)
        XCTAssertTrue(insert[kSecAttrAccess as String] as AnyObject? === keychain.access)
        XCTAssertNil(insert[kSecAttrAccessGroup as String])
        XCTAssertNil(insert[kSecAttrAccessible as String])
        XCTAssertEqual(insert[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(insert[kSecAttrService as String] as? String, databaseDeviceKeyService)
        XCTAssertEqual(insert[kSecAttrAccount as String] as? String, "profile.beta")
        XCTAssertEqual(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file), created.key)
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .dataProtection))
        let again = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(again.key, created.key)
        XCTAssertEqual(keychain.inserts.count, 1)
        XCTAssertEqual(keychain.searches(in: .dataProtection), 0)
    }

    func testEntitledBuildTreatsMissingEntitlementAsUnavailableAndNeverUsesTheLoginKeychainForCreation() {
        let keychain = IntegrationDeviceKeychain()
        keychain.dataProtectionFailure = errSecMissingEntitlement
        for _ in 0 ..< 2 {
            XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .unavailable)
        }
        XCTAssertTrue(keychain.inserts.isEmpty)
        XCTAssertEqual(keychain.searches(in: .dataProtection), 2)
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
        keychain.dataProtectionFailure = nil
        let created = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(created.status, .available)
        XCTAssertEqual(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .dataProtection), created.key)
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
    }

    func testDataProtectionEntitlementIsReadFromTheSignature() {
        let group = "6N38VWS5BX.ru.keepcoder.Telegram"
        func entitled(_ values: [String: Any]) -> Bool {
            return databaseDeviceKeyDataProtectionEntitled(accessGroup: group, entitlement: { values[$0] })
        }
        XCTAssertFalse(entitled([:]))
        XCTAssertFalse(entitled(["com.apple.security.application-groups": [group, group + ".TelegramShare"]]))
        XCTAssertTrue(entitled(["keychain-access-groups": [group, "6N38VWS5BX.ru.keepcoder.TelegramShare"]]))
        XCTAssertFalse(entitled(["keychain-access-groups": ["6N38VWS5BX.ru.keepcoder.TelegramShare"]]))
        XCTAssertTrue(entitled(["com.apple.application-identifier": "6N38VWS5BX.ru.keepcoder.Telegram.TelegramShare", "com.apple.security.application-groups": [group]]))
        XCTAssertTrue(entitled(["application-identifier": "6N38VWS5BX.ru.keepcoder.Telegram", "com.apple.security.application-groups": [group]]))
        XCTAssertFalse(entitled(["com.apple.application-identifier": "6N38VWS5BX.ru.keepcoder.Telegram"]))
        XCTAssertFalse(entitled(["com.apple.application-identifier": "", "com.apple.security.application-groups": [group]]))
    }

    func testMissingEntitlementWithoutAppAccessListCreatesNothing() {
        let keychain = IntegrationDeviceKeychain()
        keychain.dataProtectionEntitled = false
        keychain.accessAvailable = false
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .unavailable)
        XCTAssertTrue(keychain.inserts.isEmpty)
    }

    func testDataProtectionKeychainIsPreferredWhenAvailable() throws {
        let keychain = IntegrationDeviceKeychain()
        let created = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(keychain.inserts.count, 1)
        XCTAssertEqual(try XCTUnwrap(keychain.inserts.first)[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertNil(try XCTUnwrap(keychain.inserts.first)[kSecAttrAccess as String])
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
        let searchesInFile = keychain.searches(in: .file)
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).key, created.key)
        XCTAssertEqual(keychain.searches(in: .file), searchesInFile)
        keychain.set(Data(repeating: 4, count: 32), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).key, created.key)
    }

    func testKeyInLoginKeychainIsUsedWhenDataProtectionWorksAndNothingIsCreated() {
        let keychain = IntegrationDeviceKeychain()
        let existing = Data(repeating: 3, count: 32)
        keychain.set(existing, service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        let read = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(read.status, .available)
        XCTAssertEqual(read.key, existing)
        XCTAssertTrue(keychain.inserts.isEmpty)
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .dataProtection))
    }

    func testDamagedLoginKeychainItemIsReportedAndNeverReplacedInEitherStore() {
        let keychain = IntegrationDeviceKeychain()
        keychain.dataProtectionEntitled = false
        keychain.set(Data(repeating: 1, count: 8), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .damaged)
        keychain.dataProtectionEntitled = true
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .damaged)
        XCTAssertTrue(keychain.inserts.isEmpty)
        XCTAssertEqual(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file), Data(repeating: 1, count: 8))
    }

    func testDuplicateRaceInLoginKeychainReadsTheWinner() {
        let keychain = IntegrationDeviceKeychain()
        keychain.dataProtectionEntitled = false
        let winner = Data(repeating: 8, count: 32)
        keychain.addsDuplicateOf = winner
        let read = readDatabaseDeviceKey(rootPath: root, create: true, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain)
        XCTAssertEqual(read.status, .available)
        XCTAssertEqual(read.key, winner)
        XCTAssertEqual(keychain.inserts.count, 1)
    }

    func testAccessListTrustsTheContainingAppAndItsShareExtension() {
        let app = URL(fileURLWithPath: "/Applications/Telegram.app")
        let expected = ["/Applications/Telegram.app", "/Applications/Telegram.app/Contents/PlugIns/TelegramShare.appex"]
        XCTAssertEqual(databaseDeviceKeyTrustedPaths(bundleURL: app), expected)
        XCTAssertEqual(databaseDeviceKeyTrustedPaths(bundleURL: app.appendingPathComponent("Contents/PlugIns/TelegramShare.appex")), expected)
        XCTAssertNil(databaseDeviceKeyAccess(bundleURL: FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).app")))
    }

    func testUnconfiguredEnvironmentIsUnavailable() {
        let keychain = IntegrationDeviceKeychain()
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: true, environment: PasscodeEnvironment(), keychain: keychain.keychain).status, .unavailable)
        XCTAssertTrue(keychain.searches.isEmpty)
        XCTAssertTrue(keychain.inserts.isEmpty)
    }

    func testExtensionProviderNeverCreatesTheDeviceKey() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("device-key-extension-\(UUID().uuidString)")
        defer {
            IntegrationDeviceKeys.uninstall()
            try? FileManager.default.removeItem(at: directory)
        }
        IntegrationDeviceKeys.install(owner: false)
        XCTAssertNotNil(AppEncryptionParameters(path: directory.path).decrypt())
        XCTAssertTrue(IntegrationDeviceKeys.keychain.inserts.isEmpty)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(".tempkeyEncrypted.v2")).prefix(8), Data("TGKEY002".utf8))
    }
}

final class AccountsMetadataAccessTests: XCTestCase {
    private let states: [ValueBoxDatabaseKeyState] = [.missing, .plaintext, .current, .previous, .unreadable, .unavailable(5)]

    func testPlaintextMetadataWaitsForTheEnvelopeBeforeOpeningAndCachingAManager() {
        for status in [AppEncryptionStatus.deviceKeyUnavailable, .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged] {
            XCTAssertEqual(accountsMetadataAccess(deviceKey: .unavailable, database: .plaintext, guardDatabase: .missing, owner: true, deviceKeyVerified: { false }, plaintextEnvelopeStatus: { status }), .blocked(status))
        }
        for status in [AppEncryptionStatus.ok, .wrongPasscode, .recoveryPending] {
            XCTAssertEqual(accountsMetadataAccess(deviceKey: .unavailable, database: .plaintext, guardDatabase: .missing, owner: true, deviceKeyVerified: { false }, plaintextEnvelopeStatus: { status }), .plaintext)
        }
        XCTAssertEqual(accountsMetadataAccess(deviceKey: .available, database: .plaintext, guardDatabase: .missing, owner: true, deviceKeyVerified: { false }, plaintextEnvelopeStatus: { XCTFail("Available keys keep the existing fast path"); return .ok }), .encrypted)
    }

    private func isUnavailable(_ state: ValueBoxDatabaseKeyState) -> Bool {
        if case .unavailable = state { return true }
        return false
    }

    func testAnAvailableDeviceKeyOpensOnlyDatabasesItProvablyOpensOrTheOwnerMayRecreate() {
        for owner in [true, false] {
            for verified in [true, false] {
                for database in states {
                    for guardDatabase in states {
                        var verifications = 0
                        let access = accountsMetadataAccess(deviceKey: .available, database: database, guardDatabase: guardDatabase, owner: owner, deviceKeyVerified: {
                            verifications += 1
                            return verified
                        })
                        let pair = [database, guardDatabase]
                        let context = "\(pair) owner \(owner) verified \(verified)"
                        if pair.contains(where: isUnavailable) {
                            XCTAssertEqual(access, .blocked(.databaseUnavailable), context)
                        } else if pair.allSatisfy({ $0 == .missing || $0 == .plaintext || $0 == .current }) {
                            XCTAssertEqual(access, .encrypted, context)
                            XCTAssertEqual(verifications, 0, context)
                        } else if owner && verified {
                            XCTAssertEqual(access, .encrypted, context)
                        } else {
                            XCTAssertEqual(access, .blocked(.deviceKeyMismatch), context)
                        }
                    }
                }
            }
        }
    }

    func testWithoutTheDeviceKeyOnlyPlaintextOrMissingDatabasesOpen() {
        let expected: [(DatabaseDeviceKeyStatus, AppEncryptionStatus)] = [(.unavailable, .deviceKeyUnavailable), (.missing, .deviceKeyMissing), (.damaged, .deviceKeyDamaged)]
        for (deviceKey, blocked) in expected {
            for database in states {
                for guardDatabase in states {
                    let access = accountsMetadataAccess(deviceKey: deviceKey, database: database, guardDatabase: guardDatabase, owner: true, deviceKeyVerified: { true })
                    let pair = [database, guardDatabase]
                    if pair.contains(where: isUnavailable) {
                        XCTAssertEqual(access, .blocked(.databaseUnavailable), "\(deviceKey.rawValue) \(pair)")
                    } else if pair.allSatisfy({ $0 == .missing || $0 == .plaintext }) {
                        XCTAssertEqual(access, .plaintext, "\(deviceKey.rawValue) \(pair)")
                    } else {
                        XCTAssertEqual(access, .blocked(blocked), "\(deviceKey.rawValue) \(pair)")
                    }
                }
            }
        }
    }

    func testOnlyAV3EnvelopeThatTheDeviceKeyOpensVerifiesIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("metadata-verification-\(UUID().uuidString)").path
        defer {
            IntegrationDeviceKeys.uninstall()
            try? FileManager.default.removeItem(atPath: directory)
        }
        IntegrationDeviceKeys.uninstall()
        XCTAssertNotNil(AppEncryptionParameters(path: directory).decrypt())
        XCTAssertFalse(databaseEnvelopeVerifiesDeviceKey(rootPath: directory, status: .ok))
        IntegrationDeviceKeys.install()
        let encryption = AppEncryptionParameters(path: directory)
        XCTAssertNotNil(encryption.decrypt())
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: directory + "/.tempkeyEncrypted.v2")).prefix(8), Data("TGKEY003".utf8))
        XCTAssertTrue(databaseEnvelopeVerifiesDeviceKey(rootPath: directory, status: AppEncryptionParameters(path: directory).status()))
        let other = IntegrationDeviceKeychain()
        AppEncryptionParameters.setDeviceKeyProvider({ rootPath, _ in
            return readDatabaseDeviceKey(rootPath: rootPath, create: true, environment: IntegrationDeviceKeys.environment, keychain: other.keychain)
        }, owner: true)
        let mismatched = AppEncryptionParameters(path: directory).status()
        XCTAssertEqual(mismatched, .deviceKeyMismatch)
        XCTAssertFalse(databaseEnvelopeVerifiesDeviceKey(rootPath: directory, status: mismatched))
        for status: AppEncryptionStatus in [.deviceKeyUnavailable, .deviceKeyMissing, .deviceKeyDamaged, .damaged, .databaseUnavailable] {
            XCTAssertFalse(databaseEnvelopeVerifiesDeviceKey(rootPath: directory, status: status))
        }
        XCTAssertFalse(databaseEnvelopeVerifiesDeviceKey(rootPath: directory + "/missing", status: .ok))
    }
}

final class ColdStartLaunchFlowTests: XCTestCase {
    private var directory: String!
    private var metadata: [AppEncryptionStatus] = []
    private var metadataOpened = false
    private var launches: [DeviceSpecificEncryptionParameters] = []
    private var launchResult: AppEncryptionStatus = .ok
    private var accepted: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        try PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: "org.telegram.synthetic-passcode-tests", processRole: .mainApp), privateAccessGroup: { "org.telegram.synthetic-passcode-tests" })
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cold-start-flow-\(UUID().uuidString)").path
        configureDatabasePasscodeTransactions()
        IntegrationDeviceKeys.install()
        metadata = []
        metadataOpened = false
        launches = []
        launchResult = .ok
        accepted = []
    }

    override func tearDownWithError() throws {
        IntegrationDeviceKeys.uninstall()
        try? FileManager.default.removeItem(atPath: directory)
        try super.tearDownWithError()
    }

    private func flow(_ encryption: AppEncryptionParameters) -> ColdStartLaunchFlow {
        return ColdStartLaunchFlow(encryption: encryption, openAccountsMetadata: { [unowned self] in
            if self.metadataOpened {
                return .ok
            }
            let status = self.metadata.isEmpty ? .ok : self.metadata.removeFirst()
            self.metadataOpened = status == .ok
            return status
        }, launch: { [unowned self] unlocked in
            self.launches.append(unlocked)
            return self.launchResult
        }, passcodeAccepted: { [unowned self] code in
            self.accepted.append(code)
        })
    }

    private func protect(_ code: String) -> Data {
        let encryption = AppEncryptionParameters(path: directory)
        let key = encryption.decrypt()!.key
        XCTAssertTrue(encryption.change(code))
        return key
    }

    func testAnUnprotectedProfileLaunchesWithoutInputOnceTheMetadataOpens() {
        let key = AppEncryptionParameters(path: directory).decrypt()!.key
        metadata = [.deviceKeyUnavailable, .databaseUnavailable]
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertTrue(launches.isEmpty)
        XCTAssertEqual(flow.initialStatus(), .databaseUnavailable)
        XCTAssertEqual(flow.check("1234"), .ok)
        XCTAssertEqual(launches.map { $0.key }, [key])
        XCTAssertTrue(accepted.isEmpty)
    }

    func testColdStartRetryOkContinuesLaunchExactlyOnce() {
        let key = AppEncryptionParameters(path: directory).decrypt()!.key
        metadata = [.deviceKeyUnavailable]
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.retry(), .ok)
        XCTAssertEqual(launches.map { $0.key }, [key])
        XCTAssertEqual(flow.retry(), .ok)
        XCTAssertEqual(launches.map { $0.key }, [key])
    }

    func testABlockedMetadataRetryThenAPasscodeLaunchesOnce() {
        let key = protect("2468")
        metadata = [.deviceKeyMismatch, .deviceKeyUnavailable]
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.initialStatus(), .deviceKeyUnavailable)
        XCTAssertEqual(flow.retry(), .wrongPasscode)
        XCTAssertTrue(metadataOpened)
        XCTAssertEqual(flow.check(AppEncryptionParameters.defaultKey()), .wrongPasscode)
        XCTAssertEqual(flow.check("0000"), .wrongPasscode)
        XCTAssertTrue(launches.isEmpty)
        XCTAssertTrue(accepted.isEmpty)
        XCTAssertEqual(flow.check("2468"), .ok)
        XCTAssertEqual(launches.map { $0.key }, [key])
        XCTAssertEqual(accepted, ["2468"])
    }

    func testALaunchThatIsBlockedReportsItsStatusToTheLockScreen() {
        launchResult = .deviceKeyMismatch
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(flow.initialStatus(), .ok)
        XCTAssertEqual(flow.retry(), .deviceKeyMismatch)
        XCTAssertEqual(launches.count, 2)
    }

    func testAMetadataBlockNeverReachesTheEnvelope() {
        let before = AppEncryptionParameters.keyDerivationCount()
        _ = protect("2468")
        metadata = [.deviceKeyMissing, .deviceKeyMissing, .deviceKeyMissing]
        let flow = flow(AppEncryptionParameters(path: directory))
        let derivations = AppEncryptionParameters.keyDerivationCount()
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.retry(), .deviceKeyMissing)
        XCTAssertEqual(flow.check("2468"), .deviceKeyMissing)
        XCTAssertEqual(AppEncryptionParameters.keyDerivationCount(), derivations)
        XCTAssertGreaterThan(derivations, before)
        XCTAssertTrue(launches.isEmpty)
        XCTAssertTrue(accepted.isEmpty)
    }

    func testWithoutAPasscodeAnUnreadableDeviceKeyIsNeverAPasscodePrompt() {
        _ = AppEncryptionParameters(path: directory).decrypt()!.key
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.initialStatus(), .deviceKeyUnavailable)
        XCTAssertEqual(flow.passcodeState(), .notSet)
        XCTAssertEqual(flow.retry(), .deviceKeyUnavailable)
        XCTAssertTrue(launches.isEmpty)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        XCTAssertEqual(flow.retry(), .ok)
        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(flow.passcodeState(), .notSet)
    }

    func testARealPasscodeIsReportedWhileTheDeviceKeyIsUnreadable() {
        _ = protect("2468")
        IntegrationDeviceKeys.keychain.copyFailure = errSecInteractionNotAllowed
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.passcodeState(), .set)
        IntegrationDeviceKeys.keychain.copyFailure = nil
        XCTAssertEqual(flow.retry(), .wrongPasscode)
        XCTAssertEqual(flow.passcodeState(), .set)
    }

    func testAnUndecidedChangeWithoutAPasscodeWaitsForTheKeychain() {
        let encryption = AppEncryptionParameters(path: directory)
        _ = encryption.decrypt()!.key
        AppEncryptionParameters.setTransactionResolver { nil }
        defer { configureDatabasePasscodeTransactions() }
        XCTAssertFalse(encryption.change(AppEncryptionParameters.defaultKey(), credentialUpdate: { _ in true }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: (directory as NSString).appendingPathComponent(".tempkeyEncrypted.pending")))
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.passcodeState(), .notSet)
        XCTAssertEqual(flow.retry(), .deviceKeyUnavailable)
        XCTAssertTrue(launches.isEmpty)
    }

    func testALockFailureIsReportedAsUnavailableAndNotAsAPasscode() throws {
        _ = AppEncryptionParameters(path: directory).decrypt()!.key
        let lock = (directory as NSString).appendingPathComponent(".tempkeyEncrypted.lock")
        try FileManager.default.removeItem(atPath: lock)
        try FileManager.default.createDirectory(atPath: lock, withIntermediateDirectories: false)
        let flow = flow(AppEncryptionParameters(path: directory))
        XCTAssertFalse(flow.launchWithoutPasscode())
        XCTAssertEqual(flow.initialStatus(), .databaseUnavailable)
        XCTAssertEqual(flow.passcodeState(), .notSet)
        XCTAssertEqual(flow.retry(), .databaseUnavailable)
        XCTAssertEqual(flow.check("1234"), .databaseUnavailable)
        XCTAssertTrue(launches.isEmpty)
        try FileManager.default.removeItem(atPath: lock)
        XCTAssertEqual(flow.retry(), .ok)
        XCTAssertEqual(launches.count, 1)
    }

    func testALegacyAccountPasscodeMigrationSyncsTheWalletCredential() throws {
        IntegrationEnvironment.storage = IntegrationStorage()
        IntegrationEnvironment.store = PasscodeCredentialStore(storage: IntegrationEnvironment.storage, iterations: { PasscodeCrypto.minimumIterations })
        IntegrationEnvironment.preferences = IntegrationPreferences()
        let encryption = AppEncryptionParameters(path: directory)
        let key = encryption.decrypt()!.key
        var migrated: [String] = []
        XCTAssertTrue(migrateLegacyAccountPasscode(.plaintextPassword(value: "1357"), encryption: encryption, migrated: { migrated.append($0) }))
        XCTAssertEqual(migrated, ["1357"])
        syncPasscodeCredential(code: "1357", verified: encryption)
        XCTAssertNotNil(try IntegrationEnvironment.store.protectionSettings().passcode)
        XCTAssertNoThrow(try IntegrationEnvironment.store.verify("1357", scope: .settings).invalidate())
        let reopened = AppEncryptionParameters(path: directory)
        reopened.applyPasscode("1357")
        XCTAssertEqual(reopened.decrypt()?.key, key)
        XCTAssertTrue(migrateLegacyAccountPasscode(.plaintextPassword(value: "1357"), encryption: reopened, migrated: { migrated.append($0) }))
        XCTAssertEqual(migrated, ["1357"])
        XCTAssertFalse(migrateLegacyAccountPasscode(.none, encryption: reopened, migrated: { migrated.append($0) }))
        XCTAssertEqual(migrated, ["1357"])
    }

    private func repositorySource(_ relative: String) throws -> String {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["PASSCODE_INTEGRATION_ROOT"])
        return try String(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(relative), encoding: .utf8)
    }

    func testTheAppAndTheShareExtensionUseTheTestedDecisions() throws {
        let app = try repositorySource("Telegram-Mac/app/AppDelegate.swift")
        XCTAssertEqual(app.components(separatedBy: "AccountManager<TelegramAccountManagerTypes>(basePath:").count, 2)
        XCTAssertNotNil(app.range(of: "ColdStartLaunchFlow(encryption: appEncryption, openAccountsMetadata: openAccountManager"))
        XCTAssertNotNil(app.range(of: "switch prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { databaseKeyAfterUnlock(appEncryption, unlocked: $0) })"))
        XCTAssertNotNil(app.range(of: "migrateLegacyAccountPasscode(passcode, encryption: appEncryption, migrated: { code in"))
        let share = try repositorySource("TelegramShare/ShareViewController.swift")
        XCTAssertNotNil(share.range(of: "guard let accountManager = AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: accountsMetadataPath, useCaches: true, removeDatabaseOnError: false, accessChallenge: makeAccountManagerAccessChallenge(basePath: accountsMetadataPath, isTemporary: false, isReadOnly: true), encryptionParameters: accountsMetadataEncryption) else {\n            self.refuseAccountsMetadata(.databaseUnavailable, containerUrl: containerUrl)"))
        XCTAssertNil(share.range(of: "AccountManager<TelegramAccountManagerTypes>(basePath:"))
        XCTAssertEqual(share.components(separatedBy: "owner: false, deviceKeyVerified: { false })").count, 3)
        XCTAssertNil(share.range(of: "ValueBoxEncryptionParameters(forceEncryptionIfNoSet:"))
    }
}

final class LocalWipeTests: XCTestCase {
    private let group = "org.telegram.synthetic-passcode-tests"
    private let keychain = IntegrationDeviceKeychain()
    private var directories: [URL] = []

    override func tearDown() {
        IntegrationDeviceKeys.uninstall()
        for directory in directories {
            makeWritable(directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        directories = []
        super.tearDown()
    }

    private func makeRoot() -> String {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("local-wipe-\(UUID().uuidString)")
        directories.append(parent)
        let root = parent.appendingPathComponent("beta")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.path
    }

    private func makeWritable(_ path: String) {
        var attributes = stat()
        guard lstat(path, &attributes) == 0 else { return }
        lchflags(path, 0)
        guard (attributes.st_mode & S_IFMT) == S_IFDIR else { return }
        chmod(path, 0o700)
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            makeWritable((path as NSString).appendingPathComponent(entry))
        }
    }

    private func immutable(_ path: String) {
        XCTAssertEqual(chflags(path, UInt32(UF_IMMUTABLE)), 0, path)
    }

    private func deleteKey(_ rootPath: String) -> Bool {
        return deleteDatabaseDeviceKey(rootPath: rootPath, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain, delete: keychain.delete)
    }

    private func installKeys(_ value: UInt8 = 7) {
        keychain.set(Data(repeating: value, count: 32), service: databaseDeviceKeyService, account: "profile.beta", store: .dataProtection, group: group)
        keychain.set(Data(repeating: value &+ 1, count: 32), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
    }

    private func keysRemaining() -> Int {
        return [keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .dataProtection, group: group), keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file)].compactMap { $0 }.count
    }

    private func write(_ relative: String, in root: String, contents: String = "synthetic") throws {
        let path = (root as NSString).appendingPathComponent(relative)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: URL(fileURLWithPath: path))
    }

    private func populateProfile(_ root: String) throws -> (outside: String, entries: [String]) {
        for relative in ["accounts-metadata/db/db_sqlite", "accounts-metadata/guard_db/db_sqlite", "account-1234/postbox/db/db_sqlite", "account-1234/postbox/media/5555_partial", "account-1234/assistant/.assistant-migrated", "logs/log-2026-11-14.txt", "temp/app-1/file.bin", "Wallpapers/a.png", "keychain-scope-v1", "device-model", ".crash-marker", ".hidden-file", ".tempkey", ".tempkeyEncrypted.v2", ".tempkeyEncrypted.pending", ".tempkeyEncrypted.lock", ".tempkeyEncrypted.v2.writing-1", ".tempkeyEncrypted.guard-1"] {
            try write(relative, in: root)
        }
        try FileManager.default.createDirectory(atPath: root + "/.tempkeyEncrypted", withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let outside = ((root as NSString).deletingLastPathComponent as NSString).appendingPathComponent("outside-keep.txt")
        try Data("keep".utf8).write(to: URL(fileURLWithPath: outside))
        try FileManager.default.createSymbolicLink(atPath: root + "/linked", withDestinationPath: outside)
        let entries = try FileManager.default.subpathsOfDirectory(atPath: root)
        return (outside, entries)
    }

    private func dataEntries(_ root: String) -> [String] {
        return entries(root).filter { !$0.hasPrefix(".wipe-leftover-") }
    }

    private func assertWipedToEmpty(_ root: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(dataEntries(root), [], file: file, line: line)
        XCTAssertFalse(localWipeMarkerExists(rootPath: root), file: file, line: line)
        XCTAssertEqual(removeLocalWipeLeftovers(rootPath: root), 0, file: file, line: line)
        XCTAssertEqual(entries(root), [], file: file, line: line)
    }

    private func entries(_ root: String) -> [String] {
        return ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted()
    }

    private func repositorySource(_ relative: String, encoding: String.Encoding = .utf8) throws -> String {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["PASSCODE_INTEGRATION_ROOT"])
        return try String(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(relative), encoding: encoding)
    }

    private func offset(of needle: String, in text: String, after start: String.Index? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> String.Index {
        let range = try XCTUnwrap(text.range(of: needle, range: (start ?? text.startIndex) ..< text.endIndex), "missing \(needle)", file: file, line: line)
        return range.lowerBound
    }

    func testMarkerIsWrittenDurablyWithExactNameAndContents() throws {
        let root = makeRoot()
        let marker = root + "/.local-wipe-pending"
        XCTAssertEqual(localWipeMarkerName, ".local-wipe-pending")
        XCTAssertFalse(localWipeMarkerExists(rootPath: root))
        XCTAssertFalse(isLocalWipePending(rootPath: root))
        try Data("stale".utf8).write(to: URL(fileURLWithPath: marker + ".staging"))
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: marker)), Data("telegram.local-wipe.v1\nprofile.beta\n".utf8))
        XCTAssertEqual(localWipeMarkerContents(rootPath: root + "/"), Data("telegram.local-wipe.v1\nprofile.beta\n".utf8))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: marker)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker + ".staging"))
        XCTAssertTrue(isLocalWipePending(rootPath: root))
        XCTAssertTrue(localWipeMarkerExists(rootPath: root))
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertEqual(entries(root), [".local-wipe-pending"])
        XCTAssertFalse(writeLocalWipeMarker(rootPath: root + "/missing-directory"))
        let source = try repositorySource("Telegram-Mac/account/AccountManagerSetup.swift")
        let writerStart = try offset(of: "func writeLocalWipeMarker(rootPath:", in: source)
        let writer = source[writerStart...]
        let writerEnd = try XCTUnwrap(writer.range(of: "\n}\n"))
        let body = String(writer[..<writerEnd.upperBound])
        let synchronized = try offset(of: "fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0", in: body)
        let renamed = try offset(of: "rename(staging, path)", in: body)
        XCTAssertLessThan(synchronized, renamed)
        XCTAssertLessThan(renamed, try offset(of: "synchronizeLocalWipeDirectory(rootPath)", in: body))
    }

    func testOnlyAnExactMarkerWrittenByTheLogoutCausesAWipeAndAnInvalidOneIsRemoved() throws {
        let marker = ".local-wipe-pending"
        let valid = "telegram.local-wipe.v1\nprofile.beta\n"
        let variants: [(String, (String) throws -> Void, Bool)] = [
            ("none", { _ in }, false),
            ("interrupted staging", { root in try self.write(marker + ".staging", in: root, contents: valid) }, false),
            ("other name", { root in try self.write(".local-wipe", in: root, contents: valid) }, false),
            ("empty", { root in try self.write(marker, in: root, contents: "") }, true),
            ("other version", { root in try self.write(marker, in: root, contents: "telegram.local-wipe.v2\nprofile.beta\n") }, true),
            ("other profile", { root in try self.write(marker, in: root, contents: "telegram.local-wipe.v1\nprofile.stable\n") }, true),
            ("trailing byte", { root in try self.write(marker, in: root, contents: valid + "x") }, true),
            ("truncated", { root in try self.write(marker, in: root, contents: String(valid.dropLast())) }, true),
            ("directory", { root in try FileManager.default.createDirectory(atPath: root + "/" + marker, withIntermediateDirectories: false) }, true),
            ("symlink to a valid marker", { root in
                let target = ((root as NSString).deletingLastPathComponent as NSString).appendingPathComponent("valid-marker")
                try Data(valid.utf8).write(to: URL(fileURLWithPath: target))
                try FileManager.default.createSymbolicLink(atPath: root + "/" + marker, withDestinationPath: target)
            }, true),
            ("dangling symlink", { root in try FileManager.default.createSymbolicLink(atPath: root + "/" + marker, withDestinationPath: root + "/nowhere") }, true)
        ]
        for (name, install, present) in variants {
            let root = makeRoot()
            let profile = try populateProfile(root)
            installKeys()
            try install(root)
            let before = try FileManager.default.subpathsOfDirectory(atPath: root).sorted()
            XCTAssertEqual(localWipeMarkerExists(rootPath: root), present, name)
            XCTAssertFalse(isLocalWipePending(rootPath: root), name)
            XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), present ? .invalidMarker(removed: true) : .notPending, name)
            XCTAssertFalse(localWipeMarkerExists(rootPath: root), name)
            let expected = before.filter { $0 != marker && !$0.hasPrefix(marker + "/") }
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: root).sorted(), expected, name)
            XCTAssertTrue(Set(expected).isSuperset(of: profile.entries), name)
            XCTAssertEqual(keysRemaining(), 2, name)
            XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .notPending, name)
            if name == "symlink to a valid marker" {
                XCTAssertEqual(try String(contentsOfFile: ((root as NSString).deletingLastPathComponent as NSString).appendingPathComponent("valid-marker"), encoding: .utf8), valid)
            }
        }
        XCTAssertTrue(keychain.deletes.isEmpty)
    }

    func testLaunchWipeRemovesEverythingTheColdStartLogoutRemoves() throws {
        let coldStart = makeRoot()
        _ = try populateProfile(coldStart)
        try FileManager.default.removeItem(atPath: coldStart)
        XCTAssertFalse(FileManager.default.fileExists(atPath: coldStart))

        let root = makeRoot()
        let profile = try populateProfile(root)
        installKeys()
        keychain.set(Data(repeating: 9, count: 32), service: databaseDeviceKeyService, account: "profile.stable", store: .file)
        keychain.set(Data(repeating: 5, count: 32), service: "org.telegram.ton-wallet.vault", account: "profile.beta", store: .dataProtection, group: group)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(root)
        for entry in profile.entries {
            XCTAssertFalse(FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent(entry)), entry)
        }
        XCTAssertEqual(try String(contentsOfFile: profile.outside, encoding: .utf8), "keep")
        XCTAssertEqual(keysRemaining(), 0)
        XCTAssertNotNil(keychain.value(service: databaseDeviceKeyService, account: "profile.stable", store: .file))
        XCTAssertNotNil(keychain.value(service: "org.telegram.ton-wallet.vault", account: "profile.beta", store: .dataProtection, group: group))
        XCTAssertFalse(localWipeMarkerExists(rootPath: root))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .notPending)
    }

    func testLogoutShredMakesTheDatabaseKeyUnrecoverableBeforeAnyFileIsRemoved() throws {
        let deviceKeys = IntegrationDeviceKeys.self
        deviceKeys.install()
        let root = makeRoot()
        let original = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root + "/.tempkeyEncrypted.v2")).prefix(8), Data("TGKEY003".utf8))
        XCTAssertNotNil(deviceKeys.keychain.value(service: databaseDeviceKeyService, account: "profile.beta", group: group))
        try write("account-1234/postbox/db/db_sqlite", in: root)
        try write("accounts-metadata/db/db_sqlite", in: root)
        let shared = deviceKeys.keychain
        let deleteShared: (String) -> Bool = { deleteDatabaseDeviceKey(rootPath: $0, environment: deviceKeys.environment, keychain: shared.keychain, delete: shared.delete) }

        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertTrue(shredLocalDatabaseKey(rootPath: root, deleteDeviceKey: deleteShared))
        XCTAssertEqual(entries(root), [".local-wipe-pending", "account-1234", "accounts-metadata"])
        XCTAssertNil(shared.value(service: databaseDeviceKeyService, account: "profile.beta", group: group))
        XCTAssertNil(shared.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
        let reopened = AppEncryptionParameters(path: root)
        XCTAssertNil(reopened.decrypt())
        XCTAssertNotEqual(reopened.status(), .ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/.tempkeyEncrypted.v2"))
        XCTAssertNotEqual(original.key.count, 0)

        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(root)
        XCTAssertNil(shared.value(service: databaseDeviceKeyService, account: "profile.beta", group: group))
    }

    func testInterruptedWipeResumesFromTheMarker() throws {
        let afterMarker = makeRoot()
        _ = try populateProfile(afterMarker)
        installKeys()
        XCTAssertTrue(writeLocalWipeMarker(rootPath: afterMarker))
        XCTAssertEqual(performPendingLocalWipe(rootPath: afterMarker, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(afterMarker)
        XCTAssertEqual(keysRemaining(), 0)

        let afterShred = makeRoot()
        _ = try populateProfile(afterShred)
        installKeys()
        XCTAssertTrue(writeLocalWipeMarker(rootPath: afterShred))
        XCTAssertTrue(shredLocalDatabaseKey(rootPath: afterShred, deleteDeviceKey: deleteKey))
        XCTAssertFalse(entries(afterShred).contains(where: { $0.hasPrefix(".tempkey") }))
        try FileManager.default.removeItem(atPath: afterShred + "/logs")
        XCTAssertEqual(performPendingLocalWipe(rootPath: afterShred, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(afterShred)

        let keyFailure = makeRoot()
        _ = try populateProfile(keyFailure)
        installKeys()
        XCTAssertTrue(writeLocalWipeMarker(rootPath: keyFailure))
        keychain.deleteFailures[.file] = errSecInteractionNotAllowed
        XCTAssertEqual(performPendingLocalWipe(rootPath: keyFailure, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: false))
        assertWipedToEmpty(keyFailure)
        XCTAssertFalse(localWipeMarkerExists(rootPath: keyFailure))
        XCTAssertNotNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
        keychain.deleteFailures = [:]
        try write("account-1/postbox/db/db_sqlite", in: keyFailure)
        XCTAssertEqual(performPendingLocalWipe(rootPath: keyFailure, deleteDeviceKey: deleteKey), .notPending)
        XCTAssertEqual(entries(keyFailure), ["account-1"])

        let readOnly = makeRoot()
        _ = try populateProfile(readOnly)
        try write("account-9/postbox/db/db_sqlite", in: readOnly)
        try write("Wallpapers/a.png", in: readOnly)
        installKeys()
        XCTAssertTrue(writeLocalWipeMarker(rootPath: readOnly))
        XCTAssertEqual(chmod(readOnly + "/account-9/postbox", 0o500), 0)
        XCTAssertEqual(chmod(readOnly + "/Wallpapers", 0o500), 0)
        XCTAssertEqual(performPendingLocalWipe(rootPath: readOnly, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(readOnly)
    }

    func testLaunchWipeOnlyRenamesSoTheFreshProfileStartsAtOnceWithoutReachingOldData() throws {
        let deviceKeys = IntegrationDeviceKeys.self
        deviceKeys.install()
        let shared = deviceKeys.keychain
        let deleteShared: (String) -> Bool = { deleteDatabaseDeviceKey(rootPath: $0, environment: deviceKeys.environment, keychain: shared.keychain, delete: shared.delete) }
        let root = makeRoot()
        let original = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        for index in 0 ..< 400 {
            try write("account-1/postbox/media/\(index)", in: root, contents: "secret media \(index)")
        }
        try write("account-1/postbox/db/db_sqlite", in: root, contents: "old database")
        try write("accounts-metadata/db/db_sqlite", in: root, contents: "old accounts")
        try write("logs/log.txt", in: root, contents: "old log")
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        let topLevel = entries(root).filter { $0 != ".local-wipe-pending" && !$0.hasPrefix(".tempkey") }

        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .wiped(deviceKeyDeleted: true))
        XCTAssertEqual(dataEntries(root), [])
        XCTAssertFalse(localWipeMarkerExists(rootPath: root))
        let leftovers = entries(root)
        XCTAssertEqual(leftovers.count, topLevel.count)
        XCTAssertTrue(leftovers.allSatisfy { $0.hasPrefix(".wipe-leftover-") })
        let media = try XCTUnwrap(leftovers.first(where: { FileManager.default.fileExists(atPath: root + "/" + $0 + "/postbox/media/399") }))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/" + media + "/postbox/media").count, 400)
        XCTAssertFalse(leftovers.contains(where: { FileManager.default.fileExists(atPath: root + "/" + $0 + "/.tempkeyEncrypted.v2") }))

        let fresh = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        XCTAssertNotEqual(fresh.key, original.key)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root + "/.tempkeyEncrypted.v2")).prefix(8), Data("TGKEY003".utf8))
        try write("account-77/postbox/db/db_sqlite", in: root, contents: "new login")
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .notPending)
        XCTAssertEqual(removeLocalWipeLeftovers(rootPath: root), 0)
        XCTAssertTrue(Set(entries(root)).isSuperset(of: [".tempkeyEncrypted.v2", "account-77"]))
        XCTAssertFalse(entries(root).contains(where: { $0.hasPrefix(".wipe-leftover-") }))
        XCTAssertEqual(try String(contentsOfFile: root + "/account-77/postbox/db/db_sqlite", encoding: .utf8), "new login")
        XCTAssertEqual(AppEncryptionParameters(path: root).decrypt()?.key, fresh.key)
    }

    func testLeftoverThatCannotBeRemovedIsTruncatedAndANewLoginSurvives() throws {
        let deviceKeys = IntegrationDeviceKeys.self
        deviceKeys.install()
        let shared = deviceKeys.keychain
        let deleteShared: (String) -> Bool = { deleteDatabaseDeviceKey(rootPath: $0, environment: deviceKeys.environment, keychain: shared.keychain, delete: shared.delete) }
        let root = makeRoot()
        let parent = (root as NSString).deletingLastPathComponent
        _ = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        try write("account-1/postbox/db/db_sqlite", in: root)
        try write("Wallpapers/locked/media.bin", in: root, contents: "secret media")
        try write("Wallpapers/locked/pinned.bin", in: root, contents: "pinned")
        immutable(root + "/Wallpapers/locked/pinned.bin")
        let outsideFile = parent + "/outside-file.txt"
        try Data("keep".utf8).write(to: URL(fileURLWithPath: outsideFile))
        XCTAssertEqual(link(outsideFile, root + "/Wallpapers/locked/hard"), 0)
        immutable(root + "/Wallpapers/locked")
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .wiped(deviceKeyDeleted: true))
        XCTAssertEqual(dataEntries(root), [])

        let fresh = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        try write("account-77/postbox/db/db_sqlite", in: root, contents: "new login")
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .notPending)
        XCTAssertEqual(removeLocalWipeLeftovers(rootPath: root), 1)
        let leftover = try XCTUnwrap(entries(root).first(where: { $0.hasPrefix(".wipe-leftover-") }))
        let locked = root + "/" + leftover + "/locked"
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: locked + "/media.bin")[.size] as? NSNumber)?.intValue, 0)
        XCTAssertEqual(try String(contentsOfFile: locked + "/pinned.bin", encoding: .utf8), "pinned")
        XCTAssertEqual(try String(contentsOfFile: outsideFile, encoding: .utf8), "keep")
        XCTAssertEqual(try String(contentsOfFile: root + "/account-77/postbox/db/db_sqlite", encoding: .utf8), "new login")
        XCTAssertEqual(AppEncryptionParameters(path: root).decrypt()?.key, fresh.key)

        XCTAssertEqual(chflags(locked, 0), 0)
        XCTAssertEqual(chflags(locked + "/pinned.bin", 0), 0)
        XCTAssertEqual(removeLocalWipeLeftovers(rootPath: root), 0)
        XCTAssertFalse(entries(root).contains(where: { $0.hasPrefix(".wipe-leftover-") }))
        XCTAssertEqual(try String(contentsOfFile: outsideFile, encoding: .utf8), "keep")
        XCTAssertEqual(try String(contentsOfFile: root + "/account-77/postbox/db/db_sqlite", encoding: .utf8), "new login")
    }

    func testWipeThatCanNeitherRemoveNorMoveAnEntryFailsAndKeepsTheMarker() throws {
        let root = makeRoot()
        _ = try populateProfile(root)
        installKeys()
        try write("locked-file", in: root)
        immutable(root + "/locked-file")
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .failed)
        XCTAssertTrue(isLocalWipePending(rootPath: root))
        XCTAssertEqual(dataEntries(root), [".local-wipe-pending", "locked-file"])
        XCTAssertEqual(keysRemaining(), 0)
        XCTAssertEqual(chflags(root + "/locked-file", 0), 0)
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(root)

        let readOnlyRoot = makeRoot()
        try write("account-1/postbox/db/db_sqlite", in: readOnlyRoot)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: readOnlyRoot))
        XCTAssertEqual(chmod(readOnlyRoot, 0o500), 0)
        XCTAssertEqual(performPendingLocalWipe(rootPath: readOnlyRoot, deleteDeviceKey: deleteKey), .failed)
        XCTAssertTrue(isLocalWipePending(rootPath: readOnlyRoot))
        XCTAssertEqual(entries(readOnlyRoot), [".local-wipe-pending", "account-1"])
        XCTAssertFalse(writeLocalWipeMarker(rootPath: readOnlyRoot))
        XCTAssertEqual(chmod(readOnlyRoot, 0o700), 0)
        XCTAssertEqual(performPendingLocalWipe(rootPath: readOnlyRoot, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
    }

    func testLaunchWipeWaitsForTheProfileWipeLock() throws {
        let root = makeRoot()
        try write("account-1/postbox/db/db_sqlite", in: root)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        let held = acquireLocalWipeLock(rootPath: root)
        XCTAssertGreaterThanOrEqual(held, 0)
        let other = openLocalWipeLock(rootPath: root)
        defer { releaseLocalWipeLock(other) }
        XCTAssertFalse(tryLocalWipeLock(other))
        XCTAssertTrue(tryLocalWipeLock(-1))
        let finished = expectation(description: "wipe finished")
        let early = expectation(description: "wipe finished while the lock was held")
        early.isInverted = true
        let lock = NSLock()
        var result: LocalWipeResult?
        let deleteKey = self.deleteKey
        DispatchQueue.global().async {
            let wiped = performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey)
            lock.lock()
            result = wiped
            lock.unlock()
            early.fulfill()
            finished.fulfill()
        }
        wait(for: [early], timeout: 0.5)
        XCTAssertTrue(isLocalWipePending(rootPath: root))
        XCTAssertEqual(entries(root), [".local-wipe-pending", "account-1"])
        releaseLocalWipeLock(held)
        wait(for: [finished], timeout: 10)
        lock.lock()
        let outcome = result
        lock.unlock()
        XCTAssertEqual(outcome, LocalWipeResult.wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(root)
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .notPending)
        XCTAssertTrue(tryLocalWipeLock(other))
    }

    func testWipeNeverFollowsSymlinksOrHardLinksOutOfTheProfile() throws {
        let root = makeRoot()
        let parent = (root as NSString).deletingLastPathComponent
        let outsideDirectory = parent + "/outside-dir"
        try write("keep.txt", in: outsideDirectory, contents: "keep")
        try write("sub/deep.txt", in: outsideDirectory, contents: "deep")
        XCTAssertEqual(chmod(outsideDirectory + "/sub", 0o500), 0)
        let outsideFile = parent + "/outside-file.txt"
        try Data("keep".utf8).write(to: URL(fileURLWithPath: outsideFile))
        try FileManager.default.createSymbolicLink(atPath: root + "/dirlink", withDestinationPath: outsideDirectory)
        try write("nested/a.txt", in: root)
        try FileManager.default.createSymbolicLink(atPath: root + "/nested/inner-link", withDestinationPath: outsideDirectory)
        XCTAssertEqual(chmod(root + "/nested", 0o500), 0)
        try FileManager.default.createSymbolicLink(atPath: root + "/.tempkey-link", withDestinationPath: outsideDirectory)
        XCTAssertEqual(link(outsideFile, root + "/hard"), 0)
        try FileManager.default.createSymbolicLink(atPath: root + "/parentlink", withDestinationPath: "..")
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteKey), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(root)
        XCTAssertEqual(try String(contentsOfFile: outsideDirectory + "/keep.txt", encoding: .utf8), "keep")
        XCTAssertEqual(try String(contentsOfFile: outsideDirectory + "/sub/deep.txt", encoding: .utf8), "deep")
        XCTAssertEqual(try String(contentsOfFile: outsideFile, encoding: .utf8), "keep")
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: outsideDirectory + "/sub")[.posixPermissions] as? NSNumber)?.intValue, 0o500)
        XCTAssertTrue(FileManager.default.fileExists(atPath: (parent as NSString).appendingPathComponent("beta")))
    }

    func testSymlinkedProfileRootWipesOnlyTheTargetContents() throws {
        let parent = (makeRoot() as NSString).deletingLastPathComponent
        let real = parent + "/real-store"
        try write("account-1/postbox/db", in: real)
        try Data("keep".utf8).write(to: URL(fileURLWithPath: parent + "/sibling.txt"))
        let root = parent + "/stable"
        try FileManager.default.createSymbolicLink(atPath: root, withDestinationPath: real)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertTrue(isLocalWipePending(rootPath: root + "/"))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: { _ in true }), .wiped(deviceKeyDeleted: true))
        assertWipedToEmpty(root)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: real), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: parent + "/sibling.txt"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: parent + "/beta"))
    }

    func testWipeFinishesWhenTheDeviceKeySurvivesAndTheFreshProfileStillOpens() throws {
        let deviceKeys = IntegrationDeviceKeys.self
        deviceKeys.install()
        let shared = deviceKeys.keychain
        let deleteShared: (String) -> Bool = { deleteDatabaseDeviceKey(rootPath: $0, environment: deviceKeys.environment, keychain: shared.keychain, delete: shared.delete) }
        let root = makeRoot()
        _ = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        let surviving = try XCTUnwrap(shared.value(service: databaseDeviceKeyService, account: "profile.beta", group: group))
        try write("account-1234/postbox/db/db_sqlite", in: root)
        shared.deleteFailures[.dataProtection] = errSecAuthFailed

        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertFalse(shredLocalDatabaseKey(rootPath: root, deleteDeviceKey: deleteShared))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .wiped(deviceKeyDeleted: false))
        assertWipedToEmpty(root)
        XCTAssertFalse(localWipeMarkerExists(rootPath: root))
        XCTAssertEqual(shared.value(service: databaseDeviceKeyService, account: "profile.beta", group: group), surviving)

        let fresh = AppEncryptionParameters(path: root)
        let opened = try XCTUnwrap(fresh.decrypt())
        XCTAssertEqual(fresh.status(), .ok)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root + "/.tempkeyEncrypted.v2")).prefix(8), Data("TGKEY003".utf8))
        XCTAssertEqual(shared.inserts.count, 1)
        try write("account-5678/postbox/db/db_sqlite", in: root)
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .notPending)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/account-5678/postbox/db/db_sqlite"))
        XCTAssertEqual(AppEncryptionParameters(path: root).decrypt()?.key, opened.key)

        let unreadable = makeRoot()
        shared.set(Data(repeating: 4, count: 32), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        try write("account-1/postbox/db/db_sqlite", in: unreadable)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: unreadable))
        XCTAssertEqual(performPendingLocalWipe(rootPath: unreadable, deleteDeviceKey: deleteShared), .wiped(deviceKeyDeleted: false))
        shared.copyFailure = errSecInteractionNotAllowed
        let fallback = AppEncryptionParameters(path: unreadable)
        let fallbackKey = try XCTUnwrap(fallback.decrypt())
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: unreadable + "/.tempkeyEncrypted.v2")).prefix(8), Data("TGKEY002".utf8))
        XCTAssertEqual(shared.inserts.count, 1)
        shared.copyFailure = nil
        XCTAssertEqual(AppEncryptionParameters(path: unreadable).decrypt()?.key, fallbackKey.key)
    }

    func testColdStartLogoutShredsAndRelaunchesSoAFreshProfileGetsANewDeviceKey() throws {
        let source = try repositorySource("Telegram-Mac/app/AppDelegate.swift")
        let coldStart = try offset(of: "ColdStartLock(status:", in: source)
        let logout = try offset(of: "logoutImpl: {", in: source, after: coldStart)
        let end = try XCTUnwrap(source.range(of: "})\n                if let coldStartLock {", range: logout ..< source.endIndex))
        let body = String(source[logout ..< end.lowerBound])
        try assertMarkerBeforeShredWithoutFallback(body)
        XCTAssertLessThan(try offset(of: "shredLocalDatabaseKey(rootPath: rootPath)", in: body), try offset(of: "SharedNotificationManager.relaunchAfterLocalWipe()", in: body))
        for inProcess in ["AppEncryptionParameters(path:", "AccountManager<", "launchApp(", "performPendingLocalWipe(", "removeItem("] {
            XCTAssertFalse(body.contains(inProcess), inProcess)
        }

        let deviceKeys = IntegrationDeviceKeys.self
        deviceKeys.install()
        let shared = deviceKeys.keychain
        let deleteShared: (String) -> Bool = { deleteDatabaseDeviceKey(rootPath: $0, environment: deviceKeys.environment, keychain: shared.keychain, delete: shared.delete) }
        let root = makeRoot()
        let original = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        let oldKey = try XCTUnwrap(shared.value(service: databaseDeviceKeyService, account: "profile.beta", group: group))
        try write("account-1/postbox/db/db_sqlite", in: root)
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertTrue(shredLocalDatabaseKey(rootPath: root, deleteDeviceKey: deleteShared))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .wiped(deviceKeyDeleted: true))
        XCTAssertEqual(performPendingLocalWipe(rootPath: root, deleteDeviceKey: deleteShared), .notPending)
        let fresh = try XCTUnwrap(AppEncryptionParameters(path: root).decrypt())
        let newKey = try XCTUnwrap(shared.value(service: databaseDeviceKeyService, account: "profile.beta", group: group))
        XCTAssertNotEqual(newKey, oldKey)
        XCTAssertNotEqual(fresh.key, original.key)
        XCTAssertEqual(shared.inserts.count, 2)
    }

    private func assertMarkerBeforeShredWithoutFallback(_ body: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let lock = try offset(of: "let lock = acquireLocalWipeLock(rootPath: rootPath)", in: body, file: file, line: line)
        let guardStart = try offset(of: "guard writeLocalWipeMarker(rootPath: rootPath) else {", in: body, file: file, line: line)
        let abortEnd = try XCTUnwrap(body.range(of: "return EmptyDisposable", range: guardStart ..< body.endIndex), file: file, line: line)
        let abort = String(body[guardStart ..< abortEnd.upperBound])
        XCTAssertLessThan(lock, guardStart, file: file, line: line)
        XCTAssertTrue(abort.contains("releaseLocalWipeLock(lock)"), file: file, line: line)
        XCTAssertTrue(abort.contains("subscriber.putNext(false)"), file: file, line: line)
        for forbidden in ["shredLocalDatabaseKey", "removeItem", "resetWalletLocalSecrets", "relaunchAfterLocalWipe", "logoutFromAccount"] {
            XCTAssertFalse(abort.contains(forbidden), forbidden, file: file, line: line)
        }
        XCTAssertLessThan(abortEnd.upperBound, try offset(of: "shredLocalDatabaseKey(rootPath: rootPath)", in: body, file: file, line: line), file: file, line: line)
    }

    func testBothLockScreensConfirmWithADestructiveEraseButtonAndKeepTheLockOnFailure() throws {
        let catalog = try repositorySource("Telegram-Mac/en.lproj/Localizable.strings", encoding: .utf16)
        for path in ["packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/PasscodeLock.swift", "packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/ColdStartLock.swift"] {
            let prefix = path.contains("ColdStart") ? "L.coldStart.passlockController" : "L.passcode.lockController"
            let catalogPrefix = path.contains("ColdStart") ? "ColdStart.PasslockController" : "Passcode.LockController"
            let source = try repositorySource(path)
            let coldStart = path.contains("ColdStart")
            let logout = try offset(of: coldStart ? "private func presentReset() {" : "lockModel.logoutImpl = {", in: source)
            let alert: String.Index
            let line: String
            if coldStart {
                alert = try offset(of: "var data = ModalAlertData(", in: source, after: logout)
                line = String(source[alert...].prefix(while: { $0 != "\n" }))
                let choice = String(source[logout ..< alert])
                XCTAssertTrue(choice.contains("} else {\n            information = L.coldStart.passlockControllerEraseConfirmation\n        }"), path)
                XCTAssertTrue(source[alert...].hasPrefix(line + "\n        data.isDestructive = true\n"), path)
                for phrase in ["info: information", "ok: \(prefix)LogOutAndErase"] {
                    XCTAssertTrue(line.contains(phrase), "\(path): \(phrase)")
                }
            } else {
                alert = try offset(of: "verifyAlert(for: window, information: ", in: source, after: logout)
                line = String(source[alert...].prefix(while: { $0 != "\n" }))
                for phrase in ["information: \(prefix)EraseConfirmation", "ok: \(prefix)LogOutAndErase", "isDestructive: true"] {
                    XCTAssertTrue(line.contains(phrase), "\(path): \(phrase)")
                }
            }
            XCTAssertTrue(catalog.contains("\"\(catalogPrefix).EraseConfirmation\" = \"This will log out of all accounts and erase Telegram's messages, media and other local data on this Mac. Telegram will then restart.\";"))
            XCTAssertTrue(catalog.contains("\"\(catalogPrefix).LogOutAndErase\" = \"Log Out and Erase\";"))
            XCTAssertFalse(line.contains("settings"), path)
            XCTAssertFalse(line.contains("accountConfirmLogoutText"), path)
            let handlerStart = coldStart ? try offset(of: "private func erase() {", in: source) : alert
            let handlerEnd = try XCTUnwrap(source.range(of: coldStart ? "\n        })\n" : "\n            })\n", range: handlerStart ..< source.endIndex))
            let handler = String(source[handlerStart ..< handlerEnd.upperBound])
            XCTAssertTrue(handler.contains("start(next: { [weak self] loggedOut in"), path)
            XCTAssertLessThan(try offset(of: "if loggedOut {", in: handler), try offset(of: "self?.close()", in: handler))
            XCTAssertLessThan(try offset(of: "self?.close()", in: handler), try offset(of: "alert(for: window, info: \(prefix)EraseFailed)", in: handler))
            XCTAssertTrue(catalog.contains("\"\(catalogPrefix).EraseFailed\" = \"Telegram couldn't start erasing local data. Make sure the disk has free space, then try again.\";"))
            XCTAssertFalse(handler.contains("start(completed:"), path)
            XCTAssertTrue(source.contains("logoutImpl:@escaping()->Signal<Bool, NoError>"), path)
        }
    }

    func testDeviceKeyIsDeletedFromBothStoresAndNothingElse() throws {
        let root = "/synthetic/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/beta"
        installKeys()
        keychain.set(Data(repeating: 3, count: 32), service: databaseDeviceKeyService, account: "profile.stable", store: .dataProtection, group: group)
        keychain.set(Data(repeating: 4, count: 16), service: "org.telegram.ton-wallet.credential", account: "credential", store: .file)
        XCTAssertTrue(deleteKey(root))
        XCTAssertEqual(keysRemaining(), 0)
        XCTAssertNotNil(keychain.value(service: databaseDeviceKeyService, account: "profile.stable", store: .dataProtection, group: group))
        XCTAssertNotNil(keychain.value(service: "org.telegram.ton-wallet.credential", account: "credential", store: .file))
        XCTAssertEqual(readDatabaseDeviceKey(rootPath: root, create: false, environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain).status, .missing)
        XCTAssertEqual(keychain.deletes.count, 4)
        for query in keychain.deletes {
            XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
            XCTAssertEqual(query[kSecAttrService as String] as? String, databaseDeviceKeyService)
            XCTAssertEqual(query[kSecAttrAccount as String] as? String, "profile.beta")
            XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
            XCTAssertNil(query[kSecReturnData as String])
            XCTAssertNil(query[kSecMatchLimit as String])
            if query[kSecUseDataProtectionKeychain as String] as? Bool == true {
                XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, group)
            } else {
                XCTAssertEqual(query[kSecUseDataProtectionKeychain as String] as? Bool, false)
                XCTAssertNil(query[kSecAttrAccessGroup as String])
            }
        }
        XCTAssertEqual(Set(keychain.deletes.map { $0[kSecUseDataProtectionKeychain as String] as? Bool }), [true, false])
        XCTAssertTrue(deleteKey(root))
    }

    func testDeviceKeyDeletionSkipsTheDataProtectionKeychainWithoutItsEntitlement() {
        let root = "/synthetic/beta"
        keychain.dataProtectionEntitled = false
        keychain.set(Data(repeating: 2, count: 32), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        XCTAssertTrue(deleteKey(root))
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
        XCTAssertFalse(keychain.deletes.contains(where: { $0[kSecUseDataProtectionKeychain as String] as? Bool == true }))
        XCTAssertFalse(keychain.searches.contains(where: { $0[kSecUseDataProtectionKeychain as String] as? Bool == true }))
        keychain.set(Data(repeating: 1, count: 16), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        keychain.deleteFailures[.file] = errSecItemNotFound
        XCTAssertFalse(deleteKey(root))
    }

    func testDeviceKeyDeletionRepeatsUntilNoItemMatches() {
        var remaining: [Bool: Int] = [true: 2, false: 3]
        var calls = 0
        let deleted = deleteDatabaseDeviceKey(rootPath: "/synthetic/beta", environment: IntegrationDeviceKeys.environment, keychain: keychain.keychain, delete: { query in
            calls += 1
            let dataProtection = query[kSecUseDataProtectionKeychain as String] as? Bool == true
            guard let count = remaining[dataProtection], count > 0 else { return errSecItemNotFound }
            remaining[dataProtection] = count - 1
            return errSecSuccess
        })
        XCTAssertTrue(deleted)
        XCTAssertEqual(remaining, [true: 0, false: 0])
        XCTAssertEqual(calls, 7)
    }

    func testDeviceKeyDeletionToleratesOnlyAnUnusableDataProtectionKeychain() {
        let root = "/synthetic/beta"
        keychain.set(Data(repeating: 2, count: 32), service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        keychain.dataProtectionFailure = errSecMissingEntitlement
        XCTAssertTrue(deleteKey(root))
        XCTAssertEqual(keysRemaining(), 0)

        keychain.dataProtectionFailure = errSecInteractionNotAllowed
        installKeys()
        XCTAssertFalse(deleteKey(root))
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))
        keychain.dataProtectionFailure = nil

        installKeys()
        keychain.deleteFailures[.file] = errSecAuthFailed
        XCTAssertFalse(deleteKey(root))
        keychain.set(nil, service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        keychain.deleteFailures[.file] = errSecNoSuchKeychain
        XCTAssertTrue(deleteKey(root))
        keychain.deleteFailures = [:]

        let shortKey = Data(repeating: 1, count: 16)
        keychain.set(shortKey, service: databaseDeviceKeyService, account: "profile.beta", store: .file)
        XCTAssertTrue(deleteKey(root))
        XCTAssertNil(keychain.value(service: databaseDeviceKeyService, account: "profile.beta", store: .file))

        let deletes = keychain.deletes.count
        XCTAssertFalse(deleteDatabaseDeviceKey(rootPath: root, environment: PasscodeEnvironment(), keychain: keychain.keychain, delete: keychain.delete))
        XCTAssertEqual(keychain.deletes.count, deletes)
    }

    func testDebugScopeDeletesOnlyItsOwnDeviceKey() throws {
        let scoped = PasscodeEnvironment()
        try scoped.configure(PasscodeConfiguration(appGroupIdentifier: group, processRole: .appExtension, keychainScope: "debug"))
        let root = "/synthetic/debug-root/beta"
        installKeys()
        let scopedService = PasscodeKeychainScope.service(databaseDeviceKeyService, environment: scoped)
        XCTAssertNotEqual(scopedService, databaseDeviceKeyService)
        keychain.set(Data(repeating: 6, count: 32), service: scopedService, account: "profile.beta", store: .file)
        XCTAssertTrue(deleteDatabaseDeviceKey(rootPath: root, environment: scoped, keychain: keychain.keychain, delete: keychain.delete))
        XCTAssertNil(keychain.value(service: scopedService, account: "profile.beta", store: .file))
        XCTAssertEqual(keysRemaining(), 2)
    }

    func testShareExtensionRefusesWhileAWipeMarkerExists() throws {
        let source = try repositorySource("TelegramShare/ShareViewController.swift")
        let load = try offset(of: "override func viewDidLoad()", in: source)
        let check = try offset(of: "if localWipeMarkerExists(rootPath: containerUrl.path) || profileDataAccess(rootPath: containerUrl.path) != .allowed {", in: source, after: load)
        let block = source[check...]
        let end = try XCTUnwrap(block.range(of: "\n        }\n"))
        let refusal = String(block[..<end.lowerBound])
        XCTAssertTrue(refusal.contains("cancelRequest(withError:"))
        XCTAssertTrue(refusal.hasSuffix("return"))
        for later in ["PasscodeEnvironment.shared.configure(", "configureDatabaseDeviceKey()", "initializeAccountManagement()", "AccountManager<TelegramAccountManagerTypes>.openReadOnly(", "Logger(rootPath:", "AppEncryptionParameters(path:", "launchExtension(accountManager:"] {
            XCTAssertLessThan(check, try offset(of: later, in: source, after: load), later)
        }
        let root = makeRoot()
        XCTAssertFalse(localWipeMarkerExists(rootPath: root))
        XCTAssertTrue(writeLocalWipeMarker(rootPath: root))
        XCTAssertTrue(localWipeMarkerExists(rootPath: root))
        let unreadable = makeRoot()
        XCTAssertEqual(chmod(unreadable, 0o600), 0)
        XCTAssertTrue(localWipeMarkerExists(rootPath: unreadable))
        XCTAssertEqual(chmod(unreadable, 0o700), 0)
    }

    func testLaunchWipesBeforeTheDeviceKeyProviderAccountManagerOrEnvelopeExist() throws {
        let source = try repositorySource("Telegram-Mac/app/AppDelegate.swift")
        let launch = try offset(of: "private func launchInterface()", in: source)
        let failure = try offset(of: "while localWipe == .failed {", in: source, after: launch)
        let waitLock = try offset(of: "guard let lock = waitForLocalWipeLock(rootPath: rootPath) else {", in: source, after: failure)
        let wipe = try offset(of: "localWipe = performPendingLocalWipe(rootPath: rootPath, holdingLock: true)", in: source, after: waitLock)
        let release = try offset(of: "releaseLocalWipeLock(lock)", in: source, after: wipe)
        let retry = try offset(of: "guard confirmLocalWipeRetry(rootPath: rootPath) else {", in: source, after: release)
        XCTAssertLessThan(failure, waitLock)
        for later in ["configureDatabasePasscodeTransactions()", "configureDatabaseDeviceKey()", "AppEncryptionParameters(path: rootPath)", "AccountManager<TelegramAccountManagerTypes>(", "removeLocalWipeLeftovers(rootPath: rootPath)"] {
            XCTAssertLessThan(retry, try offset(of: later, in: source, after: launch), later)
        }
        let leftovers = try offset(of: "removeLocalWipeLeftovers(rootPath: rootPath)", in: source, after: launch)
        let background = try offset(of: "Queue.concurrentBackgroundQueue().async {", in: source, after: retry)
        XCTAssertLessThan(background, leftovers)
        let waitStart = try offset(of: "private func waitForLocalWipeLock(rootPath: String) -> Int32? {", in: source)
        let waitEnd = try XCTUnwrap(source.range(of: "\n    }\n", range: waitStart ..< source.endIndex))
        let waitBody = String(source[waitStart ..< waitEnd.upperBound])
        for required in ["openLocalWipeLock(rootPath: rootPath)", "while !tryLocalWipeLock(lock) {", "addingTimeInterval(1.0)", "if tryLocalWipeLock(lock) {", "NSApp.abortModal()", "runStartupAlert(title: L.appDelegate.waitingForLocalErasure, info: L.appDelegate.waitingForLocalErasureInfo, buttons: [L.appDelegate.quit])", "releaseLocalWipeLock(lock)\n            return nil"] {
            XCTAssertTrue(waitBody.contains(required), required)
        }
        XCTAssertFalse(waitBody.contains("acquireLocalWipeLock"))
        let confirmStart = try offset(of: "private func confirmLocalWipeRetry(rootPath: String) -> Bool {", in: source)
        let confirmEnd = try XCTUnwrap(source.range(of: "\n    }\n", range: confirmStart ..< source.endIndex))
        let confirmBody = String(source[confirmStart ..< confirmEnd.upperBound])
        for required in ["switch runStartupAlert(title: L.appDelegate.localErasureFailed, info: L.appDelegate.localErasureFailedInfo(rootPath), buttons: [L.appDelegate.tryAgain, L.appDelegate.quit, L.appDelegate.showFolder])", "case 0:\n                return true", "activateFileViewerSelecting"] {
            XCTAssertTrue(confirmBody.contains(required), required)
        }
        XCTAssertFalse(confirmBody.contains("Quit other apps"))
        let catalog = try repositorySource("Telegram-Mac/en.lproj/Localizable.strings", encoding: .utf16)
        let explanation = try XCTUnwrap(catalog.components(separatedBy: "\n").first { $0.hasPrefix("\"AppDelegate.LocalErasureFailedInfo\"") })
        for required in ["locked or write-protected", "File > Get Info and turn off Locked", "%1$@"] {
            XCTAssertTrue(explanation.contains(required), required)
        }
        for entry in ["\"AppDelegate.TryAgain\" = \"Try Again\";", "\"AppDelegate.Quit\" = \"Quit\";"] {
            XCTAssertTrue(catalog.contains(entry), entry)
        }
        let notifications = try repositorySource("Telegram-Mac/account/SharedNotificationManager.swift")
        let logout = try offset(of: "func logout() -> Signal<Bool, NoError> {", in: notifications)
        let logoutEnd = try XCTUnwrap(notifications[logout...].range(of: "\n    }\n"))
        let body = String(notifications[logout ..< logoutEnd.upperBound])
        try assertMarkerBeforeShredWithoutFallback(body)
        XCTAssertLessThan(try offset(of: "shredLocalDatabaseKey(rootPath: rootPath)", in: body), try offset(of: "start(next: { [weak self] committed in", in: body))
        let commit = try offset(of: "start(next: { [weak self] committed in", in: body)
        XCTAssertLessThan(try offset(of: "guard committed else {", in: body, after: commit), try offset(of: "LocalAgentAccountLifecycle.accountsRemoved(nil)", in: body, after: commit))
        XCTAssertLessThan(try offset(of: "LocalAgentAccountLifecycle.accountsRemoved(nil)", in: body, after: commit), try offset(of: "serverLogout |> deliverOnMainQueue", in: body, after: commit))
        XCTAssertTrue(body.contains("timeout(5.0"))
        XCTAssertTrue(body.contains("relaunchAfterLocalWipe()"))
        XCTAssertFalse(body.contains("appEncryption.remove()"))
        XCTAssertFalse(body.contains("setAccessChallengeData"))
    }
}

final class ProfileDataFormatTests: XCTestCase {
    private var directory: String!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("data-format-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: directory)
    }

    private var marker: String { (directory as NSString).appendingPathComponent(".data-format") }

    private func repositorySource(_ relative: String) throws -> String {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["PASSCODE_INTEGRATION_ROOT"])
        return try String(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(relative), encoding: .utf8)
    }

    func testAMissingMarkerAllowsEveryBuild() {
        XCTAssertEqual(ProfileDataFormat.markerName, ".data-format")
        XCTAssertNil(readProfileDataFormat(rootPath: directory))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed)
        XCTAssertEqual(profileDataAccess(rootPath: directory + "/missing"), .allowed)
    }

    func testTheMarkerIsWrittenAtomicallyAndNeverLowered() throws {
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(readProfileDataFormat(rootPath: directory), ProfileDataFormat.current)
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory, format: ProfileDataFormat.current + 2))
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(readProfileDataFormat(rootPath: directory), ProfileDataFormat.current + 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory), [".data-format"])
        XCTAssertEqual(try String(contentsOfFile: marker, encoding: .utf8), "\(ProfileDataFormat.current + 2)\n")
        let permissions = try FileManager.default.attributesOfItem(atPath: marker)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertFalse(recordProfileDataFormat(rootPath: directory, format: 0))
    }

    func testOnlyANewerDataFormatIsRefused() {
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed)
        XCTAssertEqual(profileDataAccess(rootPath: directory, supported: ProfileDataFormat.current + 1), .allowed)
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory, format: ProfileDataFormat.current + 1))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .newerFormat(ProfileDataFormat.current + 1))
        XCTAssertEqual(profileDataAccess(rootPath: directory, supported: ProfileDataFormat.current + 1), .allowed)
    }

    func testAnOlderBuildWithTheSameFormatStillOpensTheProfile() {
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        for _ in 0 ..< 3 {
            XCTAssertEqual(profileDataAccess(rootPath: directory, supported: ProfileDataFormat.current), .allowed)
        }
    }

    func testAnUnreadableMarkerDoesNotLockTheProfileAndIsReplaced() throws {
        for contents in ["", "abc", "-5", "2x", "1.2", "283566.4", String(repeating: "9", count: 80)] {
            try Data(contents.utf8).write(to: URL(fileURLWithPath: marker))
            XCTAssertNil(readProfileDataFormat(rootPath: directory), contents)
            XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed, contents)
        }
        try FileManager.default.removeItem(atPath: marker)
        let target = (directory as NSString).appendingPathComponent("elsewhere")
        try Data("999999\n".utf8).write(to: URL(fileURLWithPath: target))
        try FileManager.default.createSymbolicLink(atPath: marker, withDestinationPath: target)
        XCTAssertNil(readProfileDataFormat(rootPath: directory))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed)
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(readProfileDataFormat(rootPath: directory), ProfileDataFormat.current)
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "999999\n")
    }

    func testAFifoMarkerDoesNotBlockLaunch() throws {
        XCTAssertEqual(mkfifo(marker, 0o600), 0)
        let finished = expectation(description: "fifo marker read returns")
        DispatchQueue.global().async {
            XCTAssertNil(readProfileDataFormat(rootPath: self.directory))
            XCTAssertEqual(profileDataAccess(rootPath: self.directory), .allowed)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
    }

    func testBuildNumbersOfOtherCopiesComeFromTheInfoDictionary() {
        XCTAssertEqual(bundleBuildNumber(["CFBundleVersion": "283500"]), 283500)
        XCTAssertEqual(bundleBuildNumber(["CFBundleVersion": " 283506\n"]), 283506)
        XCTAssertEqual(bundleBuildNumber(["CFBundleVersion": "283566.4"]), 283566)
        XCTAssertNil(bundleBuildNumber(["CFBundleVersion": "abc"]))
        XCTAssertNil(bundleBuildNumber(["CFBundleVersion": 283566]))
        XCTAssertNil(bundleBuildNumber([:]))
        XCTAssertNil(bundleBuildNumber(nil))
    }

    func testOlderCopiesAreOnlyThoseOfTheSameChannelOutsideTheAppStore() {
        let running = URL(fileURLWithPath: "/nonexistent-telegram-test/Applications/Telegram.app")
        let old = URL(fileURLWithPath: "/nonexistent-telegram-test/Downloads/Telegram.app")
        let stable = URL(fileURLWithPath: "/nonexistent-telegram-test/Stable/Telegram.app")
        let store = URL(fileURLWithPath: "/nonexistent-telegram-test/Store/Telegram.app")
        let unlabeled = URL(fileURLWithPath: "/nonexistent-telegram-test/Unlabeled/Telegram.app")
        let guarded = URL(fileURLWithPath: "/nonexistent-telegram-test/Guarded/Telegram.app")
        let broken = URL(fileURLWithPath: "/nonexistent-telegram-test/Broken/Telegram.app")
        let copies: [String: ApplicationCopyInfo] = [
            running.path: ApplicationCopyInfo(build: 283500, source: "BETA", fromAppStore: false),
            old.path: ApplicationCopyInfo(build: 283506, source: "BETA", fromAppStore: false),
            stable.path: ApplicationCopyInfo(build: 283400, source: "STABLE", fromAppStore: false),
            store.path: ApplicationCopyInfo(build: 283400, source: "BETA", fromAppStore: true),
            unlabeled.path: ApplicationCopyInfo(build: 283400, source: nil, fromAppStore: false),
            guarded.path: ApplicationCopyInfo(build: 283507, source: "BETA", fromAppStore: false),
        ]
        let candidates = [running, old, stable, store, unlabeled, guarded, broken, URL(fileURLWithPath: old.path + "/")]
        let result = olderApplicationCopies(candidates, running: running, runningSource: "BETA", below: legacyGuardFirstBuild, info: { copies[$0.standardizedFileURL.path] })
        XCTAssertEqual(result.map { $0.standardizedFileURL.path }, [old.path])
        XCTAssertEqual(olderApplicationCopies(candidates, running: running, runningSource: "STABLE", below: legacyGuardFirstBuild, info: { copies[$0.standardizedFileURL.path] }).map { $0.standardizedFileURL.path }, [stable.path])
        XCTAssertTrue(olderApplicationCopies(candidates, running: running, runningSource: nil, below: legacyGuardFirstBuild, info: { copies[$0.standardizedFileURL.path] }).isEmpty)
        XCTAssertEqual(legacyGuardFirstBuild, 283507)
    }

    func testTheAppChecksTheMarkerBeforeOpeningAnyData() throws {
        let app = try repositorySource("Telegram-Mac/app/AppDelegate.swift")
        let check = try XCTUnwrap(app.range(of: "if case let .newerFormat(recorded) = profileDataAccess(rootPath: containerUrl.path) {")).lowerBound
        let refusal = app[check...]
        XCTAssertNotNil(refusal.range(of: "refuseNewerProfile()\n            return\n        }\n        recoverFromCrashOnLaunchIfNeeded(containerPath: containerUrl.path)"))
        for later in ["performPendingLocalWipe(rootPath: rootPath, holdingLock: true)", "configureDatabasePasscodeTransactions()\n", "configureDatabaseDeviceKey()\n", "let appEncryption = AppEncryptionParameters(path: rootPath)", "AccountManager<TelegramAccountManagerTypes>(basePath:"] {
            let position = try XCTUnwrap(app.range(of: later), later).lowerBound
            XCTAssertLessThan(check, position, later)
        }
        let refuse = try XCTUnwrap(app.range(of: "private func refuseNewerProfile() {"))
        let body = app[refuse.upperBound...].prefix(while: { $0 != "}" })
        XCTAssertNotNil(body.range(of: "refusedProfile = true"))
        XCTAssertNotNil(body.range(of: "runStartupAlert(title: L.appDelegate.newerData, info: L.appDelegate.newerDataInfo, buttons: [L.appDelegate.quit])"))
        XCTAssertEqual(body.components(separatedBy: "buttons:").count, 2)
        XCTAssertNotNil(body.range(of: "NSApp.terminate(nil)"))
        XCTAssertNotNil(app.range(of: "if let containerUrl = self.containerUrl, !refusedProfile {\n            clearCrashMarker(folder: containerUrl)"))
        let launch = try XCTUnwrap(app.range(of: "private func launchApp(accountManager:")).lowerBound
        let record = try XCTUnwrap(app.range(of: "recordProfileDataFormat(rootPath: rootPath)")).lowerBound
        XCTAssertLessThan(launch, record)
        XCTAssertEqual(app.components(separatedBy: "recordProfileDataFormat(").count, 2)
        XCTAssertNil(app.range(of: "CFBundleVersion"))
        XCTAssertNotNil(app.range(of: "fromAppStore: FileManager.default.fileExists(atPath: url.appendingPathComponent(\"Contents/_MASReceipt\").path)"))
        XCTAssertNotNil(app.range(of: "let runningSource = Bundle.main.infoDictionary?[\"SOURCE\"] as? String"))
        let share = try repositorySource("TelegramShare/ShareViewController.swift")
        let shareCheck = try XCTUnwrap(share.range(of: "profileDataAccess(rootPath: containerUrl.path) != .allowed")).lowerBound
        for later in ["configureDatabaseDeviceKey()", "AccountManager<TelegramAccountManagerTypes>.openReadOnly(", "AppEncryptionParameters(path: rootPath)"] {
            XCTAssertLessThan(shareCheck, try XCTUnwrap(share.range(of: later), later).lowerBound, later)
        }
        XCTAssertNil(share.range(of: "recordProfileDataFormat("))
    }

    func testTheLockScreenOnlyOffersTheOldLogOutWithARealPasscode() throws {
        let controller = try repositorySource("packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/ColdStartLock.swift")
        XCTAssertNotNil(controller.range(of: "lockModel.logoutImpl = { [weak self] in\n            self?.presentReset()\n        }"))
        XCTAssertNotNil(controller.range(of: "if coldStartEraseNeedsNoPasscodeConfirmation(passcode) {\n            information = L.coldStart.recoveryResetConfirmation"))
        XCTAssertNotNil(controller.range(of: "Logger.shared.log(\"ColdStartLock\", \"shown: status"))
        XCTAssertNotNil(controller.range(of: "guard let self, !self.unlocked else { return }\n            self.resetConfirmationDismiss = nil"))
        XCTAssertNotNil(controller.range(of: "self.recheckBeforeErase { [weak self] in\n                self?.erase()\n            }"))
        let app = try repositorySource("Telegram-Mac/app/AppDelegate.swift")
        XCTAssertNotNil(app.range(of: "ColdStartLock(status: status, passcode: passcode, checkNextValue:"))
        XCTAssertNotNil(app.range(of: "let passcode = coldStart.passcodeState()"))
    }
}
