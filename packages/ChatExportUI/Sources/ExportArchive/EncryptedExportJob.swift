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
        guard !password.isEmpty else { return .failed(.invalidPassword) }
        return EncryptedWebExport.runSession(
            kind: 1, flags: [1, 0], chunkSize: chunkSize, iterations: iterations, spaceCheckInterval: EncryptedWebExport.spaceCheckInterval,
            baseName: EncryptedWebExport.neutralBaseName(date: Date()), password: password, destinationDirectory: destinationDirectory,
            sourcePath: stagingRoot.path, extraStrings: [folderName], availableCapacity: availableCapacity, isCancelled: isCancelled, progress: progress,
            onStartFailure: { .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO)) },
            onStepFailure: { isCancelled() ? .cancelled : .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO)) }
        ) { event in
            switch event[0] {
            case 5:
                ExportStagingDirectory.excludeFromBackup(stagingRoot)
                let produced = produce(URL(fileURLWithPath: String(decoding: event[1...], as: UTF8.self), isDirectory: true))
                return .reply([4, produced ? 1 : 0])
            case 11:
                guard event.count >= 2 else { return .finish(.failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))) }
                switch event[1] {
                case 0: return .finish(.exported(URL(fileURLWithPath: String(decoding: event[2...], as: UTF8.self), isDirectory: true)))
                case 1: return .finish(.cancelled)
                case 2: return .finish(.exportFailed)
                case 3: var offset = 2; return .finish(.stagingFailed(ExportWire.decodeError(event, at: &offset)))
                case 4: var offset = 2; return .finish(.failed(ExportWire.decodeError(event, at: &offset)))
                default: return .finish(.failed(.io(operation: "export", path: destinationDirectory.path, code: EIO)))
                }
            default:
                return .finish(.failed(.io(operation: "export", path: destinationDirectory.path, code: EIO)))
            }
        }
    }
}
