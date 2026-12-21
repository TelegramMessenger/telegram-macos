import Foundation
import Postbox
import BuildConfig

func databaseEncryptionParameters(_ parameters: DeviceSpecificEncryptionParameters, forceEncryptionIfNoSet: Bool = true) -> ValueBoxEncryptionParameters? {
    guard let key = ValueBoxEncryptionParameters.Key(data: parameters.key), let salt = ValueBoxEncryptionParameters.Salt(data: parameters.salt) else {
        return nil
    }
    var previous: ValueBoxEncryptionParameters.Previous?
    if parameters.previousKey != nil || parameters.previousSalt != nil {
        guard let previousKeyData = parameters.previousKey, let previousSaltData = parameters.previousSalt, let previousKey = ValueBoxEncryptionParameters.Key(data: previousKeyData), let previousSalt = ValueBoxEncryptionParameters.Salt(data: previousSaltData) else {
            return nil
        }
        previous = ValueBoxEncryptionParameters.Previous(key: previousKey, salt: previousSalt)
    }
    return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: forceEncryptionIfNoSet, key: key, salt: salt, previous: previous)
}

struct AccountsMetadataProbe {
    let deviceKey: DatabaseDeviceKeyStatus
    let encryptionParameters: ValueBoxEncryptionParameters?
    let database: ValueBoxDatabaseKeyState
    let guardDatabase: ValueBoxDatabaseKeyState
}

private func unknownKeyProbeParameters() -> ValueBoxEncryptionParameters {
    let key = Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) })
    let salt = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) })
    return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: key)!, salt: ValueBoxEncryptionParameters.Salt(data: salt)!)
}

func accountsMetadataEncryptionParameters(rootPath: String, owner: Bool) -> (DatabaseDeviceKeyStatus, ValueBoxEncryptionParameters?) {
    var status = DatabaseDeviceKeyStatus.unavailable
    let metadata = AppEncryptionParameters.accountsMetadataEncryption(withPath: rootPath, status: &status)
    guard status == .available else {
        return (status, nil)
    }
    guard let metadata, let key = ValueBoxEncryptionParameters.Key(data: metadata.key), let salt = ValueBoxEncryptionParameters.Salt(data: metadata.salt) else {
        return (.damaged, nil)
    }
    return (.available, ValueBoxEncryptionParameters(forceEncryptionIfNoSet: owner, key: key, salt: salt))
}

func probeAccountsMetadata(rootPath: String, basePath: String, owner: Bool) -> AccountsMetadataProbe {
    let (deviceKey, parameters) = accountsMetadataEncryptionParameters(rootPath: rootPath, owner: owner)
    let probing = parameters ?? unknownKeyProbeParameters()
    let database = SqliteValueBox.probeDatabaseKeyState(basePath: basePath + "/db", encryptionParameters: probing)
    let guardDatabase = SqliteValueBox.probeDatabaseKeyState(basePath: basePath + "/guard_db", encryptionParameters: probing)
    return AccountsMetadataProbe(deviceKey: deviceKey, encryptionParameters: parameters, database: database, guardDatabase: guardDatabase)
}

#if !SHARE
let databaseKeyDatabaseFileName = "db_sqlite"
let accountsMetadataDirectoryName = "accounts-metadata"
let databaseKeyExportDirectoryName = databaseKeyDatabaseFileName + "-reencrypt"
let databaseKeyMigrationFailuresName = ".database-key-migration-failures"
let databaseKeyWipeLeftoverPrefix = ".wipe-leftover-"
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
    if error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
        return true
    }
    if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain, underlying.code == Int(ENOENT) {
        return true
    }
    return false
}

private func databaseKeyCanonicalPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else {
        return nil
    }
    defer {
        free(resolved)
    }
    return String(cString: resolved)
}

private func databaseKeyPath(_ path: String, isInside root: String) -> Bool {
    return path == root || path.hasPrefix(root + "/")
}

func databaseKeyDatabases(rootPath: String) -> DatabaseKeyDatabases {
    guard let root = databaseKeyCanonicalPath(rootPath) else {
        return DatabaseKeyDatabases(basePaths: [], complete: false)
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else {
        return DatabaseKeyDatabases(basePaths: [], complete: false)
    }
    var complete = true
    var basePaths = Set<String>()
    var roots: [(URL, Bool)] = [(URL(fileURLWithPath: root, isDirectory: true), true)]
    while !roots.isEmpty {
        let (directory, isProfileRoot) = roots.removeFirst()
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [], errorHandler: { _, error in
            if !databaseKeyIsMissingFileError(error) {
                complete = false
            }
            return true
        }) else {
            complete = false
            continue
        }
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                if name == databaseKeyDatabaseFileName {
                    basePaths.insert(url.deletingLastPathComponent().path)
                    continue
                }
                var targetIsDirectory: ObjCBool = false
                guard let target = databaseKeyCanonicalPath(url.path), FileManager.default.fileExists(atPath: target, isDirectory: &targetIsDirectory) else {
                    complete = false
                    continue
                }
                if targetIsDirectory.boolValue && !databaseKeyPath(target, isInside: root) {
                    complete = false
                }
                continue
            }
            if values?.isDirectory == true {
                if isProfileRoot && enumerator.level == 1 && (name == accountsMetadataDirectoryName || name == databaseKeySystemLibraryDirectoryName || name.hasPrefix(databaseKeyWipeLeftoverPrefix)) {
                    enumerator.skipDescendants()
                } else if name == databaseKeyExportDirectoryName {
                    enumerator.skipDescendants()
                } else if name == "media" && url.deletingLastPathComponent().lastPathComponent == "postbox" {
                    enumerator.skipDescendants()
                    for storage in ["storage", "cache-storage"] {
                        let storageURL = url.appendingPathComponent(storage, isDirectory: true)
                        var attributes = stat()
                        if lstat(storageURL.path, &attributes) == 0 {
                            if (attributes.st_mode & S_IFMT) == S_IFDIR {
                                roots.append((storageURL, false))
                            } else {
                                complete = false
                            }
                        } else if errno != ENOENT {
                            complete = false
                        }
                    }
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

func databaseKeyRotationCanFinish(_ states: [ValueBoxDatabaseKeyState]) -> Bool {
    return states.allSatisfy { state in
        switch state {
        case .missing, .plaintext, .current, .unreadable:
            return true
        case .previous, .unavailable:
            return false
        }
    }
}

func databaseKeySweepParameters(_ encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxEncryptionParameters {
    return encryptionParameters.withForceEncryptionIfNoSet(false)
}

func databaseKeyUnreadableReason(_ probe: ValueBoxDatabaseKeyProbe, hasPrevious: Bool) -> Int32? {
    var codes = [probe.currentKeyCode]
    if hasPrevious {
        codes.append(probe.previousKeyCode)
    }
    for code in codes {
        guard let code else {
            return 1
        }
        if !SqliteValueBox.isKeyMismatchCode(code) {
            return code
        }
    }
    return nil
}

func databaseKeyWalPending(basePath: String) -> Bool {
    var attributes = stat()
    return lstat(basePath + "/" + databaseKeyDatabaseFileName + "-wal", &attributes) == 0 && attributes.st_size > 0
}

func databaseKeyState(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyState {
    let parameters = databaseKeySweepParameters(encryptionParameters)
    let probe = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: parameters)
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

func databaseKeyStates(rootPath: String, encryptionParameters: ValueBoxEncryptionParameters) -> [String: ValueBoxDatabaseKeyState]? {
    let databases = databaseKeyDatabases(rootPath: rootPath)
    guard databases.complete else {
        return nil
    }
    var states: [String: ValueBoxDatabaseKeyState] = [:]
    for basePath in databases.basePaths {
        states[basePath] = databaseKeyState(basePath: basePath, encryptionParameters: encryptionParameters)
    }
    return states
}

func databaseKeyAccountDatabases(rootPath: String) -> [String] {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return []
    }
    var result: [String] = []
    for entry in entries.sorted() where entry.hasPrefix("account-") {
        let basePath = rootPath + "/" + entry + "/postbox/db"
        var attributes = stat()
        if stat(basePath + "/" + databaseKeyDatabaseFileName, &attributes) == 0, (attributes.st_mode & S_IFMT) == S_IFREG, attributes.st_size > 0 {
            result.append(basePath)
        }
    }
    return result
}

enum DatabaseKeyLaunchProbe: Equatable {
    case opens
    case keyMismatch
    case unknown(Int32)
}

func databaseKeyLaunchProbe(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> DatabaseKeyLaunchProbe {
    let parameters = databaseKeySweepParameters(encryptionParameters)
    let probe = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: parameters)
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

enum DatabaseKeyLaunchPlan {
    case launch(ValueBoxEncryptionParameters)
    case migrate(ValueBoxEncryptionParameters)
    case blocked(AppEncryptionStatus)
}

func prepareDatabaseKeyLaunch(rootPath: String, unlocked: DeviceSpecificEncryptionParameters, rotate: (DeviceSpecificEncryptionParameters) -> DeviceSpecificEncryptionParameters) -> DatabaseKeyLaunchPlan {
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
        unlink(path)
        return
    }
    if let data = try? JSONEncoder().encode(failures) {
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

func databaseKeyAvailableSpace(path: String) -> Int64? {
    var info = statfs()
    guard statfs(path, &info) == 0 else {
        return nil
    }
    return Int64(info.f_bavail) * Int64(info.f_bsize)
}

let launchStorageAmpleSpace: Int64 = 64 * 1024 * 1024
let launchStorageRequiredSpace = 4 * 1024 * 1024
let launchStorageCheckFileName = ".launch-storage-check"

func profileStorageAcceptsWrites(rootPath: String, availableSpace: (String) -> Int64? = databaseKeyAvailableSpace(path:)) -> Bool {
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
    var attributes = stat()
    guard stat(path, &attributes) == 0 else {
        return 0
    }
    return Int64(attributes.st_size)
}

let databaseKeyMigrationSpaceMargin: Int64 = 64 * 1024 * 1024

enum DatabaseKeyMigrationSkip: Equatable {
    case space(needed: Int64, available: Int64?)
    case backoff(failures: Int)
}

struct DatabaseKeyMigrationReport: Equatable {
    var complete: Bool
    var results: [String: ValueBoxDatabaseMigrationResult]
    var skipped: [String: DatabaseKeyMigrationSkip]
}

final class DatabaseKeyMigrationExitGuard {
    static let shared = DatabaseKeyMigrationExitGuard()

    private let lock = NSLock()
    private var running = 0
    private var terminating = false

    func enter() {
        lock.lock()
        if terminating {
            lock.unlock()
            DispatchSemaphore(value: 0).wait()
        }
        running += 1
        lock.unlock()
    }

    func leave() {
        lock.lock()
        running -= 1
        lock.unlock()
    }

    func applicationWillTerminate() {
        lock.lock()
        terminating = true
        let migrating = running > 0
        lock.unlock()
        if migrating {
            _exit(0)
        }
    }
}

func migrateDatabaseKeyDatabases(rootPath: String, encryptionParameters: ValueBoxEncryptionParameters, now: Date = Date(), availableSpace: (String) -> Int64? = databaseKeyAvailableSpace(path:), progress: @escaping (Float) -> Void = { _ in }) -> DatabaseKeyMigrationReport {
    DatabaseKeyMigrationExitGuard.shared.enter()
    defer {
        DatabaseKeyMigrationExitGuard.shared.leave()
    }
    guard encryptionParameters.previous != nil else {
        return DatabaseKeyMigrationReport(complete: true, results: [:], skipped: [:])
    }
    let parameters = databaseKeySweepParameters(encryptionParameters)
    let databases = databaseKeyDatabases(rootPath: rootPath)
    var failures = loadDatabaseKeyMigrationFailures(rootPath: rootPath)
    let rootPrefix = (databaseKeyCanonicalPath(rootPath) ?? rootPath) + "/"
    let relative: (String) -> String = { path in
        return path.hasPrefix(rootPrefix) ? String(path.dropFirst(rootPrefix.count)) : path
    }
    var skipped: [String: DatabaseKeyMigrationSkip] = [:]
    var pending: [(String, Int64)] = []
    for basePath in databases.basePaths where SqliteValueBox.probeDatabaseKeyState(basePath: basePath, encryptionParameters: parameters) == .previous {
        if let failure = failures[relative(basePath)], now.timeIntervalSince1970 - failure.lastAttempt < databaseKeyMigrationBackoff(failures: failure.count) {
            skipped[basePath] = .backoff(failures: failure.count)
            continue
        }
        let databasePath = basePath + "/" + databaseKeyDatabaseFileName
        pending.append((basePath, databaseKeyFileSize(databasePath) + databaseKeyFileSize(databasePath + "-wal")))
    }
    let total = max(1, pending.reduce(Int64(0), { $0 + $1.1 }))
    var done: Int64 = 0
    var results: [String: ValueBoxDatabaseMigrationResult] = [:]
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
        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: parameters)
        timer.cancel()
        pollQueue.sync {}
        results[basePath] = result
        switch result {
        case let .failed(_, reason) where reason == SqliteValueBox.lowDiskSpaceFailureReason:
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

final class DatabaseKeyRotationFinisher {
    struct Environment {
        var isLocked: () -> Bool
        var assistantComplete: () -> Bool
        var finishRotation: () -> Bool
        var log: (String) -> Void
    }

    private let queue = DispatchQueue(label: "org.telegram.database-key-rotation", qos: .utility)
    private let rootPath: String
    private let encryptionParameters: ValueBoxEncryptionParameters
    private let environment: Environment
    private let finished: () -> Void
    private var isFinished = false
    private var isStopped = false
    private var retryDelay: TimeInterval = 0
    private var retryScheduled = false
    private var observer: NSObjectProtocol?
    private let minimumRetryDelay: TimeInterval
    private let maximumRetryDelay: TimeInterval

    init(rootPath: String, encryptionParameters: ValueBoxEncryptionParameters, minimumRetryDelay: TimeInterval = 30, maximumRetryDelay: TimeInterval = 1800, environment: Environment, finished: @escaping () -> Void) {
        self.rootPath = rootPath
        self.encryptionParameters = encryptionParameters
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

    func start(retryingOn notification: Notification.Name?) {
        if let notification {
            observer = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: nil, using: { [weak self] _ in
                self?.check()
            })
        }
        check()
    }

    func stop() {
        queue.async {
            self.isStopped = true
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    func check() {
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
        guard var states = databaseKeyStates(rootPath: rootPath, encryptionParameters: parameters) else {
            return .enumerationIncomplete
        }
        if migrating {
            for (basePath, state) in states where state == .previous {
                let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: parameters)
                environment.log("rotation sweep \(basePath): \(result)")
                states[basePath] = databaseKeyState(basePath: basePath, encryptionParameters: parameters)
            }
        }
        if databaseKeyRotationCanFinish(Array(states.values)) {
            return nil
        }
        return .databasesPending(states.filter { !databaseKeyRotationCanFinish([$0.value]) }.map { $0.key }.sorted())
    }

    private func attempt() -> DatabaseKeyRotationAttempt {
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
