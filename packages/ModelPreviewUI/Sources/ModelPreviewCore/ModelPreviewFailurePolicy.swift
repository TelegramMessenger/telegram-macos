import ContentDigest
import Foundation
import ModelPreviewPolicy
import PlatformServices

struct ModelPreviewFailurePolicy {
    private let file: URL?
    private var quarantine = ModelQuarantine()

    static var defaultFile: URL? {
        PlatformRegularFiles.failureLedger("ModelPreview/quarantine-v1.json")
    }

    init(file: URL? = Self.defaultFile, build: String = PlatformRegularFiles.appBuild) {
        self.file = file
        guard let file else { return }
        Platform.current.regularFiles.resetFailureLedger(file, build: build)
        guard let ledger = Platform.current.regularFiles.readFile(file, maximumBytes: ModelQuarantine.maximumBytes) else { return }
        quarantine = ModelQuarantine(data: Data(ledger.bytes), maximumSize: ModelPreviewLimits.standard.maxFileSize, formats: ModelPreviewFormat.importExtensions)
    }

    func contains(_ file: FileHandle, format: String) -> Bool {
        guard let size = Platform.current.regularFiles.readOnlySize(file, maximumBytes: ModelPreviewLimits.standard.maxFileSize) else { return false }
        return quarantine.contains(size: size, format: format) { Self.digest(file, size: size) }
    }

    mutating func record(_ file: FileHandle, format: String) {
        guard let size = Platform.current.regularFiles.readOnlySize(file, maximumBytes: ModelPreviewLimits.standard.maxFileSize),
              let digest = Self.digest(file, size: size) else { return }
        quarantine.record(size: size, format: format, digest: digest)
        guard let ledger = self.file, let bytes = quarantine.data else { return }
        try? FileManager.default.createDirectory(at: ledger.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? bytes.write(to: ledger, options: .atomic)
    }

    mutating func recordFailure(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        quarantine.recordFailure(now: now)
    }

    func allowsConnection(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        quarantine.allowsConnection(now: now)
    }

    private static func digest(_ file: FileHandle, size: Int64) -> Data? {
        var hash = SHA256Digest()
        guard Platform.current.regularFiles.readChunks(file, size: size, consume: { hash.update($0) }) else { return nil }
        return Data(hash.finalize())
    }
}

public enum ModelPreviewFileDescriptor {
    public static func acceptable(_ file: FileHandle, maximumSize: Int64) -> Bool {
        Platform.current.regularFiles.readOnlySize(file, maximumBytes: maximumSize) != nil
    }
}
