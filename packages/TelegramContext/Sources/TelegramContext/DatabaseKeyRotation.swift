import BuildConfig
import Foundation
import PlatformServices
import TelegramCore

public func databaseEncryptionParameters(_ parameters: DeviceSpecificEncryptionParameters, forceEncryptionIfNoSet: Bool = true) -> EngineValueBoxEncryptionParameters? {
    guard let key = EngineValueBoxEncryptionParameters.Key(data: parameters.key), let salt = EngineValueBoxEncryptionParameters.Salt(data: parameters.salt) else {
        return nil
    }
    var previous: EngineValueBoxEncryptionParameters.Previous?
    if parameters.previousKey != nil || parameters.previousSalt != nil {
        guard let previousKeyData = parameters.previousKey, let previousSaltData = parameters.previousSalt, let previousKey = EngineValueBoxEncryptionParameters.Key(data: previousKeyData), let previousSalt = EngineValueBoxEncryptionParameters.Salt(data: previousSaltData) else {
            return nil
        }
        previous = EngineValueBoxEncryptionParameters.Previous(key: previousKey, salt: previousSalt)
    }
    return EngineValueBoxEncryptionParameters(forceEncryptionIfNoSet: forceEncryptionIfNoSet, key: key, salt: salt, previous: previous)
}

public struct AccountsMetadataProbe {
    public let deviceKey: DatabaseDeviceKeyStatus
    public let encryptionParameters: EngineValueBoxEncryptionParameters?
    public let database: EngineValueBoxDatabaseKeyState
    public let guardDatabase: EngineValueBoxDatabaseKeyState
}

private func unknownKeyProbeParameters() -> EngineValueBoxEncryptionParameters {
    let key = Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) })
    let salt = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) })
    return EngineValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: EngineValueBoxEncryptionParameters.Key(data: key)!, salt: EngineValueBoxEncryptionParameters.Salt(data: salt)!)
}

func accountsMetadataEncryptionParameters(rootPath: String, owner: Bool) -> (DatabaseDeviceKeyStatus, EngineValueBoxEncryptionParameters?) {
    var status = DatabaseDeviceKeyStatus.unavailable
    let metadata = AppEncryptionParameters.accountsMetadataEncryption(withPath: rootPath, status: &status)
    guard status == .available else {
        return (status, nil)
    }
    guard let metadata, let key = EngineValueBoxEncryptionParameters.Key(data: metadata.key), let salt = EngineValueBoxEncryptionParameters.Salt(data: metadata.salt) else {
        return (.damaged, nil)
    }
    return (.available, EngineValueBoxEncryptionParameters(forceEncryptionIfNoSet: owner, key: key, salt: salt))
}

public func probeAccountsMetadata(rootPath: String, basePath: String, owner: Bool) -> AccountsMetadataProbe {
    let (deviceKey, parameters) = accountsMetadataEncryptionParameters(rootPath: rootPath, owner: owner)
    let probing = parameters ?? unknownKeyProbeParameters()
    let database = EngineSqliteValueBox.probeDatabaseKeyState(basePath: basePath + "/db", encryptionParameters: probing)
    let guardDatabase = EngineSqliteValueBox.probeDatabaseKeyState(basePath: basePath + "/guard_db", encryptionParameters: probing)
    return AccountsMetadataProbe(deviceKey: deviceKey, encryptionParameters: parameters, database: database, guardDatabase: guardDatabase)
}

#if !SHARE
let databaseKeyDatabaseFileName = "db_sqlite"
let accountsMetadataDirectoryName = "accounts-metadata"
let databaseKeyExportDirectoryName = databaseKeyDatabaseFileName + "-reencrypt"
let databaseKeyMigrationFailuresName = ".database-key-migration-failures"
let databaseKeySystemLibraryDirectoryName = "Library"
let databaseKeyWalPendingCode: Int32 = 5

struct DatabaseKeyDatabases: Equatable {
    let basePaths: [String]
    let complete: Bool
}

private func databaseKeyIsMissingFileError(_ error: Error) -> Bool {
    let error = error as NSError
    if error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
        return true
    }
    let causes = [error, error.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
    return causes.contains { $0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOENT) }
}

private func databaseKeyPath(_ path: String, isInside root: String) -> Bool {
    return path == root || path.hasPrefix(root + "/")
}

func databaseKeyDatabases(rootPath: String, accountsMetadata: Bool = false) -> DatabaseKeyDatabases {
    guard let root = PlatformFiles.canonicalPath(rootPath), PlatformFiles.kind(URL(fileURLWithPath: root)) == .directory else {
        return DatabaseKeyDatabases(basePaths: [], complete: false)
    }
    var complete = true
    var basePaths = Set<String>()
    var roots: [(URL, Bool)] = [(URL(fileURLWithPath: root, isDirectory: true), true)]
    while !roots.isEmpty {
        let (directory, isProfileRoot) = roots.removeFirst()
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        } catch {
            complete = complete && databaseKeyIsMissingFileError(error)
            continue
        }
        for url in entries {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                if name == databaseKeyDatabaseFileName {
                    basePaths.insert(url.deletingLastPathComponent().path)
                    continue
                }
                guard let target = PlatformFiles.canonicalPath(url.path) else {
                    complete = false
                    continue
                }
                if PlatformFiles.kind(URL(fileURLWithPath: target)) == .directory && !databaseKeyPath(target, isInside: root) {
                    complete = false
                }
                continue
            }
            if values?.isDirectory == true {
                if PlatformFiles.kind(url) == .other {
                    complete = false
                } else if name == databaseKeyExportDirectoryName || isProfileRoot && (name == accountsMetadataDirectoryName && !accountsMetadata || name == databaseKeySystemLibraryDirectoryName || name.hasPrefix(localWipeLeftoverPrefix)) {
                    continue
                } else if name == "media" && url.deletingLastPathComponent().lastPathComponent == "postbox" {
                    for storage in ["storage", "cache-storage"] {
                        let storageURL = url.appendingPathComponent(storage, isDirectory: true)
                        switch PlatformFiles.kind(storageURL) {
                        case .directory: roots.append((storageURL, false))
                        case .missing: break
                        case .file, .other: complete = false
                        }
                    }
                } else {
                    roots.append((url, false))
                }
                continue
            }
            if name == databaseKeyDatabaseFileName {
                basePaths.insert(url.deletingLastPathComponent().path)
            }
        }
    }
    return DatabaseKeyDatabases(basePaths: basePaths.sorted(), complete: complete)
}

func databaseKeyRotationCanFinish(_ states: [EngineValueBoxDatabaseKeyState]) -> Bool {
    return states.allSatisfy { state in
        switch state {
        case .missing, .plaintext, .current, .unreadable:
            return true
        case .previous, .unavailable:
            return false
        }
    }
}

func databaseKeySweepParameters(_ encryptionParameters: EngineValueBoxEncryptionParameters) -> EngineValueBoxEncryptionParameters {
    return encryptionParameters.withForceEncryptionIfNoSet(false)
}

func databaseKeyUnreadableReason(_ probe: EngineValueBoxDatabaseKeyProbe, hasPrevious: Bool) -> Int32? {
    for code in hasPrevious ? [probe.currentKeyCode, probe.previousKeyCode] : [probe.currentKeyCode] {
        guard let code else {
            return 1
        }
        if !EngineSqliteValueBox.isKeyMismatchCode(code) {
            return code
        }
    }
    return nil
}

func databaseKeyWalPending(basePath: String) -> Bool {
    let log = basePath + "/" + databaseKeyDatabaseFileName + "-wal"
    return PlatformFiles.kind(URL(fileURLWithPath: log)) == .other || databaseKeyFileSize(log) > 0
}

func databaseKeyState(basePath: String, encryptionParameters: EngineValueBoxEncryptionParameters) -> EngineValueBoxDatabaseKeyState {
    let parameters = databaseKeySweepParameters(encryptionParameters)
    let probe = EngineSqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: parameters)
    if probe.state == .unreadable {
        if let code = databaseKeyUnreadableReason(probe, hasPrevious: parameters.previous != nil) {
            return .unavailable(code)
        }
        if databaseKeyWalPending(basePath: basePath) {
            return .unavailable(databaseKeyWalPendingCode)
        }
    }
    return probe.state
}

func databaseKeyStates(rootPath: String, encryptionParameters: EngineValueBoxEncryptionParameters, accountsMetadata: Bool = false) -> [String: EngineValueBoxDatabaseKeyState]? {
    let databases = databaseKeyDatabases(rootPath: rootPath, accountsMetadata: accountsMetadata)
    guard databases.complete else {
        return nil
    }
    return Dictionary(uniqueKeysWithValues: databases.basePaths.map { ($0, databaseKeyState(basePath: $0, encryptionParameters: encryptionParameters)) })
}

func databaseKeyAccountDatabases(rootPath: String) -> [String] {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return []
    }
    let basePaths = entries.sorted().filter { $0.hasPrefix("account-") }.map { rootPath + "/" + $0 + "/postbox/db" }
    return basePaths.filter { databaseKeyFileSize($0 + "/" + databaseKeyDatabaseFileName) > 0 }
}

enum DatabaseKeyLaunchProbe: Equatable {
    case opens
    case keyMismatch
    case unknown(Int32)
}

func databaseKeyLaunchProbe(basePath: String, encryptionParameters: EngineValueBoxEncryptionParameters) -> DatabaseKeyLaunchProbe {
    let parameters = databaseKeySweepParameters(encryptionParameters)
    let probe = EngineSqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: parameters)
    switch probe.state {
    case .current, .previous, .plaintext, .missing:
        return .opens
    case let .unavailable(code):
        return .unknown(code)
    case .unreadable:
        guard let code = databaseKeyUnreadableReason(probe, hasPrevious: parameters.previous != nil) else {
            return databaseKeyWalPending(basePath: basePath) ? .unknown(databaseKeyWalPendingCode) : .keyMismatch
        }
        return .unknown(code)
    }
}

func databaseKeyLaunchVerdict(_ probes: [DatabaseKeyLaunchProbe]) -> AppEncryptionStatus? {
    if probes.isEmpty || probes.contains(.opens) {
        return nil
    }
    if probes.contains(where: { if case .unknown = $0 { return true }; return false }) {
        return .databaseUnavailable
    }
    return .deviceKeyMismatch
}

public enum DatabaseKeyLaunchPlan {
    case launch(EngineValueBoxEncryptionParameters)
    case migrate(EngineValueBoxEncryptionParameters)
    case blocked(AppEncryptionStatus)
}

public func prepareDatabaseKeyLaunch(rootPath: String, unlocked: DeviceSpecificEncryptionParameters, rotate: (DeviceSpecificEncryptionParameters) -> DeviceSpecificEncryptionParameters) -> DatabaseKeyLaunchPlan {
    guard let unlockedParameters = databaseEncryptionParameters(unlocked) else {
        return .blocked(.damaged)
    }
    let probes = databaseKeyAccountDatabases(rootPath: rootPath).map { databaseKeyLaunchProbe(basePath: $0, encryptionParameters: unlockedParameters) }
    if let blocked = databaseKeyLaunchVerdict(probes) {
        return .blocked(blocked)
    }
    guard let parameters = databaseEncryptionParameters(rotate(unlocked)) else {
        return .launch(unlockedParameters)
    }
    return parameters.previous == nil ? .launch(parameters) : .migrate(parameters)
}

struct DatabaseKeyMigrationFailure: Codable, Equatable {
    var count: Int
    var lastAttempt: Double
}

func databaseKeyMigrationBackoff(failures: Int) -> TimeInterval {
    guard failures > 0 else {
        return 0
    }
    return min(3600 * pow(2, Double(min(failures, 16) - 1)), 7 * 24 * 3600)
}

func loadDatabaseKeyMigrationFailures(rootPath: String) -> [String: DatabaseKeyMigrationFailure] {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: rootPath + "/" + databaseKeyMigrationFailuresName)), let failures = try? JSONDecoder().decode([String: DatabaseKeyMigrationFailure].self, from: data) else {
        return [:]
    }
    return failures
}

func storeDatabaseKeyMigrationFailures(_ failures: [String: DatabaseKeyMigrationFailure], rootPath: String) {
    let path = rootPath + "/" + databaseKeyMigrationFailuresName
    if failures.isEmpty {
        PlatformFiles.remove(URL(fileURLWithPath: path))
        return
    }
    if let data = try? JSONEncoder().encode(failures) {
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

public func databaseKeyAvailableSpace(path: String) -> Int64? {
    PlatformFiles.availableCapacity(URL(fileURLWithPath: path))
}

let launchStorageAmpleSpace: Int64 = 64 * 1024 * 1024
let launchStorageRequiredSpace = 4 * 1024 * 1024
let launchStorageCheckFileName = ".launch-storage-check"

public func profileStorageAcceptsWrites(rootPath: String, availableSpace: (String) -> Int64? = databaseKeyAvailableSpace(path:)) -> Bool {
    if let available = availableSpace(rootPath), available >= launchStorageAmpleSpace {
        return true
    }
    let url = URL(fileURLWithPath: rootPath).appendingPathComponent(launchStorageCheckFileName)
    defer {
        try? FileManager.default.removeItem(at: url)
    }
    do {
        try Data(count: launchStorageRequiredSpace).write(to: url)
        return true
    } catch {
        return false
    }
}

private func databaseKeyFileSize(_ path: String) -> Int64 {
    PlatformFiles.size(URL(fileURLWithPath: path)) ?? 0
}

let databaseKeyMigrationSpaceMargin: Int64 = 64 * 1024 * 1024

public enum DatabaseKeyMigrationSkip: Equatable {
    case space(needed: Int64, available: Int64?)
    case backoff(failures: Int)
}

public struct DatabaseKeyMigrationReport: Equatable {
    public var complete: Bool
    public var results: [String: EngineValueBoxDatabaseMigrationResult]
    public var skipped: [String: DatabaseKeyMigrationSkip]
}

public final class DatabaseKeyMigrationExitGuard {
    public static let shared = DatabaseKeyMigrationExitGuard()

    private let lock = NSLock()
    private var running = 0
    private var terminating = false

    public func enter() {
        lock.lock()
        if terminating {
            lock.unlock()
            DispatchSemaphore(value: 0).wait()
        }
        running += 1
        lock.unlock()
    }

    public func leave() {
        lock.lock()
        running -= 1
        lock.unlock()
    }

    public func applicationWillTerminate() {
        lock.lock()
        terminating = true
        let migrating = running > 0
        lock.unlock()
        if migrating {
            _exit(0)
        }
    }
}

public func migrateDatabaseKeyDatabases(rootPath: String, encryptionParameters: EngineValueBoxEncryptionParameters, accountsMetadata: Bool = false, now: Date = Date(), availableSpace: (String) -> Int64? = databaseKeyAvailableSpace(path:), progress: @escaping (Float) -> Void = { _ in }) -> DatabaseKeyMigrationReport {
    DatabaseKeyMigrationExitGuard.shared.enter()
    defer {
        DatabaseKeyMigrationExitGuard.shared.leave()
    }
    guard encryptionParameters.previous != nil else {
        return DatabaseKeyMigrationReport(complete: true, results: [:], skipped: [:])
    }
    let parameters = databaseKeySweepParameters(encryptionParameters)
    let databases = databaseKeyDatabases(rootPath: rootPath, accountsMetadata: accountsMetadata)
    var failures = loadDatabaseKeyMigrationFailures(rootPath: rootPath)
    let rootPrefix = (PlatformFiles.canonicalPath(rootPath) ?? rootPath) + "/"
    let relative: (String) -> String = { path in
        return path.hasPrefix(rootPrefix) ? String(path.dropFirst(rootPrefix.count)) : path
    }
    var skipped: [String: DatabaseKeyMigrationSkip] = [:]
    var pending: [(String, Int64)] = []
    for basePath in databases.basePaths where EngineSqliteValueBox.probeDatabaseKeyState(basePath: basePath, encryptionParameters: parameters) == .previous {
        if let failure = failures[relative(basePath)], now.timeIntervalSince1970 - failure.lastAttempt < databaseKeyMigrationBackoff(failures: failure.count) {
            skipped[basePath] = .backoff(failures: failure.count)
            continue
        }
        let databasePath = basePath + "/" + databaseKeyDatabaseFileName
        pending.append((basePath, databaseKeyFileSize(databasePath) + databaseKeyFileSize(databasePath + "-wal")))
    }
    let total = max(1, pending.reduce(Int64(0), { $0 + $1.1 }))
    var done: Int64 = 0
    var results: [String: EngineValueBoxDatabaseMigrationResult] = [:]
    let pollQueue = DispatchQueue(label: "org.telegram.database-key-migration-progress")
    progress(0.0)
    for (basePath, size) in pending {
        let needed = size + databaseKeyMigrationSpaceMargin
        let available = availableSpace(basePath)
        guard let available, available >= needed else {
            skipped[basePath] = .space(needed: needed, available: available)
            done += size
            progress(Float(Double(done) / Double(total)))
            continue
        }
        let exportPath = basePath + "/" + databaseKeyExportDirectoryName + "/" + databaseKeyDatabaseFileName
        let start = done
        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler {
            let exported = min(databaseKeyFileSize(exportPath), size)
            progress(Float(Double(start + exported) / Double(total)))
        }
        timer.resume()
        let result = EngineSqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: parameters)
        timer.cancel()
        pollQueue.sync {}
        results[basePath] = result
        switch result {
        case let .failed(_, reason) where reason == EngineSqliteValueBox.lowDiskSpaceFailureReason:
            skipped[basePath] = .space(needed: needed, available: availableSpace(basePath))
        case .failed, .unavailable:
            let previous = failures[relative(basePath)]?.count ?? 0
            failures[relative(basePath)] = DatabaseKeyMigrationFailure(count: previous + 1, lastAttempt: now.timeIntervalSince1970)
        default:
            failures.removeValue(forKey: relative(basePath))
        }
        done += size
        progress(Float(Double(done) / Double(total)))
    }
    storeDatabaseKeyMigrationFailures(failures, rootPath: rootPath)
    progress(1.0)
    let complete = databases.complete && skipped.isEmpty && results.values.allSatisfy { result in
        if case .migrated = result {
            return true
        }
        return result == .alreadyCurrent || result == .missing
    }
    return DatabaseKeyMigrationReport(complete: complete, results: results, skipped: skipped)
}

enum DatabaseKeyRotationAttempt: Equatable {
    case finished
    case alreadyFinished
    case locked
    case enumerationIncomplete
    case databasesPending([String])
    case assistantPending
    case finishRefused
}

public final class DatabaseKeyRotationFinisher {
    public struct Environment {
        let isLocked: () -> Bool
        let assistantComplete: () -> Bool
        let finishRotation: () -> Bool
        let log: (String) -> Void

        public init(isLocked: @escaping () -> Bool, assistantComplete: @escaping () -> Bool, finishRotation: @escaping () -> Bool, log: @escaping (String) -> Void) {
            (self.isLocked, self.assistantComplete, self.finishRotation, self.log) = (isLocked, assistantComplete, finishRotation, log)
        }
    }

    let queue = DispatchQueue(label: "org.telegram.database-key-rotation", qos: .utility)
    private let rootPath: String
    private let encryptionParameters: EngineValueBoxEncryptionParameters
    private let accountsMetadata: Bool
    private let environment: Environment
    private let finished: () -> Void
    private var isFinished = false
    private var isStopped = false
    private var retryDelay: TimeInterval = 0
    private var retryScheduled = false
    private var observer: NSObjectProtocol?
    private let minimumRetryDelay: TimeInterval
    private let maximumRetryDelay: TimeInterval

    public init(rootPath: String, encryptionParameters: EngineValueBoxEncryptionParameters, accountsMetadata: Bool = false, minimumRetryDelay: TimeInterval = 30, maximumRetryDelay: TimeInterval = 1800, environment: Environment, finished: @escaping () -> Void) {
        self.rootPath = rootPath
        self.encryptionParameters = encryptionParameters
        self.accountsMetadata = accountsMetadata
        self.minimumRetryDelay = minimumRetryDelay
        self.maximumRetryDelay = maximumRetryDelay
        self.environment = environment
        self.finished = finished
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func start(retryingOn notification: Notification.Name? = nil) {
        if let notification {
            observer = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: nil, using: { [weak self] _ in
                self?.check()
            })
        }
        check()
    }

    public func stop() {
        queue.async {
            self.isStopped = true
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    public func check() {
        queue.async { [weak self] in
            guard let self, !self.isStopped else {
                return
            }
            let result = self.attempt()
            self.environment.log("rotation finish attempt: \(result)")
            switch result {
            case .finished, .alreadyFinished:
                break
            default:
                self.scheduleRetry()
            }
        }
    }

    private func scheduleRetry() {
        guard !retryScheduled, !isFinished, !isStopped else {
            return
        }
        retryDelay = retryDelay == 0 ? minimumRetryDelay : min(retryDelay * 2, maximumRetryDelay)
        retryScheduled = true
        queue.asyncAfter(deadline: .now() + retryDelay, execute: { [weak self] in
            guard let self else {
                return
            }
            self.retryScheduled = false
            self.check()
        })
    }

    private func pendingDatabases(migrating: Bool) -> DatabaseKeyRotationAttempt? {
        let parameters = databaseKeySweepParameters(encryptionParameters)
        guard var states = databaseKeyStates(rootPath: rootPath, encryptionParameters: parameters, accountsMetadata: accountsMetadata) else {
            return .enumerationIncomplete
        }
        let found = Set(states.keys.map { PlatformFiles.canonicalPath($0) ?? $0 })
        guard databaseKeyAccountDatabases(rootPath: rootPath).allSatisfy({ found.contains(PlatformFiles.canonicalPath($0) ?? $0) }) else {
            return .enumerationIncomplete
        }
        if migrating {
            for (basePath, state) in states where state == .previous {
                let result = EngineSqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: parameters)
                environment.log("rotation sweep \(basePath): \(result)")
                states[basePath] = databaseKeyState(basePath: basePath, encryptionParameters: parameters)
            }
        }
        if databaseKeyRotationCanFinish(Array(states.values)) {
            return nil
        }
        return .databasesPending(states.filter { !databaseKeyRotationCanFinish([$0.value]) }.map { $0.key }.sorted())
    }

    func attempt() -> DatabaseKeyRotationAttempt {
        DatabaseKeyMigrationExitGuard.shared.enter()
        defer {
            DatabaseKeyMigrationExitGuard.shared.leave()
        }
        if isFinished {
            return .alreadyFinished
        }
        if environment.isLocked() {
            return .locked
        }
        if let pending = pendingDatabases(migrating: true) {
            return pending
        }
        if !environment.assistantComplete() {
            return .assistantPending
        }
        if let pending = pendingDatabases(migrating: false) {
            return pending
        }
        if environment.isLocked() {
            return .locked
        }
        guard environment.finishRotation() else {
            return .finishRefused
        }
        isFinished = true
        finished()
        return .finished
    }
}
#endif
