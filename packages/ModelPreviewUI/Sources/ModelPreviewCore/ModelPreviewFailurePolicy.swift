import Foundation
import CommonCrypto
import Darwin

struct ModelPreviewFailurePolicy {
    static let maximumRecords = 256
    private struct Record: Codable, Equatable {
        let size: Int64
        let format: String
        let digest: Data
    }
    private let file: URL?
    private var records: [Record] = []
    private var failures: [TimeInterval] = []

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
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= 65536 else { return }
        var bytes = Data(count: Int(info.st_size))
        let count = bytes.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        guard count == bytes.count, let decoded = try? JSONDecoder().decode([Record].self, from: bytes) else { return }
        records = Array(decoded.filter { $0.digest.count == Int(CC_SHA256_DIGEST_LENGTH) && $0.size > 0 && $0.size <= ModelPreviewLimits.standard.maxFileSize && ModelPreviewFormat.supportedExtensions.contains($0.format) }.suffix(Self.maximumRecords))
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
        guard fstat(descriptor, &info) == 0, records.contains(where: { $0.size == info.st_size && $0.format == format }),
              let digest = Self.digest(descriptor, size: info.st_size) else { return false }
        return records.contains(Record(size: info.st_size, format: format, digest: digest))
    }

    mutating func record(_ descriptor: Int32, format: String) {
        var info = stat()
        guard fstat(descriptor, &info) == 0, let digest = Self.digest(descriptor, size: info.st_size) else { return }
        let record = Record(size: info.st_size, format: format, digest: digest)
        records.removeAll { $0 == record }
        records.append(record)
        records = Array(records.suffix(Self.maximumRecords))
        guard let file, let bytes = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? bytes.write(to: file, options: .atomic)
    }

    mutating func recordFailure(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        failures = Array((failures.filter { now - $0 < 60 } + [now]).suffix(8))
    }

    func allowsConnection(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        return failures.filter { now - $0 < 60 }.count < 8
    }

    private static func digest(_ descriptor: Int32, size: Int64) -> Data? {
        guard ModelPreviewFileDescriptor.acceptable(descriptor, maximumSize: ModelPreviewLimits.standard.maxFileSize) else { return nil }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var buffer = [UInt8](repeating: 0, count: 65536)
        var offset: Int64 = 0
        while offset < size {
            let length = min(buffer.count, Int(size - offset))
            let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, length, off_t(offset)) }
            guard count > 0 else { return nil }
            buffer.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG(count)) }
            offset += Int64(count)
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return Data(digest)
    }
}
