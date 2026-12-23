import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum EncryptedWebExport {
    public static let viewerFileName = "Telegram Export.html"
    public static let dataFolderName = "data"
    public static let namePrefix = "Telegram Export"
    public static let defaultChunkSize = 4 << 20
    public static let defaultIterations = 600_000
    public static let formatVersion = 1
    public static let safetyMargin: Int64 = 256 * 1024 * 1024
    public static let spaceCheckInterval: UInt64 = 64 * 1024 * 1024
    static let partialPrefix = ".Telegram Export."
    static let partialSuffix = ".partial"
    static let lockFileName = ".lock"
    static let unlockedPartialGracePeriod: TimeInterval = 600
    static let entryCandidates = ["export_results.html", "messages.html"]
    static let viewerBudget: Int64 = 1 << 20

    struct Item {
        let url: URL
        let path: String
        let size: UInt64
    }

    struct IndexedFile {
        let path: String
        let id: String
        let size: UInt64
        let chunks: Int
    }

    private static let partialLock = NSLock()
    private static var activePartials = Set<String>()

    static func scan(_ folder: URL) throws -> [Item] {
        var items: [Item] = []
        func walk(_ directory: URL, _ components: [String]) throws {
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            } catch {
                let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
                throw ExportArchiveError.io(operation: "list", path: directory.path, code: Int32(truncatingIfNeeded: underlying?.code ?? Int(EIO)))
            }
            for name in names {
                let url = directory.appendingPathComponent(name)
                var info = stat()
                guard lstat(url.path, &info) == 0 else {
                    throw ExportArchiveError.io(operation: "stat", path: url.path, code: errno)
                }
                let type = info.st_mode & S_IFMT
                if type == S_IFDIR {
                    try walk(url, components + [name])
                } else if type == S_IFREG {
                    items.append(Item(url: url, path: (components + [name]).joined(separator: "/"), size: UInt64(max(0, info.st_size))))
                }
            }
        }
        var info = stat()
        guard lstat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
            throw ExportArchiveError.notADirectory(folder.path)
        }
        try walk(folder, [])
        return items
    }

    static func entryPath(_ paths: [String]) -> String? {
        for candidate in entryCandidates where paths.contains(candidate) {
            return candidate
        }
        return paths.filter { !$0.contains("/") && ($0.hasSuffix(".html") || $0.hasSuffix(".htm")) }.sorted().first
    }

    public static func availableCapacity(_ url: URL) -> Int64? {
        #if os(Linux)
        var info = statvfs()
        guard statvfs(url.path, &info) == 0 else {
            return nil
        }
        let (bytes, overflow) = UInt64(info.f_bavail).multipliedReportingOverflow(by: UInt64(info.f_frsize))
        guard !overflow else {
            return Int64.max
        }
        return bytes > UInt64(Int64.max) ? Int64.max : Int64(bytes)
        #else
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        if let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]), let value = values.volumeAvailableCapacityForImportantUsage, value > 0 {
            return value
        }
        if let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]), let value = values.volumeAvailableCapacity {
            return Int64(value)
        }
        return nil
        #endif
    }

    static func chunkCount(size: UInt64, chunkSize: Int) -> Int {
        return max(1, Int((size + UInt64(chunkSize) - 1) / UInt64(chunkSize)))
    }

    public static func requiredSpace(fileSizes: [UInt64], chunkSize: Int = defaultChunkSize) -> Int64 {
        var total: UInt64 = 0
        var chunks: UInt64 = 0
        var pathBytes: UInt64 = 0
        for size in fileSizes {
            total += size
            chunks += UInt64(chunkCount(size: size, chunkSize: chunkSize))
            pathBytes += 256
        }
        let sealed = total + chunks * UInt64(ExportCrypto.overhead)
        let encoded = (sealed + 2) / 3 * 4 + chunks * 64
        let slack = chunks * 4096
        let index = (pathBytes + 2) / 3 * 4 + 4096
        return Int64(clamping: encoded + slack + index) + viewerBudget + safetyMargin
    }

    public static func neutralBaseName(date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "\(namePrefix) \(formatter.string(from: date))"
    }

    static func finalName(_ base: String, attempt: Int) -> String {
        return attempt <= 1 ? base : "\(base) \(attempt)"
    }

    static func partialName() -> String {
        return "\(partialPrefix)\(UUID().uuidString)\(partialSuffix)"
    }

    static func isPartialName(_ name: String) -> Bool {
        guard name.hasPrefix(partialPrefix), name.hasSuffix(partialSuffix), name.count > partialPrefix.count + partialSuffix.count else {
            return false
        }
        let middle = String(name.dropFirst(partialPrefix.count).dropLast(partialSuffix.count))
        return UUID(uuidString: middle)?.uuidString == middle
    }

    private static func setActive(_ name: String, _ value: Bool) {
        partialLock.lock()
        if value {
            activePartials.insert(name)
        } else {
            activePartials.remove(name)
        }
        partialLock.unlock()
    }

    private static func isActive(_ name: String) -> Bool {
        partialLock.lock()
        defer {
            partialLock.unlock()
        }
        return activePartials.contains(name)
    }

    @discardableResult
    static func removePartialIfStale(_ url: URL, now: Date = Date()) -> Bool {
        let name = url.lastPathComponent
        guard isPartialName(name), !isActive(name) else {
            return false
        }
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_uid == getuid() else {
            return false
        }
        switch info.st_mode & S_IFMT {
        case S_IFREG:
            guard isUnlockedFile(url.path) else {
                return false
            }
            return unlink(url.path) == 0
        case S_IFDIR:
            let lockPath = url.appendingPathComponent(lockFileName).path
            var lockInfo = stat()
            if lstat(lockPath, &lockInfo) == 0 {
                guard (lockInfo.st_mode & S_IFMT) == S_IFREG, isUnlockedFile(lockPath) else {
                    return false
                }
            } else {
                guard errno == ENOENT else {
                    return false
                }
                let modified = Date(timeIntervalSince1970: TimeInterval(statModificationSeconds(info)))
                guard now.timeIntervalSince(modified) > unlockedPartialGracePeriod else {
                    return false
                }
            }
            do {
                try FileManager.default.removeItem(at: url)
                return true
            } catch {
                return false
            }
        default:
            return false
        }
    }

    @discardableResult
    public static func removeLeftoverPartials(in directory: URL, now: Date = Date()) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        var removed: [String] = []
        for name in names where isPartialName(name) {
            if removePartialIfStale(directory.appendingPathComponent(name), now: now) {
                removed.append(name)
            }
        }
        return removed
    }

    static func exclusiveRename(_ source: String, _ destination: String) -> Int32 {
        #if os(Linux)
        return ENOTSUP
        #else
        if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 {
            return 0
        }
        return errno
        #endif
    }

    static func publish(_ partial: URL, in directory: URL, base: String, rename exclusive: (String, String) -> Int32 = exclusiveRename) throws -> URL {
        var attempt = 1
        while true {
            let candidate = directory.appendingPathComponent(finalName(base, attempt: attempt), isDirectory: true)
            var code = exclusive(partial.path, candidate.path)
            if code == ENOTSUP || code == EINVAL {
                if mkdir(candidate.path, 0o700) == 0 {
                    code = rename(partial.path, candidate.path) == 0 ? 0 : errno
                    if code != 0 {
                        _ = rmdir(candidate.path)
                    }
                } else {
                    code = errno
                }
            }
            if code == 0 {
                return candidate
            }
            if (code == EEXIST || code == ENOTEMPTY) && attempt < 10000 {
                attempt += 1
                continue
            }
            throw ExportArchiveError.io(operation: "rename", path: candidate.path, code: code)
        }
    }

    public static func write(folder: URL, destinationDirectory: URL, baseName: String, password: String, removesSourceFiles: Bool = true, chunkSize: Int = defaultChunkSize, iterations: Int = defaultIterations, spaceCheckInterval: UInt64 = EncryptedWebExport.spaceCheckInterval, availableCapacity: @escaping (URL) -> Int64? = EncryptedWebExport.availableCapacity, onPartial: ((URL?) -> Void)? = nil, isCancelled: @escaping () -> Bool, progress: @escaping (Double) -> Void) throws -> URL {
        precondition(chunkSize > 0 && chunkSize <= ExportCrypto.maximumChunkSize)
        guard !password.isEmpty else {
            throw ExportArchiveError.invalidPassword
        }
        let items = try scan(folder)
        let totalBytes = items.reduce(UInt64(0)) { $0 + $1.size }
        var destinationInfo = stat()
        guard stat(destinationDirectory.path, &destinationInfo) == 0 else {
            throw ExportArchiveError.io(operation: "open", path: destinationDirectory.path, code: errno)
        }
        guard (destinationInfo.st_mode & S_IFMT) == S_IFDIR else {
            throw ExportArchiveError.notADirectory(destinationDirectory.path)
        }
        removeLeftoverPartials(in: destinationDirectory)
        if let available = availableCapacity(destinationDirectory) {
            let required = requiredSpace(fileSizes: items.map { $0.size }, chunkSize: chunkSize)
            if available < required {
                throw ExportArchiveError.insufficientSpace(required: required, available: available)
            }
        }
        progress(0)
        let salt = try ExportPassword.secureRandomBytes(ExportCrypto.saltLength)
        let exportId = try ExportPassword.secureRandomBytes(ExportCrypto.exportIdLength)
        let keys = try ExportCrypto.deriveKeys(password: password, salt: salt, iterations: iterations)
        if isCancelled() {
            throw ExportArchiveError.cancelled
        }

        let base = baseName.isEmpty || baseName.hasPrefix(".") || baseName.contains("/") ? namePrefix : baseName
        let name = partialName()
        setActive(name, true)
        let partial = destinationDirectory.appendingPathComponent(name, isDirectory: true)
        guard mkdir(partial.path, 0o755) == 0 else {
            let code = errno
            setActive(name, false)
            throw ExportArchiveError.io(operation: "mkdir", path: partial.path, code: code)
        }
        let lockPath = partial.appendingPathComponent(lockFileName).path
        var lockDescriptor = openLockedFile(lockPath, flags: O_RDWR | O_CREAT | O_EXCL, mode: 0o600)
        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: partial)
            }
            if lockDescriptor >= 0 {
                _ = close(lockDescriptor)
                lockDescriptor = -1
            }
            onPartial?(nil)
            setActive(name, false)
        }
        guard lockDescriptor >= 0 else {
            throw ExportArchiveError.io(operation: "create", path: lockPath, code: errno)
        }
        onPartial?(partial)

        let writer = try EncryptedWebExportWriter(root: partial, keys: keys, exportId: exportId, chunkSize: chunkSize, isCancelled: isCancelled, spaceCheckInterval: spaceCheckInterval, checkSpace: {
            if let available = availableCapacity(destinationDirectory), available < safetyMargin {
                throw ExportArchiveError.lowDiskSpace(available: available)
            }
        })
        var done: UInt64 = 0
        var lastReported = 0.0
        let report: (Int) -> Void = { count in
            done += UInt64(count)
            let fraction = totalBytes == 0 ? 1.0 : min(1.0, Double(done) / Double(totalBytes))
            if fraction - lastReported >= 0.005 {
                lastReported = fraction
                progress(fraction)
            }
        }
        var indexed: [IndexedFile] = []
        indexed.reserveCapacity(items.count)
        for item in items.shuffled() {
            if isCancelled() {
                throw ExportArchiveError.cancelled
            }
            let fileId = try writer.newFileId()
            let chunks = try writer.encryptFile(at: item.url, expectedSize: item.size, fileId: fileId, progress: report)
            indexed.append(IndexedFile(path: item.path, id: ExportCrypto.hex(fileId), size: item.size, chunks: chunks))
            if removesSourceFiles {
                _ = unlink(item.url.path)
            }
        }
        indexed.sort { $0.path < $1.path }
        let indexId = try writer.newFileId()
        let indexData = try indexJSON(indexed, entry: entryPath(indexed.map { $0.path }))
        let indexChunks = try writer.encryptData(indexData, fileId: indexId)
        let viewer = ExportViewerPage.html(configuration: try configurationJSON(salt: salt, iterations: iterations, check: ExportCrypto.passwordCheck(keys: keys, exportId: exportId), exportId: exportId, indexId: indexId, indexChunks: indexChunks, chunkSize: chunkSize))
        try writer.writeFile(at: partial.appendingPathComponent(viewerFileName).path, bytes: Array(viewer.utf8))
        if isCancelled() {
            throw ExportArchiveError.cancelled
        }
        guard unlink(lockPath) == 0 else {
            throw ExportArchiveError.io(operation: "unlink", path: lockPath, code: errno)
        }
        let published = try publish(partial, in: destinationDirectory, base: base)
        succeeded = true
        progress(1.0)
        return published
    }

    static func indexJSON(_ files: [IndexedFile], entry: String?) throws -> Data {
        let object: [String: Any] = [
            "v": formatVersion,
            "entry": entry ?? NSNull(),
            "files": files.map { [$0.path, $0.id, NSNumber(value: $0.size), $0.chunks] as [Any] }
        ]
        guard JSONSerialization.isValidJSONObject(object) else {
            throw ExportArchiveError.invalidName("index")
        }
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [])
        } catch {
            throw ExportArchiveError.invalidName("index")
        }
    }

    static func configurationJSON(salt: [UInt8], iterations: Int, check: [UInt8], exportId: [UInt8], indexId: [UInt8], indexChunks: Int, chunkSize: Int) throws -> String {
        let object: [String: Any] = [
            "format": formatVersion,
            "kdf": [
                "name": "PBKDF2-HMAC-SHA256+HKDF-Expand",
                "iterations": iterations,
                "salt": Data(salt).base64EncodedString(),
                "check": ExportCrypto.hex(check)
            ],
            "cipher": "AES-256-CTR+HMAC-SHA256",
            "export": ExportCrypto.hex(exportId),
            "index": [
                "id": ExportCrypto.hex(indexId),
                "chunks": indexChunks
            ],
            "chunk": chunkSize
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

final class EncryptedWebExportWriter {
    let data: URL
    let keys: ExportKeys
    let exportId: [UInt8]
    let chunkSize: Int
    let isCancelled: () -> Bool
    let spaceCheckInterval: UInt64
    let checkSpace: () throws -> Void
    private var usedIds = Set<[UInt8]>()
    private var shards = Set<String>()
    private var sinceSpaceCheck: UInt64 = 0
    private var buffer: [UInt8]

    init(root: URL, keys: ExportKeys, exportId: [UInt8], chunkSize: Int, isCancelled: @escaping () -> Bool, spaceCheckInterval: UInt64, checkSpace: @escaping () throws -> Void) throws {
        self.data = root.appendingPathComponent(EncryptedWebExport.dataFolderName, isDirectory: true)
        self.keys = keys
        self.exportId = exportId
        self.chunkSize = chunkSize
        self.isCancelled = isCancelled
        self.spaceCheckInterval = spaceCheckInterval
        self.checkSpace = checkSpace
        self.buffer = [UInt8](repeating: 0, count: max(1, chunkSize))
        guard mkdir(data.path, 0o755) == 0 else {
            throw ExportArchiveError.io(operation: "mkdir", path: data.path, code: errno)
        }
    }

    func newFileId() throws -> [UInt8] {
        while true {
            let candidate = try ExportPassword.secureRandomBytes(ExportCrypto.fileIdLength)
            if usedIds.insert(candidate).inserted {
                return candidate
            }
        }
    }

    func chunkPath(fileId: String, index: Int) throws -> String {
        let shard = String(fileId.prefix(2))
        let directory = data.appendingPathComponent(shard, isDirectory: true)
        if !shards.contains(shard) {
            if mkdir(directory.path, 0o755) != 0 && errno != EEXIST {
                throw ExportArchiveError.io(operation: "mkdir", path: directory.path, code: errno)
            }
            shards.insert(shard)
        }
        return directory.appendingPathComponent("\(fileId).\(index).js").path
    }

    private func readFully(_ descriptor: Int32, _ count: Int, path: String) throws -> Int {
        precondition(count >= 0 && count <= buffer.count)
        var filled = 0
        var rest: [UInt8] = []
        while filled < count {
            let result: Int
            if filled == 0 {
                result = read(descriptor, &buffer, count)
            } else {
                if rest.count != count - filled {
                    rest = [UInt8](repeating: 0, count: count - filled)
                }
                result = read(descriptor, &rest, count - filled)
                if result > 0 {
                    buffer.replaceSubrange(filled ..< filled + result, with: rest[0 ..< result])
                }
            }
            if result < 0 {
                if errno == EINTR {
                    continue
                }
                throw ExportArchiveError.io(operation: "read", path: path, code: errno)
            }
            if result == 0 {
                break
            }
            filled += result
        }
        return filled
    }

    func encryptFile(at url: URL, expectedSize: UInt64, fileId: [UInt8], progress: (Int) -> Void) throws -> Int {
        let input = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard input >= 0 else {
            throw ExportArchiveError.io(operation: "open", path: url.path, code: errno)
        }
        defer {
            _ = close(input)
        }
        var info = stat()
        guard fstat(input, &info) == 0 else {
            throw ExportArchiveError.io(operation: "stat", path: url.path, code: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw ExportArchiveError.invalidName(url.path)
        }
        let size = UInt64(max(0, info.st_size))
        guard size == expectedSize else {
            throw ExportArchiveError.sizeChanged(url.path)
        }
        let chunks = EncryptedWebExport.chunkCount(size: size, chunkSize: chunkSize)
        let idText = ExportCrypto.hex(fileId)
        var remaining = size
        for index in 0 ..< chunks {
            if isCancelled() {
                throw ExportArchiveError.cancelled
            }
            let wanted = Int(min(UInt64(chunkSize), remaining))
            let got = try readFully(input, wanted, path: url.path)
            guard got == wanted else {
                throw ExportArchiveError.sizeChanged(url.path)
            }
            remaining -= UInt64(got)
            let isLast = index == chunks - 1
            if isLast {
                var extra: UInt8 = 0
                let more = read(input, &extra, 1)
                guard more == 0 else {
                    throw ExportArchiveError.sizeChanged(url.path)
                }
            }
            try writeChunk(buffer, count: got, fileId: fileId, idText: idText, index: index, isLast: isLast)
            progress(got)
        }
        return chunks
    }

    func encryptData(_ content: Data, fileId: [UInt8]) throws -> Int {
        let chunks = EncryptedWebExport.chunkCount(size: UInt64(content.count), chunkSize: chunkSize)
        let idText = ExportCrypto.hex(fileId)
        let bytes = [UInt8](content)
        for index in 0 ..< chunks {
            if isCancelled() {
                throw ExportArchiveError.cancelled
            }
            let start = index * chunkSize
            let end = min(bytes.count, start + chunkSize)
            let part = Array(bytes[start ..< end])
            try writeChunk(part, count: part.count, fileId: fileId, idText: idText, index: index, isLast: index == chunks - 1)
        }
        return chunks
    }

    private func writeChunk(_ plaintext: [UInt8], count: Int, fileId: [UInt8], idText: String, index: Int, isLast: Bool) throws {
        let sealed = try ExportCrypto.seal(plaintext, count: count, keys: keys, exportId: exportId, fileId: fileId, index: index, isLast: isLast)
        let script = ExportCrypto.chunkScript(fileId: idText, index: index, sealed: sealed)
        try writeFile(at: try chunkPath(fileId: idText, index: index), bytes: script)
    }

    func writeFile(at path: String, bytes content: [UInt8]) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            throw ExportArchiveError.io(operation: "create", path: path, code: errno)
        }
        var closed = false
        defer {
            if !closed {
                _ = close(descriptor)
            }
        }
        var pending = content
        while !pending.isEmpty {
            let result = write(descriptor, pending, pending.count)
            if result < 0 {
                if errno == EINTR {
                    continue
                }
                throw ExportArchiveError.io(operation: "write", path: path, code: errno)
            }
            if result == 0 {
                throw ExportArchiveError.io(operation: "write", path: path, code: EIO)
            }
            pending = result == pending.count ? [] : Array(pending[result...])
        }
        if fsync(descriptor) != 0 {
            throw ExportArchiveError.io(operation: "sync", path: path, code: errno)
        }
        closed = true
        if close(descriptor) != 0 {
            throw ExportArchiveError.io(operation: "close", path: path, code: errno)
        }
        sinceSpaceCheck += UInt64(content.count)
        if sinceSpaceCheck >= spaceCheckInterval {
            sinceSpaceCheck = 0
            try checkSpace()
        }
    }
}
