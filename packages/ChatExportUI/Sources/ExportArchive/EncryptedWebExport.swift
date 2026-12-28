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

    enum SessionStep<T> {
        case reply([UInt8])
        case finish(T)
    }

    static func runSession<T>(
        kind: UInt64, flags: [UInt8], chunkSize: Int, iterations: Int, spaceCheckInterval: UInt64,
        baseName: String, password: String, destinationDirectory: URL, sourcePath: String, extraStrings: [String] = [],
        availableCapacity: (URL) -> Int64?, isCancelled: () -> Bool, progress: (Double) -> Void,
        onStartFailure: () throws -> T, onStepFailure: () throws -> T,
        handleEvent: ([UInt8]) throws -> SessionStep<T>
    ) rethrows -> T {
        var startInput = flags
        ExportWire.appendU32(UInt32(chunkSize), to: &startInput)
        ExportWire.appendU32(UInt32(iterations), to: &startInput)
        ExportWire.appendU64(spaceCheckInterval, to: &startInput)
        ExportWire.appendString(baseName, to: &startInput)
        ExportWire.appendString(password.precomposedStringWithCanonicalMapping, to: &startInput)
        ExportWire.appendString(destinationDirectory.path, to: &startInput)
        ExportWire.appendString(sourcePath, to: &startInput)
        for value in extraStrings { ExportWire.appendString(value, to: &startInput) }
        guard let handle = telegram_export_session_start(kind, startInput, startInput.count).object else {
            return try onStartFailure()
        }
        defer { _ = loom_bridge_free(handle) }
        var reply: [UInt8] = [0]
        while true {
            guard let event = telegram_export_session_step(handle, reply, reply.count).bytes, !event.isEmpty else {
                return try onStepFailure()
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
                for _ in 0 ..< count { progress(Double(bitPattern: ExportWire.readU64(event, at: &offset))) }
                reply = [0]
            case 6:
                var offset = 1
                let count = Int(ExportWire.readU32(event, at: &offset))
                reply = [5] + ((try? ExportPassword.secureRandomBytes(count)) ?? [])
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
            default:
                switch try handleEvent(event) {
                case let .reply(next): reply = next
                case let .finish(result): return result
                }
            }
        }
    }

    public static func write(folder: URL, destinationDirectory: URL, baseName: String, password: String, removesSourceFiles: Bool = true, chunkSize: Int = defaultChunkSize, iterations: Int = defaultIterations, spaceCheckInterval: UInt64 = EncryptedWebExport.spaceCheckInterval, availableCapacity: @escaping (URL) -> Int64? = EncryptedWebExport.availableCapacity, onPartial: ((URL?) -> Void)? = nil, isCancelled: @escaping () -> Bool, progress: @escaping (Double) -> Void) throws -> URL {
        precondition(chunkSize > 0 && chunkSize <= 1 << 30)
        guard !password.isEmpty else { throw ExportArchiveError.invalidPassword }
        let ioError: () throws -> URL = { throw ExportArchiveError.io(operation: "export", path: destinationDirectory.path, code: EIO) }
        return try runSession(
            kind: 0, flags: [removesSourceFiles ? 1 : 0, onPartial != nil ? 1 : 0], chunkSize: chunkSize, iterations: iterations,
            spaceCheckInterval: spaceCheckInterval, baseName: baseName, password: password, destinationDirectory: destinationDirectory,
            sourcePath: folder.path, availableCapacity: availableCapacity, isCancelled: isCancelled, progress: progress,
            onStartFailure: ioError, onStepFailure: ioError
        ) { event in
            switch event[0] {
            case 4:
                onPartial?(event.count > 1 && event[1] != 0 ? URL(fileURLWithPath: String(decoding: event[2...], as: UTF8.self), isDirectory: true) : nil)
                return .reply([0])
            case 10:
                if event.count > 1 && event[1] == 0 {
                    return .finish(URL(fileURLWithPath: String(decoding: event[2...], as: UTF8.self), isDirectory: true))
                }
                var offset = 1
                throw ExportWire.decodeError(event, at: &offset)
            default:
                throw ExportArchiveError.io(operation: "export", path: destinationDirectory.path, code: EIO)
            }
        }
    }
}
