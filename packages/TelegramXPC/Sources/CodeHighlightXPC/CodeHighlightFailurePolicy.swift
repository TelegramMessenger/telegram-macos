import CodeHighlightCore
import Foundation
import PlatformServices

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
        guard let file = Platform.current.regularFiles.readFile(poisonFile.path, range: HighlightRecovery.readRange) else { return }
        if recovery.restore(bytes: file.bytes, length: file.length) { compact() }
    }

    static func resetForBuild(_ file: URL, build: String) {
        guard !build.isEmpty else { return }
        let marker = file.appendingPathExtension("build")
        let files = Platform.current.regularFiles
        let stored = files.readFile(marker, maximumBytes: 256).flatMap { String(bytes: $0.bytes, encoding: .utf8) }
        guard stored != build else { return }
        files.removeFile(file.path)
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
        guard let count = Platform.current.regularFiles.append(Array(data), to: poisonFile.path) else { return }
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
