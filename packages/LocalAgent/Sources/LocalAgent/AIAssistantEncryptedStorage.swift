import Foundation
import CommonCrypto
import Security
import Darwin

public enum AIAssistantEncryptedStorage {
    enum Failure: Error {
        case unavailable
        case authentication
        case encryption
        case invalidPath
    }

    private static let lock = NSRecursiveLock()
    private static var keys: [String: Data] = [:]
    private static var previousKeys: [String: Data] = [:]
    private static var legacyPreferences: [String: UserDefaults] = [:]
    private static var locked = true
    private static let legacyMarker = Data("TGASSISTENC000001".utf8)
    private static let marker = Data("TGASSISTENC000002".utf8)
    private static let encryptedPrefix = Data("TGASSIST".utf8)
    static let migratedMarkerName = ".assistant-migrated"
    private static var migratedDirectories = Set<String>()
    private static var migrationsDone = Set<String>()
    private static var cache: URL?
    private static var terminationObserver: NSObjectProtocol?
    private static let migrationQueue = DispatchQueue(label: "telegram.assistant.storage-migration", qos: .utility)
    private static var scheduledMigrations = Set<String>()
    private static var migrationGeneration: UInt64 = 0
    private static let encryptedAttribute = "org.telegram.assistant.encrypted"
    private static let stagingPrefix = ".encrypted-"
    static let resealingDirectoryName = ".assistant-resealing"
    public static let previousKeyMigrationDidFinish = Notification.Name("AIAssistantEncryptedStorage.previousKeyMigrationDidFinish")
    private static var knownFiles: [String: [String: FileStamp]] = [:]
    private static var previousKeyReads: [String: Set<String>] = [:]
    private static var completedRotations: [String: Data] = [:]
    private static var rotationEpochs: [String: UInt64] = [:]
    private static var unflushedRoots = Set<String>()
    static var rotationHook: ((String) -> Void)?

    private typealias Context = (key: Data, previous: Data?, binding: Data, root: String, path: String)

    private struct FileStamp: Equatable {
        let device: Int64
        let inode: UInt64
        let size: Int64
        let modified: Int
        let modifiedNanoseconds: Int
        let changed: Int
        let changedNanoseconds: Int

        init(_ info: stat) {
            device = Int64(info.st_dev)
            inode = UInt64(info.st_ino)
            size = Int64(info.st_size)
            modified = Int(info.st_mtimespec.tv_sec)
            modifiedNanoseconds = Int(info.st_mtimespec.tv_nsec)
            changed = Int(info.st_ctimespec.tv_sec)
            changedNanoseconds = Int(info.st_ctimespec.tv_nsec)
        }

        var modificationDate: Date {
            return Date(timeIntervalSince1970: TimeInterval(modified) + TimeInterval(modifiedNanoseconds) / 1_000_000_000)
        }
    }

    private static func stamp(_ path: String) -> FileStamp? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return FileStamp(info)
    }

    private static func isEncryptedFile(_ file: URL) -> Bool {
        return getxattr(file.path, encryptedAttribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    public static func configure(rootDirectory: URL, key: Data, previousKey: Data? = nil, legacyPreferences: UserDefaults? = .standard) {
        lock.lock()
        defer { lock.unlock() }
        guard key.count >= 32 else { return }
        AIAssistantCallAudio.prepare()
        if terminationObserver == nil {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-decrypted")
            if let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                for entry in entries {
                    guard let prefix = entry.lastPathComponent.split(separator: "-").first, let pid = Int32(prefix), pid > 0, pid != getpid() else { continue }
                    if kill(pid, 0) != 0, errno == ESRCH { try? FileManager.default.removeItem(at: entry) }
                }
            }
            terminationObserver = NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { _ in
                clearDecryptedFiles()
            }
        }
        let root = rootDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let token = rotationToken(root)
        if let existing = keys[root], existing != key { clearDecryptedFiles() }
        keys[root] = key
        if let previousKey, previousKey.count >= 32 {
            previousKeys[root] = previousKey
        } else {
            previousKeys.removeValue(forKey: root)
        }
        if token == nil || rotationToken(root) != token {
            knownFiles.removeValue(forKey: root)
            completedRotations.removeValue(forKey: root)
            rotationEpochs[root, default: 0] &+= 1
        }
        self.legacyPreferences[root] = legacyPreferences
        migrationGeneration &+= 1
        scheduleMigration(root)
    }

    public static let didUnlock = Notification.Name("AIAssistantEncryptedStorage.didUnlock")

    public static var isLocked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return locked
    }

    public static func setLocked(_ value: Bool) {
        lock.lock()
        let unlocked = locked && !value
        locked = value
        if value {
            clearDecryptedFiles()
            AIAssistantCallAudio.removeUnused()
        } else {
            migrationGeneration &+= 1
            for root in keys.keys { scheduleMigration(root) }
        }
        lock.unlock()
        if unlocked {
            AIAssistantHistorySaver.flushAll()
            NotificationCenter.default.post(name: didUnlock, object: nil)
        }
    }

    private static func scheduleMigration(_ root: String) {
        guard !locked, scheduledMigrations.insert(root).inserted else { return }
        let generation = migrationGeneration
        migrationQueue.async {
            let complete = migrateRoot(root)
            lock.lock()
            scheduledMigrations.remove(root)
            let rotating = previousKeys[root] != nil
            if migrationGeneration != generation { scheduleMigration(root) }
            lock.unlock()
            if rotating {
                NotificationCenter.default.post(name: previousKeyMigrationDidFinish, object: nil, userInfo: ["root": root, "complete": complete])
            }
        }
    }

    static func waitForMigrations() {
        while true {
            migrationQueue.sync {}
            lock.lock()
            let idle = scheduledMigrations.isEmpty
            lock.unlock()
            if idle { return }
        }
    }

    static func holdMigrations() -> () -> Void {
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        migrationQueue.async {
            entered.signal()
            gate.wait()
        }
        entered.wait()
        return { gate.signal() }
    }

    @discardableResult
    static func migrateRoot(_ root: String) -> Bool {
        let rootURL = URL(fileURLWithPath: root)
        lock.lock()
        let preferences = legacyPreferences[root]
        lock.unlock()
        if let preferences { try? migrateLegacyPreferences(preferences, rootDirectory: rootURL) }
        migrateAccounts(in: rootURL)
        lock.lock()
        let token = rotationToken(root)
        let epoch = rotationEpochs[root] ?? 0
        lock.unlock()
        guard let token, verifyRotation(root, token: token) else { return false }
        rotationHook?("verified")
        lock.lock()
        let flush = unflushedRoots.contains(root)
        lock.unlock()
        if flush {
            let directory = Darwin.open(root, O_RDONLY)
            guard directory >= 0 else { return false }
            let flushed = fcntl(directory, F_FULLFSYNC) != -1 || fsync(directory) == 0
            close(directory)
            guard flushed else { return false }
        }
        lock.lock()
        defer { lock.unlock() }
        guard !locked, rotationToken(root) == token, (rotationEpochs[root] ?? 0) == epoch else { return false }
        if flush { unflushedRoots.remove(root) }
        completedRotations[root] = token
        return true
    }

    public static func isPreviousKeyMigrationComplete(rootDirectory: URL) -> Bool {
        let root = rootDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        lock.lock()
        let token = rotationToken(root)
        let epoch = rotationEpochs[root] ?? 0
        let finished = !locked && token != nil && completedRotations[root] == token
        lock.unlock()
        guard finished, let token else { return false }
        let files = coveredFiles(root)
        lock.lock()
        defer { lock.unlock() }
        guard !locked, rotationToken(root) == token, completedRotations[root] == token, (rotationEpochs[root] ?? 0) == epoch else { return false }
        let known = knownFiles[root] ?? [:]
        guard let files, files.allSatisfy({ known[$0.key] == $0.value }) else {
            revoke(root)
            return false
        }
        return true
    }

    private static func rotationToken(_ root: String) -> Data? {
        guard let current = keys[root], let previous = previousKeys[root] else { return nil }
        return authenticate(Data("telegram-assistant-previous-key-unneeded-v1".utf8) + authenticate(Data("telegram-assistant-previous-key-v1".utf8), key: previous), key: current)
    }

    private static func revoke(_ root: String) {
        guard previousKeys[root] != nil else { return }
        completedRotations.removeValue(forKey: root)
        rotationEpochs[root, default: 0] &+= 1
        migrationGeneration &+= 1
        scheduleMigration(root)
    }

    private static func configuredRoot(for file: URL) -> String? {
        let directory = file.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        return keys.keys.filter({ directory == $0 || directory.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count })
    }

    static func keepAside(_ file: URL, at target: URL, keepingOriginal: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        if keepingOriginal {
            try FileManager.default.copyItem(at: file, to: target)
        } else {
            try FileManager.default.moveItem(at: file, to: target)
        }
        if let root = configuredRoot(for: target) { revoke(root) }
    }

    public static func removeItem(at url: URL) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
    }

    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError
    }

    private static func listDirectory(_ path: String) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: path)
        } catch {
            return isMissing(error) ? [] : nil
        }
    }

    private static func coveredFiles(_ root: String) -> [String: FileStamp]? {
        guard let names = listDirectory(root) else { return nil }
        var files: [String: FileStamp] = [:]
        var pending: [String] = []
        func visit(_ path: String, file: Bool) -> Bool {
            var info = stat()
            guard lstat(path, &info) == 0 else { return errno == ENOENT }
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                if file { files[path] = FileStamp(info) }
            case S_IFDIR:
                if !file { pending.append(path) }
            default:
                break
            }
            return true
        }
        guard visit(root + "/" + legacyPromptArchive, file: true) else { return nil }
        lock.lock()
        let reads = previousKeyReads[root] ?? []
        lock.unlock()
        var gone: [String] = []
        for path in reads {
            var info = stat()
            guard lstat(path, &info) == 0 else {
                if errno == ENOENT {
                    gone.append(path)
                    continue
                }
                return nil
            }
            if info.st_mode & S_IFMT == S_IFREG { files[path] = FileStamp(info) }
        }
        if !gone.isEmpty {
            lock.lock()
            previousKeyReads[root]?.subtract(gone)
            lock.unlock()
        }
        for account in names where account.hasPrefix("account-") {
            var info = stat()
            guard lstat(root + "/" + account, &info) == 0 else {
                if errno == ENOENT { continue }
                return nil
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { continue }
            guard visit(root + "/" + account + "/agent-hook-events.json", file: true), visit(root + "/" + account + "/ai-assistant", file: false) else { return nil }
        }
        while let directory = pending.popLast() {
            guard let children = listDirectory(directory) else { return nil }
            for name in children {
                let path = directory + "/" + name
                var info = stat()
                guard lstat(path, &info) == 0 else {
                    if errno == ENOENT { continue }
                    return nil
                }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    pending.append(path)
                case S_IFREG where !name.hasPrefix("."):
                    files[path] = FileStamp(info)
                default:
                    break
                }
            }
        }
        return files
    }

    private static func verifyRotation(_ root: String, token: Data) -> Bool {
        try? FileManager.default.removeItem(atPath: root + "/" + resealingDirectoryName)
        defer { try? FileManager.default.removeItem(atPath: root + "/" + resealingDirectoryName) }
        for round in 0 ..< 3 {
            guard let files = coveredFiles(root) else { return false }
            if round == 0 { rotationHook?("listed") }
            lock.lock()
            let known = knownFiles[root] ?? [:]
            lock.unlock()
            let pending = files.filter { known[$0.key] != $0.value }.keys.sorted()
            if pending.isEmpty { return true }
            var settled = true
            for path in pending where !settle(path, root: root, token: token) {
                settled = false
            }
            guard settled else { return false }
        }
        return false
    }

    private static func remember(_ path: String, _ stamp: FileStamp, root: String, token: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard rotationToken(root) == token, self.stamp(path) == stamp else { return }
        knownFiles[root, default: [:]][path] = stamp
    }

    private static func settle(_ path: String, root: String, token: Data) -> Bool {
        let file = URL(fileURLWithPath: path)
        lock.lock()
        let context = try? self.context(for: file)
        lock.unlock()
        guard let context, context.root == root, let previous = context.previous else { return false }
        guard let before = stamp(path) else { return !FileManager.default.fileExists(atPath: path) }
        guard let data = try? Data(contentsOf: file) else { return !FileManager.default.fileExists(atPath: path) }
        guard stamp(path) == before else { return true }
        if !(data.starts(with: encryptedPrefix) || isEncryptedFile(file)) || authenticates(data, key: context.key, binding: context.binding) || !authenticates(data, key: previous, binding: context.binding) {
            remember(path, before, root: root, token: token)
            return true
        }
        return reseal(path, data: data, stamp: before, context: context, previous: previous, token: token)
    }

    private static func reseal(_ path: String, data: Data, stamp before: FileStamp, context: Context, previous: Data, token: Data) -> Bool {
        let staging = URL(fileURLWithPath: context.root).appendingPathComponent(resealingDirectoryName)
        let staged = staging.appendingPathComponent(UUID().uuidString)
        defer { unlink(staged.path) }
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let plain = try open(data, key: previous, binding: context.binding).data
            guard FileManager.default.createFile(atPath: staged.path, contents: try seal(plain, key: context.key, binding: context.binding), attributes: [.posixPermissions: 0o600]) else { return false }
            var version: UInt8 = 2
            guard setxattr(staged.path, encryptedAttribute, &version, 1, 0, XATTR_NOFOLLOW) == 0 else { return false }
            let handle = try FileHandle(forWritingTo: staged)
            handle.synchronizeFile()
            handle.closeFile()
            guard try open(Data(contentsOf: staged), key: context.key, binding: context.binding).data == plain else { return false }
        } catch {
            return false
        }
        rotationHook?("staged")
        lock.lock()
        defer { lock.unlock() }
        guard !locked, rotationToken(context.root) == token else { return false }
        guard stamp(path) == before else { return true }
        rotationHook?("renaming")
        guard rename(staged.path, path) == 0 else { return false }
        let directory = Darwin.open((path as NSString).deletingLastPathComponent, O_RDONLY)
        if directory >= 0 {
            _ = fsync(directory)
            close(directory)
        }
        try? FileManager.default.setAttributes([.modificationDate: before.modificationDate], ofItemAtPath: path)
        unflushedRoots.insert(context.root)
        if let after = stamp(path) { knownFiles[context.root, default: [:]][path] = after }
        return true
    }

    private static func removeStagedFiles(in directory: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix(stagingPrefix) && UUID(uuidString: String(name.dropFirst(stagingPrefix.count))) != nil {
            lock.lock()
            var info = stat()
            if lstat(directory.path + "/" + name, &info) == 0, info.st_mode & S_IFMT == S_IFREG {
                unlink(directory.path + "/" + name)
            }
            lock.unlock()
        }
    }

    private static let legacyPromptPrefix = "ai_assistant_failed_prompt_"
    private static let legacyPromptArchive = "assistant-legacy-prompts.json"

    static func migrateLegacyPreferences(_ preferences: UserDefaults, rootDirectory: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        let archive = rootDirectory.appendingPathComponent(legacyPromptArchive)
        _ = try key(for: archive)
        let candidates = preferences.dictionaryRepresentation().reduce(into: [String: String]()) { values, item in
            if item.key.hasPrefix(legacyPromptPrefix), let text = item.value as? String { values[item.key] = text }
        }
        guard !candidates.isEmpty else { return }
        var archived: [String: String] = [:]
        if FileManager.default.fileExists(atPath: archive.path) {
            archived = try JSONDecoder().decode([String: String].self, from: read(from: archive))
        }
        archived.merge(candidates, uniquingKeysWith: { _, current in current })
        let data = try JSONEncoder().encode(archived)
        try write(data, to: archive)
        guard try read(from: archive) == data else { throw Failure.authentication }
        for (name, text) in candidates where preferences.string(forKey: name) == text {
            preferences.removeObject(forKey: name)
        }
    }

    public static func hasLegacyPrompt(_ name: String, in directory: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard name.hasPrefix(legacyPromptPrefix), let archive = try? legacyArchive(for: directory.appendingPathComponent("failed-prompt.txt")), let data = try? read(from: archive), let archived = try? JSONDecoder().decode([String: String].self, from: data) else { return false }
        return archived[name] != nil
    }

    private static func legacyArchive(for file: URL) throws -> URL {
        _ = try key(for: file)
        let directory = file.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
        guard let root = keys.keys.filter({ directory == $0 || directory.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { throw Failure.unavailable }
        return URL(fileURLWithPath: root).appendingPathComponent(legacyPromptArchive)
    }

    public static func recoverLegacyPrompt(_ name: String, to file: URL, confirmed: Bool) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard confirmed, name.hasPrefix(legacyPromptPrefix) else { return nil }
        let archive = try legacyArchive(for: file)
        guard FileManager.default.fileExists(atPath: archive.path) else { return nil }
        var archived = try JSONDecoder().decode([String: String].self, from: read(from: archive))
        guard let text = archived[name] else { return nil }
        if FileManager.default.fileExists(atPath: file.path), !(try read(from: file)).isEmpty { throw Failure.unavailable }
        try write(Data(text.utf8), to: file)
        archived.removeValue(forKey: name)
        try? write(JSONEncoder().encode(archived), to: archive)
        return text
    }

    static func migrateAccounts(in root: URL) {
        guard let directories = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return }
        removeStagedFiles(in: root)
        for directory in directories where directory.lastPathComponent.hasPrefix("account-") {
            guard let properties = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), properties.isDirectory == true, properties.isSymbolicLink != true else { continue }
            guard isAvailable(for: directory.appendingPathComponent("history.json")) else { return }
            removeStagedFiles(in: directory)
            migrate(directory: directory.appendingPathComponent("ai-assistant"), upgrading: true)
            migrateFile(directory.appendingPathComponent("agent-hook-events.json"), upgrading: true)
        }
    }

    @discardableResult
    private static func migrateFile(_ file: URL, upgrading: Bool = false) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return !FileManager.default.fileExists(atPath: file.path) }
        let prefix = handle.readData(ofLength: legacyMarker.count)
        handle.closeFile()
        if prefix == legacyMarker {
            return !upgrading || upgradeLegacy(file)
        }
        guard !isEncryptedFile(file), !prefix.starts(with: encryptedPrefix) else { return true }
        return (try? read(from: file)) != nil
    }

    static func upgradeLegacy(_ file: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let context = try? self.context(for: file), let data = try? Data(contentsOf: file), data.starts(with: legacyMarker), let opened = try? open(data, context: context), opened.legacy else { return false }
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        guard (try? write(opened.data, to: file, legacySource: data)) != nil else { return false }
        if let modified {
            try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        }
        return true
    }

    public static func clearDecryptedFiles() {
        lock.lock()
        defer { lock.unlock() }
        if let cache {
            try? FileManager.default.removeItem(at: cache)
            self.cache = nil
        }
    }

    static func isAvailable(for file: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (try? key(for: file)) != nil
    }

    static func remove(_ file: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard let key = try? key(for: file) else { return }
        if let cache {
            let identifier = authenticate(Data(file.path.utf8), key: key).map { String(format: "%02x", $0) }.joined()
            try? FileManager.default.removeItem(at: cache.appendingPathComponent(identifier))
        }
        try? FileManager.default.removeItem(at: file)
    }

    private static func key(for file: URL) throws -> Data {
        return try context(for: file).key
    }

    private static func context(for file: URL) throws -> Context {
        guard !locked else { throw Failure.unavailable }
        let file = file.standardizedFileURL
        if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { throw Failure.invalidPath }
        let directory = file.deletingLastPathComponent().resolvingSymlinksInPath()
        guard let root = keys.keys.filter({ directory.path == $0 || directory.path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }), let master = keys[root] else {
            throw Failure.unavailable
        }
        let namespace = String(directory.path.dropFirst(root.count))
        let binding = Data(("telegram-assistant-file-v2" + namespace + "/" + boundName(file.lastPathComponent)).utf8)
        let label = Data(("telegram-assistant-storage-v1" + namespace).utf8)
        return (authenticate(label, key: master), previousKeys[root].map { authenticate(label, key: $0) }, binding, root, directory.path + "/" + file.lastPathComponent)
    }

    static func boundName(_ name: String) -> String {
        guard let range = name.range(of: ".damaged-") else { return name }
        let suffix = (name as NSString).pathExtension
        return String(name[..<range.lowerBound]) + (suffix.isEmpty ? "" : "." + suffix)
    }

    private static func isMigrated(_ file: URL, root: String) -> Bool {
        var directory = file.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        while directory == root || directory.hasPrefix(root + "/") {
            if migratedDirectories.contains(directory) { return true }
            if FileManager.default.fileExists(atPath: directory + "/" + migratedMarkerName) {
                migratedDirectories.insert(directory)
                return true
            }
            guard directory != root else { break }
            directory = (directory as NSString).deletingLastPathComponent
        }
        return false
    }

    private static func authenticate(_ data: Data, key: Data) -> Data {
        var result = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        result.withUnsafeMutableBytes { output in
            key.withUnsafeBytes { keyBytes in
                data.withUnsafeBytes { input in
                    CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), keyBytes.baseAddress, key.count, input.baseAddress, data.count, output.baseAddress)
                }
            }
        }
        return result
    }

    private static func crypt(_ data: Data, key: Data, iv: Data, operation: CCOperation) throws -> Data {
        var output = Data(count: data.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { secret in
                    iv.withUnsafeBytes { vector in
                        CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), secret.baseAddress, key.count, vector.baseAddress, input.baseAddress, data.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.encryption }
        output.count = written
        return output
    }

    private static func seal(_ data: Data, key: Data, binding: Data) throws -> Data {
        var iv = Data(count: kCCBlockSizeAES128)
        guard iv.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, kCCBlockSizeAES128, $0.baseAddress!) }) == errSecSuccess else { throw Failure.encryption }
        let encryptionKey = authenticate(Data("encryption".utf8), key: key)
        let authenticationKey = authenticate(Data("authentication".utf8), key: key)
        let payload = marker + iv + (try crypt(data, key: encryptionKey, iv: iv, operation: CCOperation(kCCEncrypt)))
        return payload + authenticate(payload + binding, key: authenticationKey)
    }

    private static func authenticates(_ data: Data, key: Data, binding: Data) -> Bool {
        let legacy = data.starts(with: legacyMarker)
        let digestLength = Int(CC_SHA256_DIGEST_LENGTH)
        guard data.count >= marker.count + kCCBlockSizeAES128 * 2 + digestLength, legacy || data.starts(with: marker) else { return false }
        let authenticationKey = authenticate(Data("authentication".utf8), key: key)
        var hmac = CCHmacContext()
        authenticationKey.withUnsafeBytes { secret in
            CCHmacInit(&hmac, CCHmacAlgorithm(kCCHmacAlgSHA256), secret.baseAddress, authenticationKey.count)
        }
        data.withUnsafeBytes { bytes in
            CCHmacUpdate(&hmac, bytes.baseAddress, data.count - digestLength)
        }
        if !legacy {
            binding.withUnsafeBytes { bytes in
                CCHmacUpdate(&hmac, bytes.baseAddress, binding.count)
            }
        }
        var expected = Data(count: digestLength)
        expected.withUnsafeMutableBytes { output in
            CCHmacFinal(&hmac, output.baseAddress)
        }
        var difference: UInt8 = 0
        for (lhs, rhs) in zip(expected, data.suffix(digestLength)) { difference |= lhs ^ rhs }
        return difference == 0
    }

    private static func open(_ data: Data, key: Data, binding: Data) throws -> (data: Data, legacy: Bool) {
        guard authenticates(data, key: key, binding: binding) else { throw Failure.authentication }
        let start = data.startIndex + marker.count
        let iv = Data(data[start ..< start + kCCBlockSizeAES128])
        let ciphertext = Data(data[start + kCCBlockSizeAES128 ..< data.endIndex - Int(CC_SHA256_DIGEST_LENGTH)])
        return (try crypt(ciphertext, key: authenticate(Data("encryption".utf8), key: key), iv: iv, operation: CCOperation(kCCDecrypt)), data.starts(with: legacyMarker))
    }

    private static func open(_ data: Data, context: Context) throws -> (data: Data, legacy: Bool, previous: Bool) {
        do {
            let opened = try open(data, key: context.key, binding: context.binding)
            return (opened.data, opened.legacy, false)
        } catch Failure.authentication {
            guard let previous = context.previous, let opened = try? open(data, key: previous, binding: context.binding) else { throw Failure.authentication }
            return (opened.data, opened.legacy, true)
        }
    }

    public static func read(from file: URL) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let context = try self.context(for: file)
        let data = try Data(contentsOf: file)
        if data.starts(with: encryptedPrefix) || isEncryptedFile(file) {
            let opened = try open(data, context: context)
            if opened.previous {
                previousKeyReads[context.root, default: []].insert(context.path)
                revoke(context.root)
            }
            return opened.data
        }
        if isMigrated(file, root: context.root) { throw Failure.authentication }
        try write(data, to: file, legacySource: data)
        return data
    }

    public static func write(_ data: Data, to file: URL) throws {
        try write(data, to: file, legacySource: nil)
    }

    private static func write(_ data: Data, to file: URL, legacySource: Data?) throws {
        lock.lock()
        defer { lock.unlock() }
        let context = try self.context(for: file)
        let key = context.key
        if FileManager.default.fileExists(atPath: file.path) {
            let existing = try Data(contentsOf: file)
            if existing.starts(with: encryptedPrefix) || isEncryptedFile(file) { _ = try open(existing, context: context) }
        }
        let encrypted = try seal(data, key: key, binding: context.binding)
        let directory = file.deletingLastPathComponent()
        if let legacySource {
            guard (try? Data(contentsOf: file)) == legacySource else { throw Failure.unavailable }
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let staged = directory.appendingPathComponent(stagingPrefix + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged) }
        guard FileManager.default.createFile(atPath: staged.path, contents: encrypted, attributes: [.posixPermissions: 0o600]) else { throw Failure.encryption }
        var version: UInt8 = 2
        guard setxattr(staged.path, encryptedAttribute, &version, 1, 0, XATTR_NOFOLLOW) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = try FileHandle(forWritingTo: staged)
        handle.synchronizeFile()
        handle.closeFile()
        guard try open(Data(contentsOf: staged), key: key, binding: context.binding).data == data else { throw Failure.authentication }
        if let legacySource {
            guard (try? Data(contentsOf: file)) == legacySource else { throw Failure.unavailable }
        }
        guard rename(staged.path, file.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let directoryDescriptor = Darwin.open(directory.path, O_RDONLY)
        if directoryDescriptor >= 0 {
            _ = fsync(directoryDescriptor)
            close(directoryDescriptor)
        }
        if previousKeys[context.root] != nil, let written = stamp(context.path) {
            knownFiles[context.root, default: [:]][context.path] = written
        }
    }

    static func migrate(directory: URL, upgrading: Bool = false) {
        let path = directory.standardizedFileURL.resolvingSymlinksInPath().path
        let key = (upgrading ? "upgrade:" : "") + path
        lock.lock()
        let done = migrationsDone.contains(key)
        lock.unlock()
        guard !done, isAvailable(for: directory.appendingPathComponent(migratedMarkerName)), let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: []) else { return }
        var complete = true
        for case let file as URL in files {
            guard let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]), properties.isRegularFile == true, properties.isSymbolicLink != true else { continue }
            let name = file.lastPathComponent
            if name.hasPrefix(".encrypted-") {
                lock.lock()
                try? FileManager.default.removeItem(at: file)
                lock.unlock()
                continue
            }
            guard !name.hasPrefix(".") else { continue }
            guard isAvailable(for: file) else { return }
            if !migrateFile(file, upgrading: upgrading) { complete = false }
        }
        lock.lock()
        defer { lock.unlock() }
        guard (try? context(for: directory.appendingPathComponent(migratedMarkerName))) != nil else { return }
        migrationsDone.insert(key)
        let marker = directory.appendingPathComponent(migratedMarkerName)
        if complete, !migratedDirectories.contains(path) {
            if FileManager.default.fileExists(atPath: marker.path) || FileManager.default.createFile(atPath: marker.path, contents: Data(), attributes: [.posixPermissions: 0o600]) {
                migratedDirectories.insert(path)
            }
        }
    }

    static func materializedURL(for file: URL, name: String? = nil) -> URL {
        lock.lock()
        defer { lock.unlock() }
        let unavailable = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-unavailable-" + UUID().uuidString)
        if let name, name.isEmpty || name == "." || name == ".." || name.contains("/") { return unavailable }
        do {
            let data = try read(from: file)
            if cache == nil {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-decrypted").appendingPathComponent("\(getpid())-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                cache = directory
            }
            guard let cache else { return unavailable }
            let identifier = authenticate(Data(file.path.utf8), key: try key(for: file)).map { String(format: "%02x", $0) }.joined()
            let directory = cache.appendingPathComponent(identifier)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let target = directory.appendingPathComponent(name ?? file.lastPathComponent)
            if FileManager.default.fileExists(atPath: target.path) {
                if (try? Data(contentsOf: target)) != data {
                    try data.write(to: target, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                }
            } else {
                guard FileManager.default.createFile(atPath: target.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return unavailable }
            }
            return target
        } catch { return unavailable }
    }
}
