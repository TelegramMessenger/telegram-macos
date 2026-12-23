import CodeHighlightCore
import Foundation

struct CodeHighlightFailurePolicy {
    static let maximumFailures = HighlightRecovery.maximumFailures
    private let poisonFile: URL?
    private var recovery = HighlightRecovery()

    static var defaultPoisonFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("CodeHighlight", isDirectory: true)
            .appendingPathComponent("poison-v2.bin")
    }

    init(poisonFile: URL? = nil, build: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "") {
        self.poisonFile = poisonFile
        guard let poisonFile else { return }
        Self.resetForBuild(poisonFile, build: build)
        let file = open(poisonFile.path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { return }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_size >= 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return }
        let length = UInt64(info.st_size)
        let range = HighlightRecovery.readRange(length: length)
        var bytes = [UInt8](repeating: 0, count: range.count)
        let count = pread(file, &bytes, bytes.count, off_t(range.lowerBound))
        guard count >= 0 else { return }
        bytes.removeSubrange(count ..< bytes.count)
        if recovery.restore(bytes: bytes, length: length) { compact() }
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

    func contains(key: String, language: String, now: TimeInterval) -> Bool {
        recovery.contains(key: key, language: language, now: now)
    }

    mutating func record(key: String, language: String, now: TimeInterval) {
        if recovery.record(key: key, language: language, now: now) { persist(key) }
    }

    mutating func recordTransient(key: String, now: TimeInterval) {
        recovery.recordTransient(key: key, now: now)
    }

    mutating func recordLoss(key: String, language: String, now: TimeInterval) {
        if recovery.recordLoss(key: key, language: language, now: now) { persist(key) }
    }

    mutating func succeeded(key: String) {
        recovery.succeeded(key: key)
    }

    private mutating func persist(_ key: String) {
        guard let poisonFile, let data = HighlightRecovery.bytes(key) else { return }
        if recovery.needsCompaction || !FileManager.default.fileExists(atPath: poisonFile.path) {
            compact()
            return
        }
        let file = open(poisonFile.path, O_WRONLY | O_APPEND | O_NOFOLLOW)
        guard file >= 0 else { return }
        let count = write(file, Array(data), data.count)
        close(file)
        if count == data.count { recovery.didAppend() } else { compact() }
    }

    private mutating func compact() {
        guard let poisonFile else { return }
        let data = recovery.snapshot
        do {
            try FileManager.default.createDirectory(at: poisonFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: poisonFile, options: .atomic)
            recovery.didCompact(byteCount: data.count)
        } catch {}
    }
}
