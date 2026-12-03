import Foundation
import Security
import TelegramCore
import Postbox
import PasscodeCore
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

func databaseDeviceKeyAccount(rootPath: String) -> String {
    return "profile." + ((rootPath as NSString).standardizingPath as NSString).lastPathComponent
}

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
            var key = Data(count: 32)
            let status = key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
            return status == errSecSuccess ? key : nil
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

#if !SHARE
func databaseKeyAfterUnlock(_ encryption: AppEncryptionParameters, unlocked: DeviceSpecificEncryptionParameters) -> DeviceSpecificEncryptionParameters {
    guard unlocked.previousKey == nil, encryption.rotationRequested() else {
        return unlocked
    }
    let began = encryption.beginRotation()
    guard let rotated = encryption.decrypt() else {
        Logger.shared.log("DatabaseKey", "rotation began: \(began), the envelope could not be read again; keeping the unlocked key")
        return unlocked
    }
    let opensUnlocked = rotated.key == unlocked.key && rotated.salt == unlocked.salt
    let keepsUnlocked = rotated.previousKey == unlocked.key && rotated.previousSalt == unlocked.salt
    Logger.shared.log("DatabaseKey", "rotation began: \(began), rotating: \(keepsUnlocked)")
    return opensUnlocked || keepsUnlocked ? rotated : unlocked
}

final class ColdStartLaunchFlow {
    private let encryption: AppEncryptionParameters
    private let openAccountsMetadata: () -> AppEncryptionStatus
    private let launch: (DeviceSpecificEncryptionParameters) -> AppEncryptionStatus
    private let passcodeAccepted: (String) -> Void
    private var launched = false

    init(encryption: AppEncryptionParameters, openAccountsMetadata: @escaping () -> AppEncryptionStatus, launch: @escaping (DeviceSpecificEncryptionParameters) -> AppEncryptionStatus, passcodeAccepted: @escaping (String) -> Void) {
        self.encryption = encryption
        self.openAccountsMetadata = openAccountsMetadata
        self.launch = launch
        self.passcodeAccepted = passcodeAccepted
    }

    private func launchOnce(_ unlocked: DeviceSpecificEncryptionParameters) -> AppEncryptionStatus {
        guard !launched else { return .ok }
        let status = launch(unlocked)
        launched = status == .ok
        return status
    }

    func launchWithoutPasscode() -> Bool {
        guard !launched else { return true }
        guard openAccountsMetadata() == .ok, !encryption.hasPasscode(), let unlocked = encryption.decrypt() else {
            return false
        }
        return launchOnce(unlocked) == .ok
    }

    func initialStatus() -> AppEncryptionStatus {
        guard !launched else { return .ok }
        let metadata = openAccountsMetadata()
        return metadata == .ok ? encryption.status() : metadata
    }

    func retry() -> AppEncryptionStatus {
        guard !launched else { return .ok }
        encryption.retryAccess()
        let metadata = openAccountsMetadata()
        guard metadata == .ok else {
            return metadata
        }
        encryption.applyPasscode(AppEncryptionParameters.defaultKey())
        let status = encryption.status()
        guard status == .ok else {
            return status
        }
        if !encryption.hasPasscode(), let unlocked = encryption.decrypt() {
            return launchOnce(unlocked)
        }
        return encryption.passcodeState() == .set ? .wrongPasscode : .deviceKeyUnavailable
    }

    func passcodeState() -> AppPasscodeState {
        return launched ? .notSet : encryption.passcodeState()
    }

    func check(_ passcode: String) -> AppEncryptionStatus {
        guard !launched else { return .ok }
        guard passcode != AppEncryptionParameters.defaultKey() else {
            return .wrongPasscode
        }
        let metadata = openAccountsMetadata()
        guard metadata == .ok else {
            return metadata
        }
        encryption.applyPasscode(passcode)
        if let unlocked = encryption.decrypt() {
            passcodeAccepted(passcode)
            return launchOnce(unlocked)
        }
        let status = encryption.status()
        return status == .ok ? retry() : status
    }
}
#endif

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

func readProfileDataFormat(rootPath: String) -> Int? {
    let path = (rootPath as NSString).appendingPathComponent(ProfileDataFormat.markerName)
    let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else {
        return nil
    }
    defer { close(descriptor) }
    var attributes = stat()
    guard fstat(descriptor, &attributes) == 0, (attributes.st_mode & S_IFMT) == S_IFREG, attributes.st_size > 0, attributes.st_size <= 64 else {
        return nil
    }
    var buffer = [UInt8](repeating: 0, count: Int(attributes.st_size))
    var offset = 0
    while offset < buffer.count {
        let count = buffer.withUnsafeMutableBytes { bytes in
            read(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
        }
        if count < 0 && errno == EINTR {
            continue
        }
        if count <= 0 {
            return nil
        }
        offset += count
    }
    guard let text = String(bytes: buffer, encoding: .utf8) else {
        return nil
    }
    return parseProfileDataFormat(text)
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
    let path = (rootPath as NSString).appendingPathComponent(ProfileDataFormat.markerName)
    let staging = path + ".staging-" + UUID().uuidString
    let contents = Data("\(format)\n".utf8)
    let descriptor = open(staging, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else {
        return false
    }
    var success = contents.withUnsafeBytes { buffer -> Bool in
        guard let base = buffer.baseAddress else {
            return false
        }
        var offset = 0
        while offset < buffer.count {
            let count = write(descriptor, base.advanced(by: offset), buffer.count - offset)
            if count < 0 && errno == EINTR {
                continue
            }
            if count <= 0 {
                return false
            }
            offset += count
        }
        return true
    }
    if success {
        success = fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
    }
    close(descriptor)
    if success, let current = readProfileDataFormat(rootPath: rootPath), current >= format {
        unlink(staging)
        return true
    }
    if success {
        success = rename(staging, path) == 0
    }
    if !success {
        unlink(staging)
        return false
    }
    let directory = open(rootPath, O_RDONLY | O_CLOEXEC)
    if directory >= 0 {
        if fcntl(directory, F_FULLFSYNC) != 0 {
            fsync(directory)
        }
        close(directory)
    }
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
#endif

let localWipeMarkerName = ".local-wipe-pending"

func localWipeMarkerContents(rootPath: String) -> Data {
    return Data(("telegram.local-wipe.v1\n" + databaseDeviceKeyAccount(rootPath: rootPath) + "\n").utf8)
}

func localWipeMarkerExists(rootPath: String) -> Bool {
    var attributes = stat()
    return lstat((rootPath as NSString).appendingPathComponent(localWipeMarkerName), &attributes) == 0 || errno != ENOENT
}

#if !SHARE
enum LocalWipeResult: Equatable {
    case notPending
    case invalidMarker(removed: Bool)
    case wiped(deviceKeyDeleted: Bool)
    case failed
}

let localWipeLeftoverPrefix = ".wipe-leftover-"

func isLocalWipePending(rootPath: String) -> Bool {
    let path = (rootPath as NSString).appendingPathComponent(localWipeMarkerName)
    let expected = localWipeMarkerContents(rootPath: rootPath)
    var attributes = stat()
    guard lstat(path, &attributes) == 0, (attributes.st_mode & S_IFMT) == S_IFREG, attributes.st_size == off_t(expected.count) else {
        return false
    }
    return (try? Data(contentsOf: URL(fileURLWithPath: path))) == expected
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

private func synchronizeLocalWipeDirectory(_ path: String) -> Bool {
    let descriptor = open(path, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else {
        return false
    }
    defer { close(descriptor) }
    return fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
}

func writeLocalWipeMarker(rootPath: String) -> Bool {
    let path = (rootPath as NSString).appendingPathComponent(localWipeMarkerName)
    let staging = path + ".staging"
    let contents = localWipeMarkerContents(rootPath: rootPath)
    unlink(staging)
    let descriptor = open(staging, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else {
        return false
    }
    var success = contents.withUnsafeBytes { buffer -> Bool in
        guard let base = buffer.baseAddress else {
            return false
        }
        var offset = 0
        while offset < buffer.count {
            let count = write(descriptor, base.advanced(by: offset), buffer.count - offset)
            if count < 0 && errno == EINTR {
                continue
            }
            if count <= 0 {
                return false
            }
            offset += count
        }
        return true
    }
    if success {
        success = fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
    }
    close(descriptor)
    if success {
        success = rename(staging, path) == 0
    }
    if !success {
        unlink(staging)
        return false
    }
    return synchronizeLocalWipeDirectory(rootPath) && isLocalWipePending(rootPath: rootPath)
}

private func localWipeEntryExists(_ path: String) -> Bool {
    var attributes = stat()
    return lstat(path, &attributes) == 0 || errno != ENOENT
}

private func makeLocalWipeDirectoriesWritable(_ path: String) {
    var attributes = stat()
    guard lstat(path, &attributes) == 0, (attributes.st_mode & S_IFMT) == S_IFDIR else {
        return
    }
    _ = fchmodat(AT_FDCWD, path, (attributes.st_mode & 0o7777) | S_IRWXU, AT_SYMLINK_NOFOLLOW)
    for entry in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
        makeLocalWipeDirectoriesWritable((path as NSString).appendingPathComponent(entry))
    }
}

private func removeLocalWipeItem(_ path: String) -> Bool {
    if (try? FileManager.default.removeItem(atPath: path)) != nil || !localWipeEntryExists(path) {
        return true
    }
    makeLocalWipeDirectoriesWritable(path)
    return (try? FileManager.default.removeItem(atPath: path)) != nil || !localWipeEntryExists(path)
}

private func quarantineLocalWipeEntries(rootPath: String, removeFirst: Bool, where matches: (String) -> Bool) -> Bool {
    var attempts = 0
    while true {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
            return false
        }
        let remaining = entries.filter { !$0.hasPrefix(localWipeLeftoverPrefix) && matches($0) }
        if remaining.isEmpty {
            _ = synchronizeLocalWipeDirectory(rootPath)
            return true
        }
        if attempts == 3 {
            return false
        }
        attempts += 1
        for entry in remaining {
            let path = (rootPath as NSString).appendingPathComponent(entry)
            if removeFirst && removeLocalWipeItem(path) {
                continue
            }
            if rename(path, (rootPath as NSString).appendingPathComponent(localWipeLeftoverPrefix + UUID().uuidString)) == 0 {
                continue
            }
            _ = removeLocalWipeItem(path)
        }
    }
}

private func truncateLocalWipeFiles(_ path: String) {
    var attributes = stat()
    guard lstat(path, &attributes) == 0 else {
        return
    }
    switch attributes.st_mode & S_IFMT {
    case S_IFDIR:
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            truncateLocalWipeFiles((path as NSString).appendingPathComponent(entry))
        }
    case S_IFREG:
        guard attributes.st_nlink == 1, attributes.st_size > 0 else {
            return
        }
        let descriptor = open(path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            return
        }
        defer { close(descriptor) }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG, opened.st_nlink == 1, opened.st_ino == attributes.st_ino, opened.st_dev == attributes.st_dev else {
            return
        }
        _ = ftruncate(descriptor, 0)
    default:
        return
    }
}

func removeLocalWipeLeftovers(rootPath: String) -> Int {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return 0
    }
    var remaining = 0
    for entry in entries where entry.hasPrefix(localWipeLeftoverPrefix) {
        let path = (rootPath as NSString).appendingPathComponent(entry)
        if removeLocalWipeItem(path) {
            continue
        }
        truncateLocalWipeFiles(path)
        remaining += 1
    }
    return remaining
}

func deleteDatabaseDeviceKeyIfSupported(rootPath: String) -> Bool {
    guard #available(macOS 10.15, *) else {
        return true
    }
    return deleteDatabaseDeviceKey(rootPath: rootPath)
}

func shredLocalDatabaseKey(rootPath: String, deleteDeviceKey: (String) -> Bool = deleteDatabaseDeviceKeyIfSupported(rootPath:)) -> Bool {
    let removed = quarantineLocalWipeEntries(rootPath: rootPath, removeFirst: true, where: { $0.hasPrefix(".tempkey") })
    let deleted = deleteDeviceKey(rootPath)
    return removed && deleted
}

func performPendingLocalWipe(rootPath: String, holdingLock: Bool = false, deleteDeviceKey: (String) -> Bool = deleteDatabaseDeviceKeyIfSupported(rootPath:)) -> LocalWipeResult {
    let lock = holdingLock ? -1 : acquireLocalWipeLock(rootPath: rootPath)
    defer { releaseLocalWipeLock(lock) }
    let marker = (rootPath as NSString).appendingPathComponent(localWipeMarkerName)
    guard isLocalWipePending(rootPath: rootPath) else {
        guard localWipeEntryExists(marker) else {
            return .notPending
        }
        return .invalidMarker(removed: removeLocalWipeItem(marker))
    }
    _ = quarantineLocalWipeEntries(rootPath: rootPath, removeFirst: true, where: { $0.hasPrefix(".tempkey") })
    let deviceKeyDeleted = deleteDeviceKey(rootPath)
    guard quarantineLocalWipeEntries(rootPath: rootPath, removeFirst: false, where: { $0 != localWipeMarkerName }) else {
        return .failed
    }
    guard unlink(marker) == 0 || errno == ENOENT else {
        return .failed
    }
    _ = synchronizeLocalWipeDirectory(rootPath)
    return .wiped(deviceKeyDeleted: deviceKeyDeleted)
}
#endif
