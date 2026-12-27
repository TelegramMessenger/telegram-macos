import Foundation
import TelegramRust

public enum EncryptedExportOutcome: Equatable {
    case exported(URL)
    case cancelled
    case exportFailed
    case stagingFailed(ExportArchiveError)
    case failed(ExportArchiveError)
}

public enum EncryptedExportJob {
    public static func run(stagingRoot: URL, destinationDirectory: URL, folderName: String, password: String, chunkSize: Int = EncryptedWebExport.defaultChunkSize, iterations: Int = EncryptedWebExport.defaultIterations, availableCapacity: @escaping (URL) -> Int64? = EncryptedWebExport.availableCapacity, isCancelled: @escaping () -> Bool, produce: (URL) -> Bool, progress: @escaping (Double) -> Void) -> EncryptedExportOutcome {
        guard !password.isEmpty else {
            return .failed(.invalidPassword)
        }
        var startInput: [UInt8] = [1, 0]
        ExportWire.appendU32(UInt32(chunkSize), to: &startInput)
        ExportWire.appendU32(UInt32(iterations), to: &startInput)
        ExportWire.appendU64(EncryptedWebExport.spaceCheckInterval, to: &startInput)
        ExportWire.appendString(EncryptedWebExport.neutralBaseName(date: Date()), to: &startInput)
        ExportWire.appendString(password.precomposedStringWithCanonicalMapping, to: &startInput)
        ExportWire.appendString(destinationDirectory.path, to: &startInput)
        ExportWire.appendString(stagingRoot.path, to: &startInput)
        ExportWire.appendString(folderName, to: &startInput)
        guard let handle = telegram_export_session_start(1, startInput, startInput.count).object else {
            return .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))
        }
        defer { _ = loom_bridge_free(handle) }
        var reply: [UInt8] = [0]
        while true {
            guard let event = telegram_export_session_step(handle, reply, reply.count).bytes, !event.isEmpty else {
                return isCancelled() ? .cancelled : .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))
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
            case 5:
                ExportStagingDirectory.excludeFromBackup(stagingRoot)
                let path = String(decoding: event[1...], as: UTF8.self)
                let produced = produce(URL(fileURLWithPath: path, isDirectory: true))
                reply = [4, produced ? 1 : 0]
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
            case 11:
                guard event.count >= 2 else {
                    return .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))
                }
                switch event[1] {
                case 0:
                    let path = String(decoding: event[2...], as: UTF8.self)
                    return .exported(URL(fileURLWithPath: path, isDirectory: true))
                case 1:
                    return .cancelled
                case 2:
                    return .exportFailed
                case 3:
                    var offset = 2
                    return .stagingFailed(ExportWire.decodeError(event, at: &offset))
                case 4:
                    var offset = 2
                    return .failed(ExportWire.decodeError(event, at: &offset))
                default:
                    return .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))
                }
            default:
                return .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))
            }
        }
    }
}
