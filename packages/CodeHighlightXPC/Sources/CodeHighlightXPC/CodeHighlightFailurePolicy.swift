import Foundation
import Darwin

struct CodeHighlightFailurePolicy {
    static let maximumFailures = 4096
    private let poisonFile: URL?
    private var poisoned = Set<String>()
    private var poisonOrder: [String] = []
    private var storedRecords = 0
    private var transient: [String: (attempts: Int, until: TimeInterval, accessed: TimeInterval)] = [:]
    private var languages: [String: (failures: [TimeInterval], until: TimeInterval)] = [:]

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
        let alignedLength = length - length % 32
        let start = alignedLength > UInt64(Self.maximumFailures * 64) ? alignedLength - UInt64(Self.maximumFailures * 64) : 0
        var bytes = Data(count: Int(alignedLength - start))
        let count = bytes.withUnsafeMutableBytes { pread(file, $0.baseAddress, $0.count, off_t(start)) }
        guard count >= 0 else { return }
        bytes.removeSubrange(count ..< bytes.count)
        for offset in stride(from: 0, to: bytes.count - bytes.count % 32, by: 32) {
            let key = bytes[offset ..< offset + 32].map { String(format: "%02x", $0) }.joined()
            if poisoned.insert(key).inserted {
                poisonOrder.append(key)
                evictOldest()
            }
        }
        storedRecords = Int(min(length / 32, UInt64(Self.maximumFailures * 2)))
        if length % 32 != 0 || length > UInt64(Self.maximumFailures * 64) { compact() }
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
        poisoned.contains(key) || (languages[language]?.until ?? 0) > now || (transient[key]?.until ?? 0) > now
    }

    mutating func record(key: String, language: String, now: TimeInterval) {
        guard poisoned.insert(key).inserted else { return }
        poisonOrder.append(key)
        evictOldest()
        persist(key)
        transient.removeValue(forKey: key)
        var failures = languages[language]?.failures.filter { now - $0 < 600 } ?? []
        failures.append(now)
        languages[language] = (Array(failures.suffix(3)), failures.count >= 3 ? now + 300 : 0)
    }

    mutating func recordTransient(key: String, now: TimeInterval) {
        transient = transient.filter { now - $0.value.accessed < 300 }
        let attempts = min((transient[key]?.attempts ?? 0) + 1, 8)
        transient[key] = (attempts, now + min(30, 0.25 * pow(2, Double(attempts - 1))), now)
        if transient.count > Self.maximumFailures, let oldest = transient.min(by: { $0.value.accessed < $1.value.accessed })?.key {
            transient.removeValue(forKey: oldest)
        }
    }

    mutating func succeeded(key: String) {
        transient.removeValue(forKey: key)
    }

    private mutating func evictOldest() {
        while poisonOrder.count > Self.maximumFailures {
            poisoned.remove(poisonOrder.removeFirst())
        }
    }

    private static func bytes(_ key: String) -> Data? {
        guard key.utf8.count == 64 else { return nil }
        var result = Data(capacity: 32)
        var position = key.startIndex
        for _ in 0 ..< 32 {
            let end = key.index(position, offsetBy: 2)
            guard let byte = UInt8(key[position ..< end], radix: 16) else { return nil }
            result.append(byte)
            position = end
        }
        return result
    }

    private mutating func persist(_ key: String) {
        guard let poisonFile, let data = Self.bytes(key) else { return }
        if storedRecords >= Self.maximumFailures * 2 || !FileManager.default.fileExists(atPath: poisonFile.path) {
            compact()
            return
        }
        let file = open(poisonFile.path, O_WRONLY | O_APPEND | O_NOFOLLOW)
        guard file >= 0 else { return }
        let count = data.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
        close(file)
        if count == data.count { storedRecords += 1 } else { compact() }
    }

    private mutating func compact() {
        guard let poisonFile else { return }
        var data = Data(capacity: poisonOrder.count * 32)
        for key in poisonOrder {
            if let bytes = Self.bytes(key) { data.append(bytes) }
        }
        do {
            try FileManager.default.createDirectory(at: poisonFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: poisonFile, options: .atomic)
            storedRecords = data.count / 32
        } catch {}
    }
}
