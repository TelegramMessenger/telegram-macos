import Foundation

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
        ExportStagingDirectory.sweep(root: stagingRoot)
        let staging: ExportStagingDirectory
        do {
            staging = try ExportStagingDirectory.create(in: stagingRoot)
        } catch let error as ExportArchiveError {
            return .stagingFailed(error)
        } catch {
            return .stagingFailed(.io(operation: "mkdir", path: stagingRoot.path, code: EIO))
        }
        defer {
            staging.remove()
        }
        var folder = staging.url.appendingPathComponent(folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try FileManager.default.removeItem(at: folder)
        } catch {
            folder = staging.url.appendingPathComponent("ChatExport", isDirectory: true)
        }
        let produced = produce(folder)
        if isCancelled() {
            return .cancelled
        }
        guard produced else {
            return .exportFailed
        }
        do {
            let url = try EncryptedWebExport.write(folder: folder, destinationDirectory: destinationDirectory, baseName: EncryptedWebExport.neutralBaseName(date: Date()), password: password, chunkSize: chunkSize, iterations: iterations, availableCapacity: availableCapacity, onPartial: { partial in
                staging.recordPartial(partial)
            }, isCancelled: isCancelled, progress: progress)
            if isCancelled() {
                try? FileManager.default.removeItem(at: url)
                return .cancelled
            }
            return .exported(url)
        } catch let error as ExportArchiveError {
            if error == .cancelled || isCancelled() {
                return .cancelled
            }
            if let path = error.path, path == staging.url.path || path.hasPrefix(staging.url.path + "/") {
                return .stagingFailed(error)
            }
            return .failed(error)
        } catch {
            return isCancelled() ? .cancelled : .failed(.io(operation: "export", path: destinationDirectory.path, code: EIO))
        }
    }
}
