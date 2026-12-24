import MediaDecodeValidation
import Foundation
import PlatformServices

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
        let bytes = poisonFile.flatMap { Platform.current.regularFiles.readFile($0, maximumBytes: MediaCrashJournal.maximumBytes)?.bytes }
        journal = MediaCrashJournal(data: Data(bytes ?? []), maximumCount: maximumCount)
    }

    func contains(_ key: String) -> Bool { journal.contains(key) }

    func contains(fingerprint: String) -> Bool { journal.contains(fingerprint: fingerprint) }

    func contains(fingerprint: String, digest: String) -> Bool { journal.contains(fingerprint: fingerprint, digest: digest) }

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
