import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

func openLockedFile(_ path: String, flags: Int32, mode: mode_t) -> Int32 {
    #if os(Linux)
    let descriptor = open(path, flags | O_CLOEXEC, mode)
    guard descriptor >= 0 else {
        return -1
    }
    if flock(descriptor, LOCK_EX) == 0 {
        return descriptor
    }
    let code = errno
    _ = close(descriptor)
    errno = code
    return -1
    #else
    let descriptor = open(path, flags | O_EXLOCK | O_CLOEXEC, mode)
    if descriptor >= 0 {
        return descriptor
    }
    let code = errno
    guard code == ENOTSUP || code == EOPNOTSUPP else {
        errno = code
        return -1
    }
    return open(path, flags | O_CLOEXEC, mode)
    #endif
}

func statModificationSeconds(_ info: stat) -> time_t {
    #if os(Linux)
    return info.st_mtim.tv_sec
    #else
    return info.st_mtimespec.tv_sec
    #endif
}

func isUnlockedFile(_ path: String) -> Bool {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else {
        return false
    }
    defer {
        _ = close(descriptor)
    }
    return flock(descriptor, LOCK_EX | LOCK_NB) == 0
}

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
    private var lockDescriptor: Int32

    private init(url: URL, name: String, lockDescriptor: Int32) {
        self.url = url
        self.name = name
        self.lockDescriptor = lockDescriptor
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
        if mkdir(url.path, 0o700) != 0 {
            let code = errno
            setActive(name, false)
            throw ExportArchiveError.io(operation: "mkdir", path: url.path, code: code)
        }
        _ = chmod(url.path, 0o700)
        let descriptor = openLockedFile(url.appendingPathComponent(lockFileName).path, flags: O_RDWR | O_CREAT | O_EXCL, mode: 0o600)
        if descriptor < 0 {
            let code = errno
            try? FileManager.default.removeItem(at: url)
            setActive(name, false)
            throw ExportArchiveError.io(operation: "mkdir", path: url.path, code: code)
        }
        return ExportStagingDirectory(url: url, name: name, lockDescriptor: descriptor)
    }

    static func prepareRoot(_ root: URL) throws {
        if mkdir(root.path, 0o700) != 0 {
            let code = errno
            if code == ENOENT {
                do {
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                } catch {
                    throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: ENOENT)
                }
            } else if code != EEXIST {
                throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: code)
            }
        }
        var info = stat()
        guard lstat(root.path, &info) == 0 else {
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid() else {
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: ENOTDIR)
        }
        if (info.st_mode & 0o777) != 0o700 {
            guard chmod(root.path, 0o700) == 0 else {
                throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: errno)
            }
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
            _ = unlink(record.path)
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
        try? FileManager.default.removeItem(at: url)
        if lockDescriptor >= 0 {
            _ = close(lockDescriptor)
            lockDescriptor = -1
        }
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
        var info = stat()
        guard lstat(directory.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid() else {
            return false
        }
        let lockPath = directory.appendingPathComponent(lockFileName).path
        var lockInfo = stat()
        if lstat(lockPath, &lockInfo) != 0 {
            guard errno == ENOENT else {
                return false
            }
            let modified = Date(timeIntervalSince1970: TimeInterval(statModificationSeconds(info)))
            return now.timeIntervalSince(modified) > unlockedGracePeriod
        }
        guard (lockInfo.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return isUnlockedFile(lockPath)
    }

    static func removeRecordedPartial(in directory: URL, now: Date) {
        let record = directory.appendingPathComponent(partialRecordName)
        guard let data = try? Data(contentsOf: record), data.count < 4096, let path = String(data: data, encoding: .utf8), path.hasPrefix("/") else {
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
