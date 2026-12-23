import ContentDigest
import ModelPreviewPolicy
import Foundation

struct ModelPreviewFailurePolicy {
    private let file: URL?
    private var quarantine = ModelQuarantine()

    static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("ModelPreview/quarantine-v1.json")
    }

    init(file: URL? = Self.defaultFile, build: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "") {
        self.file = file
        guard let file else { return }
        Self.resetForBuild(file, build: build)
        guard let bytes = ModelInputFile.readLedger(file.path, limit: ModelQuarantine.maximumBytes) else { return }
        quarantine = ModelQuarantine(data: bytes, maximumSize: ModelPreviewLimits.standard.maxFileSize, formats: ModelPreviewFormat.importExtensions)
    }

    static func resetForBuild(_ file: URL, build: String) {
        guard !build.isEmpty else { return }
        let marker = file.appendingPathExtension("build")
        let stored = ModelInputFile.readLedger(marker.path, limit: 256).flatMap { String(data: $0, encoding: .utf8) }
        guard stored != build else { return }
        ModelInputFile.unlinkLedger(file.path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(build.utf8).write(to: marker, options: .atomic)
    }

    func contains(_ descriptor: Int32, format: String) -> Bool {
        guard let size = ModelInputFile.size(descriptor, maximumSize: ModelPreviewLimits.standard.maxFileSize) else { return false }
        return quarantine.contains(size: size, format: format) { Self.digest(descriptor, size: size) }
    }

    mutating func record(_ descriptor: Int32, format: String) {
        guard let size = ModelInputFile.size(descriptor, maximumSize: ModelPreviewLimits.standard.maxFileSize), let digest = Self.digest(descriptor, size: size) else { return }
        quarantine.record(size: size, format: format, digest: digest)
        guard let file, let bytes = quarantine.data else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? bytes.write(to: file, options: .atomic)
    }

    mutating func recordFailure(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        quarantine.recordFailure(now: now)
    }

    func allowsConnection(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        quarantine.allowsConnection(now: now)
    }

    private static func digest(_ descriptor: Int32, size: Int64) -> Data? {
        var hash = SHA256Digest()
        guard ModelInputFile.visit(descriptor, size: size, consume: { hash.update($0) }) else { return nil }
        return Data(hash.finalize())
    }
}

public enum ModelPreviewFileDescriptor {
    public static func acceptable(_ descriptor: Int32, maximumSize: Int64) -> Bool {
        ModelInputFile.size(descriptor, maximumSize: maximumSize) != nil
    }
}
