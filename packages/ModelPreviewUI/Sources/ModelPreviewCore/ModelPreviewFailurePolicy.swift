import ModelPreviewPolicy
import Foundation
import CommonCrypto
import Darwin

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
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= ModelQuarantine.maximumBytes else { return }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        let count = read(descriptor, &bytes, bytes.count)
        guard count == bytes.count else { return }
        quarantine = ModelQuarantine(data: Data(bytes), maximumSize: ModelPreviewLimits.standard.maxFileSize, formats: ModelPreviewFormat.importExtensions)
    }

    static func resetForBuild(_ file: URL, build: String) {
        guard !build.isEmpty else { return }
        let marker = file.appendingPathExtension("build")
        let descriptor = open(marker.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        var stored: String?
        if descriptor >= 0 {
            var bytes = [UInt8](repeating: 0, count: 256)
            let count = read(descriptor, &bytes, bytes.count)
            close(descriptor)
            if count > 0 { stored = String(bytes: bytes[0 ..< count], encoding: .utf8) }
        }
        guard stored != build else { return }
        unlink(file.path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(build.utf8).write(to: marker, options: .atomic)
    }

    func contains(_ descriptor: Int32, format: String) -> Bool {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return false }
        return quarantine.contains(size: info.st_size, format: format) { Self.digest(descriptor, size: info.st_size) }
    }

    mutating func record(_ descriptor: Int32, format: String) {
        var info = stat()
        guard fstat(descriptor, &info) == 0, let digest = Self.digest(descriptor, size: info.st_size) else { return }
        quarantine.record(size: info.st_size, format: format, digest: digest)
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
        guard ModelPreviewFileDescriptor.acceptable(descriptor, maximumSize: ModelPreviewLimits.standard.maxFileSize) else { return nil }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var buffer = [UInt8](repeating: 0, count: 65536)
        var offset: Int64 = 0
        while offset < size {
            let length = min(buffer.count, Int(size - offset))
            let count = pread(descriptor, &buffer, length, off_t(offset))
            guard count > 0, count <= length else { return nil }
            _ = CC_SHA256_Update(&context, buffer, CC_LONG(count))
            offset += Int64(count)
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return Data(digest)
    }
}

public enum ModelPreviewFileDescriptor {
    public static func acceptable(_ descriptor: Int32, maximumSize: Int64) -> Bool {
        let flags = fcntl(descriptor, F_GETFL)
        var info = stat()
        return flags >= 0 && flags & O_ACCMODE == O_RDONLY
            && fstat(descriptor, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            && info.st_size > 0 && info.st_size <= maximumSize
    }
}
