import Foundation
import Security
import TelegramCore
import Postbox
import PasscodeCore
import PlatformServices
import BuildConfig
#if !SHARE
import WalletContext
#endif

let unscopedWalletPasscodeCredentialManagedKey = "wallet.passcodeCredentialManaged"

var walletPasscodeCredentialManagedKey: String {
    if let scope = PasscodeEnvironment.shared.keychainScope {
        return unscopedWalletPasscodeCredentialManagedKey + "." + scope
    }
    return unscopedWalletPasscodeCredentialManagedKey
}

#if !SHARE
@available(macOS 10.15, *)
private func migrateWalletKeychainScopeIfNeeded(basePath: String, isFreshInstallation: Bool) {
    guard PasscodeEnvironment.shared.keychainScope != nil else {
        return
    }
    let marker = ((basePath as NSString).deletingLastPathComponent as NSString).appendingPathComponent("keychain-scope-v1")
    if FileManager.default.fileExists(atPath: marker) {
        return
    }
    if !isFreshInstallation {
        let migration = migrateWalletKeychainScope()
        Logger.shared.log("KeychainScope", "migration: \(migration)")
        switch migration {
        case .keychainLocked, .failed:
            PasscodeCredentialStore.shared.requireExistingCredential()
            return
        case .migrated:
            if UserDefaults.standard.bool(forKey: unscopedWalletPasscodeCredentialManagedKey) {
                UserDefaults.standard.set(true, forKey: walletPasscodeCredentialManagedKey)
            }
        case .nothingToMigrate:
            break
        }
    }
    FileManager.default.createFile(atPath: marker, contents: Data())
}
#endif

func configureDatabasePasscodeTransactions() {
    guard #available(macOS 10.15, *) else { return }
    AppEncryptionParameters.setTransactionResolver {
        do {
            return try PasscodeCredentialStore.shared.committedDatabaseTransactionId() ?? ""
        } catch {
            return nil
        }
    }
}

let databaseDeviceKeyService = "org.telegram.database.device-key.v1"

func databaseDeviceKeyTrustedPaths(bundleURL: URL) -> [String] {
    var application = bundleURL.standardizedFileURL
    if application.pathExtension == "appex" {
        application = application.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    return [application.path, application.appendingPathComponent("Contents/PlugIns/TelegramShare.appex").path]
}

func databaseDeviceKeyAccess(bundleURL: URL) -> AnyObject? {
    var applications: [SecTrustedApplication] = []
    for path in databaseDeviceKeyTrustedPaths(bundleURL: bundleURL) {
        var application: SecTrustedApplication?
        guard FileManager.default.fileExists(atPath: path), SecTrustedApplicationCreateFromPath(path, &application) == errSecSuccess, let application else {
            return nil
        }
        applications.append(application)
    }
    var access: SecAccess?
    guard SecAccessCreate("Telegram" as CFString, applications as CFArray, &access) == errSecSuccess, let access else {
        return nil
    }
    return access
}

func databaseDeviceKeyDataProtectionEntitled(accessGroup: String, entitlement: (String) throws -> Any?) rethrows -> Bool {
    if let groups = try entitlement("keychain-access-groups") as? [String], groups.contains(accessGroup) {
        return true
    }
    guard let identifier = try (entitlement("com.apple.application-identifier") ?? entitlement("application-identifier")) as? String, !identifier.isEmpty else {
        return false
    }
    let applicationGroups = try entitlement("com.apple.security.application-groups") as? [String] ?? []
    return applicationGroups.contains(accessGroup)
}

func databaseDeviceKeyProcessEntitlement(_ name: String) throws -> Any? {
    guard let task = SecTaskCreateFromSelf(nil) else {
        Logger.shared.log("DatabaseKey", "entitlement task unavailable")
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecNotAvailable))
    }
    var error: Unmanaged<CFError>?
    let value = SecTaskCopyValueForEntitlement(task, name as CFString, &error)
    if let error = error?.takeRetainedValue() {
        Logger.shared.log("DatabaseKey", "entitlement \(name) status \(CFErrorGetCode(error))")
        throw error
    }
    return value
}

struct DatabaseDeviceKeychain {
    var copy: ([String: Any]) -> (OSStatus, Data?)
    var add: ([String: Any]) -> OSStatus
    var random: () -> Data?
    var access: () -> AnyObject?
    var dataProtectionEntitled: (String) throws -> Bool = { _ in true }

    private final class Entitlements {
        private let lock = NSLock()
        private var decisions: [String: Bool] = [:]

        func entitled(_ accessGroup: String) throws -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if let decision = decisions[accessGroup] {
                return decision
            }
            let decision = try databaseDeviceKeyDataProtectionEntitled(accessGroup: accessGroup, entitlement: databaseDeviceKeyProcessEntitlement)
            if decision {
                decisions[accessGroup] = true
            }
            return decision
        }
    }

    private static let entitlements = Entitlements()

    static func system(bundleURL: URL = Bundle.main.bundleURL) -> DatabaseDeviceKeychain {
        return DatabaseDeviceKeychain(copy: { query in
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        }, add: { query in
            return SecItemAdd(query as CFDictionary, nil)
        }, random: {
            var key = [UInt8](repeating: 0, count: 32)
            let status = SecRandomCopyBytes(kSecRandomDefault, key.count, &key)
            return status == errSecSuccess ? Data(key) : nil
        }, access: {
            return databaseDeviceKeyAccess(bundleURL: bundleURL)
        }, dataProtectionEntitled: { accessGroup in
            return try entitlements.entitled(accessGroup)
        })
    }
}

private enum DatabaseDeviceKeyLookup {
    case found(Data)
    case damaged
    case notFound
    case missingEntitlement
    case failed
}

@available(macOS 10.15, *)
private func logDatabaseDeviceKeyStatus(_ status: OSStatus, operation: String, query: [String: Any]) {
    guard status != errSecSuccess && status != errSecItemNotFound && status != errSecDuplicateItem else {
        return
    }
    let store = query[kSecUseDataProtectionKeychain as String] as? Bool == true ? "data-protection" : "file"
    Logger.shared.log("DatabaseKey", "keychain \(operation) \(store) status \(status)")
}

@available(macOS 10.15, *)
private func lookupDatabaseDeviceKey(_ query: [String: Any], keychain: DatabaseDeviceKeychain) -> DatabaseDeviceKeyLookup {
    var search = query
    search[kSecReturnData as String] = true
    search[kSecMatchLimit as String] = kSecMatchLimitOne
    let (status, data) = keychain.copy(search)
    logDatabaseDeviceKeyStatus(status, operation: "read", query: search)
    switch status {
    case errSecSuccess:
        guard let data, data.count == 32 else {
            return .damaged
        }
        return .found(data)
    case errSecItemNotFound:
        return .notFound
    case errSecMissingEntitlement:
        return .missingEntitlement
    default:
        return .failed
    }
}

@available(macOS 10.15, *)
func readDatabaseDeviceKey(service: String, account: String, accessGroup: String, create: Bool, keychain: DatabaseDeviceKeychain) -> DatabaseDeviceKey {
    let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecAttrSynchronizable as String: false
    ]
    var dataProtectionQuery = base
    dataProtectionQuery[kSecUseDataProtectionKeychain as String] = true
    dataProtectionQuery[kSecAttrAccessGroup as String] = accessGroup
    var fileQuery = base
    fileQuery[kSecUseDataProtectionKeychain as String] = false
    guard let entitled = try? keychain.dataProtectionEntitled(accessGroup) else {
        return DatabaseDeviceKey.unavailable()
    }
    let dataProtection: DatabaseDeviceKeyLookup = entitled ? lookupDatabaseDeviceKey(dataProtectionQuery, keychain: keychain) : .notFound
    if case let .found(key) = dataProtection {
        return DatabaseDeviceKey.available(key)
    }
    let file = lookupDatabaseDeviceKey(fileQuery, keychain: keychain)
    if case let .found(key) = file {
        return DatabaseDeviceKey.available(key)
    }
    for lookup in [dataProtection, file] {
        if case .damaged = lookup {
            return DatabaseDeviceKey.damaged()
        }
    }
    guard case .notFound = dataProtection, case .notFound = file else {
        return DatabaseDeviceKey.unavailable()
    }
    guard create else {
        return DatabaseDeviceKey.missing()
    }
    var insert: [String: Any]
    if entitled {
        insert = dataProtectionQuery
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    } else {
        guard let access = keychain.access() else {
            return DatabaseDeviceKey.unavailable()
        }
        insert = fileQuery
        insert[kSecAttrAccess as String] = access
    }
    guard let key = keychain.random() else {
        return DatabaseDeviceKey.unavailable()
    }
    insert[kSecValueData as String] = key
    let added = keychain.add(insert)
    logDatabaseDeviceKeyStatus(added, operation: "add", query: insert)
    guard added == errSecSuccess || added == errSecDuplicateItem else {
        return DatabaseDeviceKey.unavailable()
    }
    return readDatabaseDeviceKey(service: service, account: account, accessGroup: accessGroup, create: false, keychain: keychain)
}

@available(macOS 10.15, *)
func readDatabaseDeviceKey(rootPath: String, create: Bool, environment: PasscodeEnvironment = .shared, keychain: DatabaseDeviceKeychain = .system()) -> DatabaseDeviceKey {
    guard let group = try? environment.sharedAccessGroup() else {
        Logger.shared.log("DatabaseKey", "shared access group unavailable")
        return DatabaseDeviceKey.unavailable()
    }
    return readDatabaseDeviceKey(service: PasscodeKeychainScope.service(databaseDeviceKeyService, environment: environment), account: databaseDeviceKeyAccount(rootPath: rootPath), accessGroup: group, create: create, keychain: keychain)
}

#if !SHARE
@available(macOS 10.15, *)
private func deleteDatabaseDeviceKeyItems(_ query: [String: Any], delete: ([String: Any]) -> OSStatus) -> OSStatus {
    var status = delete(query)
    var deleted = 0
    while status == errSecSuccess && deleted < 8 {
        deleted += 1
        status = delete(query)
    }
    return deleted > 0 && status == errSecItemNotFound ? errSecSuccess : status
}

@available(macOS 10.15, *)
func deleteDatabaseDeviceKey(service: String, account: String, accessGroup: String, keychain: DatabaseDeviceKeychain, delete: ([String: Any]) -> OSStatus) -> Bool {
    let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecAttrSynchronizable as String: false
    ]
    var dataProtectionQuery = base
    dataProtectionQuery[kSecUseDataProtectionKeychain as String] = true
    dataProtectionQuery[kSecAttrAccessGroup as String] = accessGroup
    var fileQuery = base
    fileQuery[kSecUseDataProtectionKeychain as String] = false
    guard let entitled = try? keychain.dataProtectionEntitled(accessGroup) else {
        return false
    }
    let dataProtection = entitled ? deleteDatabaseDeviceKeyItems(dataProtectionQuery, delete: delete) : errSecItemNotFound
    let file = deleteDatabaseDeviceKeyItems(fileQuery, delete: delete)
    guard [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(dataProtection), [errSecSuccess, errSecItemNotFound, errSecNoSuchKeychain].contains(file) else {
        return false
    }
    for query in entitled ? [dataProtectionQuery, fileQuery] : [fileQuery] {
        switch lookupDatabaseDeviceKey(query, keychain: keychain) {
        case .found, .damaged:
            return false
        default:
            break
        }
    }
    return true
}

@available(macOS 10.15, *)
func deleteDatabaseDeviceKey(rootPath: String, environment: PasscodeEnvironment = .shared, keychain: DatabaseDeviceKeychain = .system(), delete: ([String: Any]) -> OSStatus = { SecItemDelete($0 as CFDictionary) }) -> Bool {
    guard let group = try? environment.sharedAccessGroup() else {
        return false
    }
    return deleteDatabaseDeviceKey(service: PasscodeKeychainScope.service(databaseDeviceKeyService, environment: environment), account: databaseDeviceKeyAccount(rootPath: rootPath), accessGroup: group, keychain: keychain, delete: delete)
}
#endif

func configureDatabaseDeviceKey() {
    guard #available(macOS 10.15, *) else { return }
    let owner = PasscodeEnvironment.shared.isMainApp
    AppEncryptionParameters.setDeviceKeyProvider({ rootPath, create in
        return readDatabaseDeviceKey(rootPath: rootPath, create: create && owner)
    }, owner: owner)
}

func migrateLegacyAccountPasscode(_ challenge: PostboxAccessChallengeData, encryption: AppEncryptionParameters, migrated: (String) -> Void = { _ in }) -> Bool {
    let value: String
    switch challenge {
    case let .numericalPassword(current), let .plaintextPassword(current):
        guard !current.isEmpty else { return false }
        value = current
    default:
        return false
    }
    guard encryption.decrypt() != nil else { return false }
    if encryption.hasPasscode() { return true }
    guard encryption.change(value) && encryption.hasPasscode() && encryption.decrypt() != nil else {
        return false
    }
    migrated(value)
    return true
}

func makeAccountManagerAccessChallenge(basePath: String, isTemporary: Bool, isReadOnly: Bool) -> AccountManagerAccessChallenge {
    let isMainProcess = PasscodeEnvironment.shared.isMainApp
    return AccountManagerAccessChallenge(prepare: { isFreshInstallation in
        guard #available(macOS 10.15, *) else {
            return
        }
        _ = try PasscodeEnvironment.shared.sharedAccessGroup()
        PasscodeCredentialStore.shared.configureLock(directory: basePath)
        #if !SHARE
        if isMainProcess && !isTemporary && !isReadOnly {
            migrateWalletKeychainScopeIfNeeded(basePath: basePath, isFreshInstallation: isFreshInstallation)
        }
        if isMainProcess && !isTemporary && !isReadOnly && isFreshInstallation {
            try resetWalletLocalSecrets()
        }
        if isMainProcess, UserDefaults.standard.bool(forKey: walletPasscodeCredentialManagedKey) {
            if try PasscodeCredentialStore.shared.hasStoredCredential() {
                PasscodeCredentialStore.shared.requireExistingCredential()
            } else if !isTemporary && !isReadOnly {
                try resetWalletLocalSecrets()
            }
        }
        #endif
    }, resolve: { current, _ in
        switch current {
        case let .numericalPassword(value)?, let .plaintextPassword(value)?:
            if !value.isEmpty { return nil }
        default:
            break
        }
        let encryption = AppEncryptionParameters(path: (basePath as NSString).deletingLastPathComponent)
        let hasPasscode = encryption.hasPasscode()
        guard current?.isLockable != hasPasscode else { return nil }
        if hasPasscode {
            switch encryption.status() {
            case .wrongPasscode, .recoveryPending:
                break
            default:
                return nil
            }
        }
        let challenge: PostboxAccessChallengeData = hasPasscode ? .plaintextPassword(value: "") : .none
        return challenge
    }, finishInitialization: {
        guard #available(macOS 10.15, *), isMainProcess else {
            return
        }
        try PasscodeCredentialStore.shared.resumeCleanup()
    })
}

enum AccountsMetadataAccess: Equatable {
    case encrypted
    case plaintext
    case blocked(AppEncryptionStatus)
}

func accountsMetadataAccess(deviceKey: DatabaseDeviceKeyStatus, database: ValueBoxDatabaseKeyState, guardDatabase: ValueBoxDatabaseKeyState, owner: Bool, deviceKeyVerified: () -> Bool, plaintextEnvelopeStatus: (() -> AppEncryptionStatus)? = nil) -> AccountsMetadataAccess {
    let states = [database, guardDatabase]
    for state in states {
        if case .unavailable = state {
            return .blocked(.databaseUnavailable)
        }
    }
    if deviceKey == .available {
        if states.allSatisfy({ $0 == .missing || $0 == .plaintext || $0 == .current }) {
            return .encrypted
        }
        if owner && deviceKeyVerified() {
            return .encrypted
        }
        return .blocked(.deviceKeyMismatch)
    }
    if states.allSatisfy({ $0 == .missing || $0 == .plaintext }) {
        if let status = plaintextEnvelopeStatus?() {
            switch status {
            case .ok, .wrongPasscode, .recoveryPending:
                break
            default:
                return .blocked(status)
            }
        }
        return .plaintext
    }
    switch deviceKey {
    case .missing:
        return .blocked(.deviceKeyMissing)
    case .damaged:
        return .blocked(.deviceKeyDamaged)
    default:
        return .blocked(.deviceKeyUnavailable)
    }
}

func databaseEnvelopeVerifiesDeviceKey(rootPath: String, status: AppEncryptionStatus) -> Bool {
    guard let handle = FileHandle(forReadingAtPath: (rootPath as NSString).appendingPathComponent(".tempkeyEncrypted.v2")) else {
        return false
    }
    defer {
        handle.closeFile()
    }
    guard handle.readData(ofLength: 8) == Data("TGKEY003".utf8) else {
        return false
    }
    switch status {
    case .ok, .wrongPasscode, .recoveryPending:
        return true
    default:
        return false
    }
}

enum ProfileDataFormat {
    static let current = 1
    static let markerName = ".data-format"
}

enum ProfileDataAccess: Equatable {
    case allowed
    case newerFormat(Int)
}

let legacyGuardFirstBuild = 283507

func parseBuildNumber(_ value: String) -> Int? {
    let leading = value.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    guard !leading.isEmpty, leading.count <= 12, leading.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }), let build = Int(leading), build > 0 else {
        return nil
    }
    return build
}

func bundleBuildNumber(_ info: [String: Any]?) -> Int? {
    guard let value = info?["CFBundleVersion"] as? String else {
        return nil
    }
    return parseBuildNumber(value)
}

func parseProfileDataFormat(_ value: String) -> Int? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 9, trimmed.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }), let format = Int(trimmed), format > 0 else {
        return nil
    }
    return format
}

private func profileDataFormatFile(_ rootPath: String) -> URL {
    return URL(fileURLWithPath: rootPath, isDirectory: true).appendingPathComponent(ProfileDataFormat.markerName, isDirectory: false)
}

func readProfileDataFormat(rootPath: String) -> Int? {
    return PlatformFiles.contents(profileDataFormatFile(rootPath), maximumLength: 64).flatMap { String(bytes: $0, encoding: .utf8) }.flatMap(parseProfileDataFormat)
}

func profileDataAccess(rootPath: String, supported: Int = ProfileDataFormat.current) -> ProfileDataAccess {
    guard let recorded = readProfileDataFormat(rootPath: rootPath), recorded > supported else {
        return .allowed
    }
    return .newerFormat(recorded)
}

func recordProfileDataFormat(rootPath: String, format: Int = ProfileDataFormat.current) -> Bool {
    guard format > 0 else {
        return false
    }
    if let current = readProfileDataFormat(rootPath: rootPath), current >= format {
        return true
    }
    let file = profileDataFormatFile(rootPath)
    let staging = URL(fileURLWithPath: file.path + ".staging-" + UUID().uuidString)
    guard PlatformFiles.create(staging, with: [UInt8]("\(format)\n".utf8)) else {
        return false
    }
    if let current = readProfileDataFormat(rootPath: rootPath), current >= format {
        PlatformFiles.remove(staging)
        return true
    }
    guard PlatformFiles.move(staging, over: file) else {
        PlatformFiles.remove(staging)
        return false
    }
    _ = PlatformFiles.synchronize(file.deletingLastPathComponent())
    return (readProfileDataFormat(rootPath: rootPath) ?? 0) >= format
}

#if !SHARE
struct ApplicationCopyInfo: Equatable {
    var build: Int?
    var source: String?
    var fromAppStore: Bool
}

func olderApplicationCopies(_ candidates: [URL], running: URL, runningSource: String?, below build: Int, info: (URL) -> ApplicationCopyInfo?) -> [URL] {
    guard let runningSource, !runningSource.isEmpty else {
        return []
    }
    let runningPath = running.resolvingSymlinksInPath().standardizedFileURL.path
    var seen = Set<String>()
    return candidates.filter { url in
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path != runningPath, !path.hasPrefix(runningPath + "/"), !runningPath.hasPrefix(path + "/"), seen.insert(path).inserted, let copy = info(url), !copy.fromAppStore, copy.source == runningSource, let candidate = copy.build else {
            return false
        }
        return candidate < build
    }
}

func openLocalWipeLock(rootPath: String) -> Int32 {
    return open(rootPath, O_RDONLY | O_CLOEXEC)
}

func tryLocalWipeLock(_ descriptor: Int32) -> Bool {
    guard descriptor >= 0 else {
        return true
    }
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
        switch errno {
        case EINTR:
            continue
        case EWOULDBLOCK:
            return false
        default:
            return true
        }
    }
    return true
}

func acquireLocalWipeLock(rootPath: String) -> Int32 {
    let descriptor = openLocalWipeLock(rootPath: rootPath)
    guard descriptor >= 0 else {
        return -1
    }
    while flock(descriptor, LOCK_EX) != 0 {
        if errno != EINTR {
            close(descriptor)
            return -1
        }
    }
    return descriptor
}

func releaseLocalWipeLock(_ descriptor: Int32) {
    if descriptor >= 0 {
        close(descriptor)
    }
}

func eraseProfile(rootPath: String?) -> Bool {
    guard let rootPath else { return false }
    let lock = acquireLocalWipeLock(rootPath: rootPath)
    guard writeLocalWipeMarker(rootPath: rootPath) else {
        releaseLocalWipeLock(lock)
        Logger.shared.log("LocalWipe", "marker could not be written, logout aborted")
        return false
    }
    let shredded = shredLocalDatabaseKey(rootPath: rootPath, deleteDeviceKey: deleteDatabaseDeviceKeyIfSupported)
    if #available(macOS 10.15, *) { _ = try? resetWalletLocalSecrets() }
    Logger.shared.log("LocalWipe", "marker written, key shredded: \(shredded)")
    return true
}

func deleteDatabaseDeviceKeyIfSupported(rootPath: String) -> Bool {
    guard #available(macOS 10.15, *) else {
        return true
    }
    return deleteDatabaseDeviceKey(rootPath: rootPath)
}
#endif
