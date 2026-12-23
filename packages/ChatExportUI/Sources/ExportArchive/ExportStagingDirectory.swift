import Foundation

public final class ExportStagingDirectory {
    public let url: URL
    public let name: String

    static let namePrefix = "staging-"
    static let lockFileName = ".lock"
    static let partialRecordName = ".partial-path"
    static let unlockedGracePeriod: TimeInterval = 600

    private static let lock = NSLock()
    private static var active = Set<String>()
    private let stateLock = NSLock()
    private var removed = false
    private let fileLock: ExportLock

    private init(url: URL, name: String, fileLock: ExportLock) {
        self.url = url
        self.name = name
        self.fileLock = fileLock
    }

    deinit {
        remove()
    }

    private static func setActive(_ name: String, _ value: Bool) {
        lock.lock()
        if value {
            active.insert(name)
        } else {
            active.remove(name)
        }
        lock.unlock()
    }

    public static func create(in root: URL) throws -> ExportStagingDirectory {
        try prepareRoot(root)
        let name = namePrefix + UUID().uuidString
        setActive(name, true)
        let url = root.appendingPathComponent(name, isDirectory: true)
        let code = ExportFiles.makeDirectory(url.path, isPrivate: true)
        if code != 0 {
            setActive(name, false)
            throw ExportArchiveError.io(operation: "mkdir", path: url.path, code: code)
        }
        _ = ExportFiles.restrictToOwner(url.path)
        do {
            let fileLock = try ExportLock(url.appendingPathComponent(lockFileName).path, creates: true)
            return ExportStagingDirectory(url: url, name: name, fileLock: fileLock)
        } catch {
            try? FileManager.default.removeItem(at: url)
            setActive(name, false)
            guard case let ExportArchiveError.io(_, _, code) = error else {
                throw error
            }
            throw ExportArchiveError.io(operation: "mkdir", path: url.path, code: code)
        }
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
        stateLock.lock()
        let alreadyRemoved = removed
        removed = true
        stateLock.unlock()
        if alreadyRemoved {
            return
        }
        fileLock.discard(url)
        ExportStagingDirectory.setActive(name, false)
    }

    static func isStagingName(_ name: String) -> Bool {
        guard name.hasPrefix(namePrefix) else {
            return false
        }
        let value = String(name.dropFirst(namePrefix.count))
        return UUID(uuidString: value)?.uuidString == value
    }

    static func isStale(_ directory: URL, now: Date) -> Bool {
        guard let info = try? ExportFiles.info(directory.path), info.kind == .directory, info.isOwned else {
            return false
        }
        let lockPath = directory.appendingPathComponent(lockFileName).path
        do {
            return try ExportFiles.info(lockPath).kind == .file && ExportLock.isFree(lockPath)
        } catch ExportArchiveError.io(_, _, ENOENT) {
            return now.timeIntervalSince(info.modified) > unlockedGracePeriod
        } catch {
            return false
        }
    }

    static func removeRecordedPartial(in directory: URL, now: Date) {
        let record = directory.appendingPathComponent(partialRecordName)
        guard let data = try? Data(contentsOf: record), data.count < 4096, let path = String(data: data, encoding: .utf8), ExportFiles.isAbsolute(path) else {
            return
        }
        let partial = URL(fileURLWithPath: path)
        EncryptedWebExport.removePartialIfStale(partial, now: now)
    }

    @discardableResult
    public static func sweep(root: URL, now: Date = Date()) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
            return []
        }
        lock.lock()
        let activeNow = active
        lock.unlock()
        var removedNames: [String] = []
        for name in names where isStagingName(name) && !activeNow.contains(name) {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            guard isStale(directory, now: now) else {
                continue
            }
            removeRecordedPartial(in: directory, now: now)
            try? FileManager.default.removeItem(at: directory)
            removedNames.append(name)
        }
        return removedNames
    }
}
