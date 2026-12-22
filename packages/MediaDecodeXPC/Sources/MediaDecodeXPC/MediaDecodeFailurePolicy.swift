import MediaDecodeValidation
import Foundation
import Darwin

struct MediaDecodeFailurePolicy {
    private let poisonFile: URL?
    private var journal: MediaCrashJournal

    static var defaultPoisonFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram")
            .appendingPathComponent("MediaDecode/poison-v1.txt")
    }

    init(poisonFile: URL? = nil, maximumCount: Int = 4096) {
        self.poisonFile = poisonFile
        journal = MediaCrashJournal(maximumCount: maximumCount)
        guard let poisonFile else { return }
        let descriptor = Darwin.open(poisonFile.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0, info.st_size <= MediaCrashJournal.maximumBytes else { return }
        var data = [UInt8](repeating: 0, count: Int(info.st_size))
        let count = Darwin.read(descriptor, &data, data.count)
        guard count == data.count else { return }
        journal = MediaCrashJournal(data: Data(data), maximumCount: maximumCount)
    }

    func contains(_ key: String) -> Bool { journal.contains(key) }

    func contains(fingerprint: String) -> Bool { journal.contains(fingerprint: fingerprint) }

    func contains(fingerprint: String, digest: String) -> Bool {
        journal.contains(fingerprint: fingerprint, digest: digest)
    }

    mutating func record(key: String, marker: UInt32) {
        if journal.record(key: key, marker: marker) { persist() }
    }

    mutating func record(fingerprint: String, digest: String) {
        if journal.record(fingerprint: fingerprint, digest: digest) { persist() }
    }

    private func persist() {
        guard let poisonFile else { return }
        do {
            try FileManager.default.createDirectory(at: poisonFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try journal.data.write(to: poisonFile, options: .atomic)
        } catch {}
    }
}
