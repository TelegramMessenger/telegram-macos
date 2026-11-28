import Foundation
import Darwin

struct MediaDecodeFailurePolicy {
    private let poisonFile: URL?
    private let maximumCount: Int
    private var keys = Set<String>()
    private var order: [String] = []
    private static let header = "media-decode-thread-crash-v2"

    static var defaultPoisonFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram")
            .appendingPathComponent("MediaDecode/poison-v1.txt")
    }

    init(poisonFile: URL? = nil, maximumCount: Int = 4096) {
        self.poisonFile = poisonFile
        self.maximumCount = max(1, min(4096, maximumCount))
        guard let poisonFile else { return }
        let descriptor = Darwin.open(poisonFile.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0, info.st_size <= 4096 * 130 + 64 else { return }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
        guard count == data.count, let text = String(data: data, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n")
        guard let header = lines.first, header == Self.header else { return }
        for key in lines.dropFirst().suffix(self.maximumCount) {
            insert(String(key))
        }
    }

    func contains(_ key: String) -> Bool { keys.contains(key) }

    func contains(fingerprint: String) -> Bool {
        order.contains { $0.hasPrefix(fingerprint + ":") }
    }

    func contains(fingerprint: String, digest: String) -> Bool {
        keys.contains(fingerprint + ":" + digest)
    }

    private static func validHash(_ key: Substring) -> Bool {
        key.utf8.count == 64 && key.utf8.allSatisfy({ (48 ... 57).contains($0) || (97 ... 102).contains($0) })
    }

    private mutating func insert(_ key: String) {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard (1 ... 2).contains(parts.count), parts.allSatisfy(Self.validHash), keys.insert(key).inserted else { return }
        order.append(key)
        while order.count > maximumCount { keys.remove(order.removeFirst()) }
    }

    mutating func record(key: String, marker: UInt32) {
        guard marker == 2 || marker == 3, !keys.contains(key) else { return }
        insert(key)
        persist(key)
    }

    mutating func record(fingerprint: String, digest: String) {
        let key = fingerprint + ":" + digest
        insert(key)
        persist(key)
    }

    private func persist(_ key: String) {
        guard keys.contains(key), let poisonFile else { return }
        do {
            try FileManager.default.createDirectory(at: poisonFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((Self.header + "\n" + order.joined(separator: "\n") + "\n").utf8).write(to: poisonFile, options: .atomic)
        } catch {}
    }
}
