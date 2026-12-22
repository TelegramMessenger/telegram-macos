import Foundation

package struct HighlightRecovery {
    package static let maximumFailures = 4096
    package static let maximumBytes = maximumFailures * 64
    private var poisoned = Set<String>()
    private var poisonOrder: [String] = []
    private var storedRecords = 0
    private var transient: [String: (attempts: Int, until: TimeInterval, accessed: TimeInterval, lost: Bool)] = [:]
    private var languages: [String: (failures: [TimeInterval], until: TimeInterval)] = [:]

    package init() {}

    package static func readRange(length: UInt64) -> Range<UInt64> {
        let end = length - length % 32
        return (end > maximumBytes ? end - UInt64(maximumBytes) : 0) ..< end
    }

    package mutating func restore(bytes: [UInt8], length: UInt64) -> Bool {
        for offset in stride(from: 0, to: bytes.count - bytes.count % 32, by: 32) {
            let key = bytes[offset ..< offset + 32].map { String(format: "%02x", $0) }.joined()
            if poisoned.insert(key).inserted {
                poisonOrder.append(key)
                evictOldest()
            }
        }
        storedRecords = Int(min(length / 32, UInt64(Self.maximumFailures * 2)))
        return length % 32 != 0 || length > Self.maximumBytes
    }

    package func contains(key: String, language: String, now: TimeInterval) -> Bool {
        poisoned.contains(key) || (languages[language]?.until ?? 0) > now || (transient[key]?.until ?? 0) > now
    }

    package mutating func record(key: String, language: String, now: TimeInterval) -> Bool {
        guard poisoned.insert(key).inserted else { return false }
        poisonOrder.append(key)
        evictOldest()
        transient.removeValue(forKey: key)
        var failures = languages[language]?.failures.filter { now - $0 < 600 } ?? []
        failures.append(now)
        languages[language] = (Array(failures.suffix(3)), failures.count >= 3 ? now + 300 : 0)
        return true
    }

    package mutating func recordTransient(key: String, now: TimeInterval) {
        transient = transient.filter { now - $0.value.accessed < 300 }
        let attempts = min((transient[key]?.attempts ?? 0) + 1, 8)
        transient[key] = (attempts, now + min(30, 0.25 * pow(2, Double(attempts - 1))), now, transient[key]?.lost ?? false)
        if transient.count > Self.maximumFailures, let oldest = transient.min(by: { $0.value.accessed < $1.value.accessed })?.key {
            transient.removeValue(forKey: oldest)
        }
    }

    package mutating func recordLoss(key: String, language: String, now: TimeInterval) -> Bool {
        if let last = transient[key], last.lost, now - last.accessed < 300 {
            return record(key: key, language: language, now: now)
        }
        recordTransient(key: key, now: now)
        transient[key]?.lost = true
        return false
    }

    package mutating func succeeded(key: String) {
        transient.removeValue(forKey: key)
    }

    private mutating func evictOldest() {
        while poisonOrder.count > Self.maximumFailures {
            poisoned.remove(poisonOrder.removeFirst())
        }
    }

    package var needsCompaction: Bool { storedRecords >= Self.maximumFailures * 2 }

    package mutating func didAppend() { storedRecords += 1 }

    package mutating func didCompact(byteCount: Int) { storedRecords = byteCount / 32 }

    package static func bytes(_ key: String) -> Data? {
        let bytes = Array(key.utf8)
        guard bytes.count == 64 else { return nil }
        var result = Data(capacity: 32)
        for i in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(String(decoding: bytes[i ..< i + 2], as: UTF8.self), radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }

    package var snapshot: Data {
        var data = Data(capacity: poisonOrder.count * 32)
        for key in poisonOrder {
            if let bytes = Self.bytes(key) { data.append(bytes) }
        }
        return data
    }
}
