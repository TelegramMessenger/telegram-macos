import Foundation
import TelegramRust

public enum EncryptedWebExport {
    public static let viewerFileName = "Telegram Export.html"
    public static let dataFolderName = "data"
    public static let namePrefix = "Telegram Export"
    public static let defaultChunkSize = 4 << 20
    public static let defaultIterations = 600_000
    public static let formatVersion = 1
    public static let safetyMargin: Int64 = 256 * 1024 * 1024
    public static let spaceCheckInterval: UInt64 = 64 * 1024 * 1024
    static let viewerBudget: Int64 = 1 << 20

    struct Item {
        let url: URL
        let path: String
        let size: UInt64
    }

    static func scan(_ folder: URL) throws -> [Item] {
        let input = Array(folder.path.utf8)
        guard let bytes = telegram_export_scan(0, input, input.count).bytes, !bytes.isEmpty else {
            throw ExportArchiveError.io(operation: "list", path: folder.path, code: EIO)
        }
        if bytes[0] != 0 {
            var offset = 0
            throw ExportWire.decodeError(bytes, at: &offset)
        }
        var offset = 1
        let count = Int(ExportWire.readU32(bytes, at: &offset))
        var items: [Item] = []
        items.reserveCapacity(count)
        for _ in 0 ..< count {
            let relative = ExportWire.readString(bytes, at: &offset)
            let size = ExportWire.readU64(bytes, at: &offset)
            items.append(Item(url: folder.appendingPathComponent(relative), path: relative, size: size))
        }
        return items
    }

    public static func availableCapacity(_ url: URL) -> Int64? {
        ExportFiles.availableCapacity(url)
    }

    static func chunkCount(size: UInt64, chunkSize: Int) -> Int {
        max(1, Int((size + UInt64(chunkSize) - 1) / UInt64(chunkSize)))
    }

    public static func requiredSpace(fileSizes: [UInt64], chunkSize: Int = defaultChunkSize) -> Int64 {
        var input: [UInt8] = []
        input.reserveCapacity(fileSizes.count * 8)
        for size in fileSizes {
            ExportWire.appendU64(size, to: &input)
        }
        var output = [UInt8](repeating: 0, count: 8)
        guard telegram_export_required_space(UInt64(chunkSize), input, input.count, &output, 8) == TELEGRAM_RUST_DONE else {
            return Int64.max
        }
        var offset = 0
        return ExportWire.readI64(output, at: &offset)
    }

    public static func neutralBaseName(date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "\(namePrefix) \(formatter.string(from: date))"
    }

    static func finalName(_ base: String, attempt: Int) -> String {
        attempt <= 1 ? base : "\(base) \(attempt)"
    }

    static func isPartialName(_ name: String) -> Bool {
        let input = Array(name.utf8)
        var out: [UInt8] = [0]
        guard telegram_export_name_check(0, input, input.count, &out, 1) == TELEGRAM_RUST_DONE else {
            return false
        }
        return out[0] != 0
    }

    @discardableResult
    static func removePartialIfStale(_ url: URL, now: Date = Date()) -> Bool {
        var input: [UInt8] = []
        ExportWire.appendU64(now.timeIntervalSince1970.bitPattern, to: &input)
        let pool = (try? ExportPassword.secureRandomBytes(64)) ?? []
        ExportWire.appendBytes(pool, to: &input)
        input.append(contentsOf: url.path.utf8)
        guard let bytes = telegram_export_sweep(2, input, input.count).bytes, let first = bytes.first else {
            return false
        }
        return first != 0
    }

    @discardableResult
    public static func removeLeftoverPartials(in directory: URL, now: Date = Date()) -> [String] {
        var input: [UInt8] = []
        ExportWire.appendU64(now.timeIntervalSince1970.bitPattern, to: &input)
        let pool = (try? ExportPassword.secureRandomBytes(512)) ?? []
        ExportWire.appendBytes(pool, to: &input)
        input.append(contentsOf: directory.path.utf8)
        guard let bytes = telegram_export_sweep(0, input, input.count).bytes, bytes.count >= 4 else {
            return []
        }
        var offset = 0
        let count = Int(ExportWire.readU32(bytes, at: &offset))
        var names: [String] = []
        names.reserveCapacity(count)
        for _ in 0 ..< count {
            names.append(ExportWire.readString(bytes, at: &offset))
        }
        return names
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
        var startInput: [UInt8] = [removesSourceFiles ? 1 : 0, onPartial != nil ? 1 : 0]
        ExportWire.appendU32(UInt32(chunkSize), to: &startInput)
        ExportWire.appendU32(UInt32(iterations), to: &startInput)
        ExportWire.appendU64(spaceCheckInterval, to: &startInput)
        ExportWire.appendString(baseName, to: &startInput)
        ExportWire.appendString(password.precomposedStringWithCanonicalMapping, to: &startInput)
        ExportWire.appendString(destinationDirectory.path, to: &startInput)
        ExportWire.appendString(folder.path, to: &startInput)
        guard let handle = telegram_export_session_start(0, startInput, startInput.count).object else {
            throw ExportArchiveError.io(operation: "export", path: destinationDirectory.path, code: EIO)
        }
        defer { _ = loom_bridge_free(handle) }
        var reply: [UInt8] = [0]
        while true {
            guard let event = telegram_export_session_step(handle, reply, reply.count).bytes, !event.isEmpty else {
                throw ExportArchiveError.io(operation: "export", path: destinationDirectory.path, code: EIO)
            }
            switch event[0] {
            case 1:
                let path = String(decoding: event[1...], as: UTF8.self)
                if let value = availableCapacity(URL(fileURLWithPath: path, isDirectory: true)) {
                    reply = [1, 1]
                    ExportWire.appendU64(UInt64(bitPattern: value), to: &reply)
                } else {
                    reply = [1, 0]
                }
            case 2:
                reply = [2, isCancelled() ? 1 : 0]
            case 3:
                var offset = 1
                let count = Int(ExportWire.readU32(event, at: &offset))
                for _ in 0 ..< count {
                    let fraction = Double(bitPattern: ExportWire.readU64(event, at: &offset))
                    progress(fraction)
                }
                reply = [0]
            case 4:
                if event.count > 1 && event[1] != 0 {
                    let path = String(decoding: event[2...], as: UTF8.self)
                    onPartial?(URL(fileURLWithPath: path, isDirectory: true))
                } else {
                    onPartial?(nil)
                }
                reply = [0]
            case 6:
                var offset = 1
                let count = Int(ExportWire.readU32(event, at: &offset))
                let random = (try? ExportPassword.secureRandomBytes(count)) ?? []
                reply = [5] + random
            case 7:
                var offset = 1
                let count = Int(ExportWire.readU32(event, at: &offset))
                reply = [6]
                for _ in 0 ..< count {
                    let fd = ExportWire.readI32(event, at: &offset)
                    #if os(macOS)
                    let code: Int32 = fsync(fd) == 0 ? 0 : errno
                    #else
                    let code: Int32 = 0
                    #endif
                    ExportWire.appendU32(UInt32(bitPattern: code), to: &reply)
                }
            case 10:
                if event.count > 1 && event[1] == 0 {
                    let path = String(decoding: event[2...], as: UTF8.self)
                    return URL(fileURLWithPath: path, isDirectory: true)
                }
                var offset = 1
                throw ExportWire.decodeError(event, at: &offset)
            default:
                throw ExportArchiveError.io(operation: "export", path: destinationDirectory.path, code: EIO)
            }
        }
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
    private var sinceSpaceCheck: UInt64 = 0

    init(root: URL, keys: ExportKeys, exportId: [UInt8], chunkSize: Int, isCancelled: @escaping () -> Bool, spaceCheckInterval: UInt64, checkSpace: @escaping () throws -> Void) throws {
        self.data = root.appendingPathComponent(EncryptedWebExport.dataFolderName, isDirectory: true)
        self.keys = keys
        self.exportId = exportId
        self.chunkSize = chunkSize
        self.isCancelled = isCancelled
        self.spaceCheckInterval = spaceCheckInterval
        self.checkSpace = checkSpace
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: false)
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
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(fileId).\(index).js").path
    }

    func encryptFile(at url: URL, expectedSize: UInt64, fileId: [UInt8], progress: (Int) -> Void) throws -> Int {
        let input = Array(url.path.utf8)
        guard let result = telegram_export_read_file(expectedSize, input, input.count).bytes, !result.isEmpty else {
            throw ExportArchiveError.io(operation: "read", path: url.path, code: EIO)
        }
        if result[0] != 0 {
            var offset = 0
            throw ExportWire.decodeError(result, at: &offset)
        }
        let bytes = Array(result[1...])
        let chunks = EncryptedWebExport.chunkCount(size: UInt64(bytes.count), chunkSize: chunkSize)
        let idText = ExportCrypto.hex(fileId)
        for index in 0 ..< chunks {
            if isCancelled() {
                throw ExportArchiveError.cancelled
            }
            let start = index * chunkSize
            let end = min(bytes.count, start + chunkSize)
            let part = Array(bytes[start ..< end])
            try writeChunk(part, count: part.count, fileId: fileId, idText: idText, index: index, isLast: index == chunks - 1)
            progress(part.count)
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
        var input: [UInt8] = []
        ExportWire.appendString(path, to: &input)
        input.append(contentsOf: content)
        guard let result = telegram_export_write_file(0, input, input.count).bytes, !result.isEmpty else {
            throw ExportArchiveError.io(operation: "write", path: path, code: EIO)
        }
        if result[0] != 0 {
            var offset = 0
            throw ExportWire.decodeError(result, at: &offset)
        }
        sinceSpaceCheck += UInt64(content.count)
        if sinceSpaceCheck >= spaceCheckInterval {
            sinceSpaceCheck = 0
            try checkSpace()
        }
    }
}
