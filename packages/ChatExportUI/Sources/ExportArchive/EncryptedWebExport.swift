import Foundation

public enum EncryptedWebExport {
    public static let viewerFileName = "Telegram Export.html"
    public static let dataFolderName = "data"
    public static let namePrefix = "Telegram Export"
    public static let defaultChunkSize = 4 << 20
    public static let defaultIterations = 600_000
    public static let formatVersion = 1
    public static let safetyMargin: Int64 = 256 * 1024 * 1024
    public static let spaceCheckInterval: UInt64 = 64 * 1024 * 1024
    static let entryCandidates = ["export_results.html", "messages.html"]
    static let viewerBudget: Int64 = 1 << 20
    private static let partialDirectory = ExportTemporaryDirectory.Spec(prefix: ".Telegram Export.", suffix: ".partial", isPrivate: false, allowsLegacyFile: true, lockErrorOperation: nil)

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

    static func scan(_ folder: URL) throws -> [Item] {
        var items: [Item] = []
        func walk(_ directory: URL, _ components: [String]) throws {
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            } catch {
                throw ExportArchiveError.io(operation: "list", path: directory.path, code: ExportFiles.code(error))
            }
            for name in names {
                let url = directory.appendingPathComponent(name)
                let info = try ExportFiles.info(url.path)
                switch info.kind {
                case .directory: try walk(url, components + [name])
                case .file: items.append(Item(url: url, path: (components + [name]).joined(separator: "/"), size: info.size))
                case .other: break
                }
            }
        }
        guard (try? ExportFiles.info(folder.path))?.kind == .directory else {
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
        ExportFiles.availableCapacity(url)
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

    static func isPartialName(_ name: String) -> Bool {
        partialDirectory.matches(name)
    }

    @discardableResult
    static func removePartialIfStale(_ url: URL, now: Date = Date()) -> Bool {
        partialDirectory.removeIfStale(url, now: now)
    }

    @discardableResult
    public static func removeLeftoverPartials(in directory: URL, now: Date = Date()) -> [String] {
        partialDirectory.sweep(in: directory, now: now)
    }

    static func publish(_ partial: URL, in directory: URL, base: String, rename exclusive: (String, String) -> Int32 = ExportFiles.exclusiveRename) throws -> URL {
        var attempt = 1
        while true {
            let candidate = directory.appendingPathComponent(finalName(base, attempt: attempt), isDirectory: true)
            let code = ExportFiles.publishFallback(from: partial.path, to: candidate.path, code: exclusive(partial.path, candidate.path))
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
        guard try ExportFiles.info(destinationDirectory.path, operation: "open", followsLinks: true).kind == .directory else {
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

        let base = baseName.isEmpty || baseName.hasPrefix(".") || !ExportFiles.isValidName(baseName) ? namePrefix : baseName
        let partial = try partialDirectory.create(in: destinationDirectory)
        defer {
            partial.discard()
            onPartial?(nil)
        }
        onPartial?(partial.url)

        let writer = try EncryptedWebExportWriter(root: partial.url, keys: keys, exportId: exportId, chunkSize: chunkSize, isCancelled: isCancelled, spaceCheckInterval: spaceCheckInterval, checkSpace: {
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
                _ = ExportFiles.remove(item.url.path)
            }
        }
        indexed.sort { $0.path < $1.path }
        let indexId = try writer.newFileId()
        let indexData = try indexJSON(indexed, entry: entryPath(indexed.map { $0.path }))
        let indexChunks = try writer.encryptData(indexData, fileId: indexId)
        let viewer = ExportViewerPage.html(configuration: try configurationJSON(salt: salt, iterations: iterations, check: ExportCrypto.passwordCheck(keys: keys, exportId: exportId), exportId: exportId, indexId: indexId, indexChunks: indexChunks, chunkSize: chunkSize))
        try writer.writeFile(at: partial.url.appendingPathComponent(viewerFileName).path, bytes: Array(viewer.utf8))
        if isCancelled() {
            throw ExportArchiveError.cancelled
        }
        let unlinked = partial.unlinkLock()
        guard unlinked == 0 else {
            throw ExportArchiveError.io(operation: "unlink", path: partial.lockPath, code: unlinked)
        }
        let published = try publish(partial.url, in: destinationDirectory, base: base)
        partial.keep()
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
        let created = ExportFiles.makeDirectory(data.path, isPrivate: false)
        guard created == 0 else {
            throw ExportArchiveError.io(operation: "mkdir", path: data.path, code: created)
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
            let created = ExportFiles.makeDirectory(directory.path, isPrivate: false)
            if created != 0 && created != EEXIST {
                throw ExportArchiveError.io(operation: "mkdir", path: directory.path, code: created)
            }
            shards.insert(shard)
        }
        return directory.appendingPathComponent("\(fileId).\(index).js").path
    }

    private func readFully(_ file: ExportFile, _ count: Int, path: String) throws -> Int {
        precondition(count >= 0 && count <= buffer.count)
        var filled = 0
        var rest: [UInt8] = []
        while filled < count {
            let result: (count: Int, code: Int32)
            if filled == 0 {
                result = file.read(into: &buffer, count: count)
            } else {
                if rest.count != count - filled {
                    rest = [UInt8](repeating: 0, count: count - filled)
                }
                result = file.read(into: &rest, count: count - filled)
                if result.count > 0 {
                    buffer.replaceSubrange(filled ..< filled + result.count, with: rest[0 ..< result.count])
                }
            }
            guard result.code == 0 else {
                throw ExportArchiveError.io(operation: "read", path: path, code: result.code)
            }
            if result.count == 0 {
                break
            }
            filled += result.count
        }
        return filled
    }

    func encryptFile(at url: URL, expectedSize: UInt64, fileId: [UInt8], progress: (Int) -> Void) throws -> Int {
        let input = try ExportFile(reading: url.path)
        defer {
            _ = input.close()
        }
        let size = try input.regularSize(url.path)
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
                var extra: [UInt8] = [0]
                let more = input.read(into: &extra, count: 1)
                guard more.count == 0, more.code == 0 else {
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
        let file = try ExportFile(creating: path)
        defer {
            _ = file.close()
        }
        var pending = content
        while !pending.isEmpty {
            let result = file.write(pending)
            guard result.code == 0, result.count > 0 else {
                throw ExportArchiveError.io(operation: "write", path: path, code: result.code == 0 ? EIO : result.code)
            }
            pending = result.count == pending.count ? [] : Array(pending[result.count...])
        }
        let synced = file.sync()
        guard synced == 0 else {
            throw ExportArchiveError.io(operation: "sync", path: path, code: synced)
        }
        let closed = file.close()
        guard closed == 0 else {
            throw ExportArchiveError.io(operation: "close", path: path, code: closed)
        }
        sinceSpaceCheck += UInt64(content.count)
        if sinceSpaceCheck >= spaceCheckInterval {
            sinceSpaceCheck = 0
            try checkSpace()
        }
    }
}
