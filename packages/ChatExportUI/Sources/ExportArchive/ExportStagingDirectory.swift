import Foundation

final class ExportTemporaryDirectory {
    struct Spec {
        let prefix: String
        let suffix: String
        let isPrivate: Bool
        let allowsLegacyFile: Bool
        let lockErrorOperation: String?

        func matches(_ name: String) -> Bool {
            guard name.hasPrefix(prefix), name.hasSuffix(suffix), name.count > prefix.count + suffix.count else {
                return false
            }
            let middle = String(name.dropFirst(prefix.count).dropLast(suffix.count))
            return UUID(uuidString: middle)?.uuidString == middle
        }

        func create(in root: URL) throws -> ExportTemporaryDirectory {
            let name = "\(prefix)\(UUID().uuidString)\(suffix)"
            ExportTemporaryDirectory.setActive(name, true)
            let url = root.appendingPathComponent(name, isDirectory: true)
            let code = ExportFiles.makeDirectory(url.path, isPrivate: isPrivate)
            guard code == 0 else {
                ExportTemporaryDirectory.setActive(name, false)
                throw ExportArchiveError.io(operation: "mkdir", path: url.path, code: code)
            }
            if isPrivate { _ = ExportFiles.restrictToOwner(url.path) }
            do {
                let lock = try ExportLock(url.appendingPathComponent(ExportTemporaryDirectory.lockFileName).path, creates: true)
                return ExportTemporaryDirectory(url: url, name: name, fileLock: lock)
            } catch {
                ExportFiles.removeFolder(url)
                ExportTemporaryDirectory.setActive(name, false)
                if let operation = lockErrorOperation, case let ExportArchiveError.io(_, _, code) = error {
                    throw ExportArchiveError.io(operation: operation, path: url.path, code: code)
                }
                throw error
            }
        }

        func removeIfStale(_ url: URL, now: Date = Date(), beforeRemove: ((URL) -> Void)? = nil) -> Bool {
            let name = url.lastPathComponent
            guard matches(name), !ExportTemporaryDirectory.isActive(name),
                  let info = try? ExportFiles.info(url.path), info.isOwned else {
                return false
            }
            switch info.kind {
            case .file:
                return allowsLegacyFile && ExportLock.isFree(url.path) && ExportFiles.remove(url.path) == 0
            case .directory:
                guard ExportTemporaryDirectory.isUnlockedOrExpired(url, modified: info.modified, now: now) else {
                    return false
                }
                beforeRemove?(url)
                return ExportFiles.removeFolder(url)
            case .other:
                return false
            }
        }

        func sweep(in root: URL, now: Date = Date(), beforeRemove: ((URL) -> Void)? = nil) -> [String] {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
                return []
            }
            return names.filter { name in
                matches(name) && removeIfStale(root.appendingPathComponent(name), now: now, beforeRemove: beforeRemove)
            }
        }
    }

    static let lockFileName = ".lock"
    static let unlockedGracePeriod: TimeInterval = 600

    private static let activeLock = NSLock()
    private static var activeNames = Set<String>()

    let url: URL
    let name: String
    private let stateLock = NSLock()
    private var active = true
    private var discarded = false
    private let fileLock: ExportLock

    var lockPath: String { url.appendingPathComponent(Self.lockFileName).path }

    private init(url: URL, name: String, fileLock: ExportLock) {
        (self.url, self.name, self.fileLock) = (url, name, fileLock)
    }

    deinit {
        discard()
    }

    private static func setActive(_ name: String, _ value: Bool) {
        activeLock.lock()
        if value { activeNames.insert(name) } else { activeNames.remove(name) }
        activeLock.unlock()
    }

    private static func isActive(_ name: String) -> Bool {
        activeLock.lock()
        defer { activeLock.unlock() }
        return activeNames.contains(name)
    }

    static func isUnlockedOrExpired(_ directory: URL, modified: Date, now: Date) -> Bool {
        let lockPath = directory.appendingPathComponent(lockFileName).path
        do {
            return try ExportFiles.info(lockPath).kind == .file && ExportLock.isFree(lockPath)
        } catch ExportArchiveError.io(_, _, ENOENT) {
            return now.timeIntervalSince(modified) > unlockedGracePeriod
        } catch {
            return false
        }
    }

    func unlinkLock() -> Int32 { fileLock.removeFile(lockPath) }

    func keep() {
        stateLock.lock()
        discarded = true
        stateLock.unlock()
    }

    func discard() {
        stateLock.lock()
        let shouldDiscard = !discarded
        discarded = true
        let wasActive = active
        active = false
        stateLock.unlock()
        if shouldDiscard { fileLock.discard(url) }
        if wasActive { Self.setActive(name, false) }
    }
}

public final class ExportStagingDirectory {
    public let url: URL
    public let name: String

    static let partialRecordName = ".partial-path"
    private static let directory = ExportTemporaryDirectory.Spec(prefix: "staging-", suffix: "", isPrivate: true, allowsLegacyFile: false, lockErrorOperation: "mkdir")

    private let temporary: ExportTemporaryDirectory

    private init(_ temporary: ExportTemporaryDirectory) {
        self.temporary = temporary
        self.url = temporary.url
        self.name = temporary.name
    }

    public static func create(in root: URL) throws -> ExportStagingDirectory {
        try prepareRoot(root)
        return ExportStagingDirectory(try directory.create(in: root))
    }

    static func prepareRoot(_ root: URL) throws {
        let created = ExportFiles.makeDirectory(root.path, isPrivate: true)
        if created == ENOENT {
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: ENOENT)
            }
        } else if created != 0, created != EEXIST {
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: created)
        }
        let info = try ExportFiles.info(root.path, operation: "mkdir")
        guard info.kind == .directory, info.isOwned else {
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: ENOTDIR)
        }
        let restricted = ExportFiles.restrictToOwner(root.path)
        guard restricted == 0 else {
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: restricted)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = root
        try? mutableRoot.setResourceValues(values)
    }

    public func recordPartial(_ partial: URL?) {
        let record = url.appendingPathComponent(ExportStagingDirectory.partialRecordName)
        if let partial = partial {
            try? Data(partial.path.utf8).write(to: record, options: .atomic)
        } else {
            _ = ExportFiles.remove(record.path)
        }
    }

    public func remove() {
        temporary.discard()
    }

    static func isStagingName(_ name: String) -> Bool {
        directory.matches(name)
    }

    static func removeRecordedPartial(in directory: URL, now: Date) {
        let record = directory.appendingPathComponent(partialRecordName)
        guard let data = try? Data(contentsOf: record), data.count < 4096, let path = String(data: data, encoding: .utf8), ExportFiles.isAbsolute(path) else {
            return
        }
        EncryptedWebExport.removePartialIfStale(URL(fileURLWithPath: path), now: now)
    }

    @discardableResult
    public static func sweep(root: URL, now: Date = Date()) -> [String] {
        directory.sweep(in: root, now: now) { removeRecordedPartial(in: $0, now: now) }
    }
}
