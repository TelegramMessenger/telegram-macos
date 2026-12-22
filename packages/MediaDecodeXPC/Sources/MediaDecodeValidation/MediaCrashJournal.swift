import Foundation

public struct MediaCrashJournal {
    public static let maximumBytes = 4096 * 130 + 64
    private static let header = "media-decode-thread-crash-v2"
    private let maximumCount: Int
    private var keys = Set<String>()
    private var order: [String] = []
    private var fingerprintCounts: [String: Int] = [:]

    public init(data: Data = Data(), maximumCount: Int = 4096) {
        self.maximumCount = max(1, min(4096, maximumCount))
        guard data.count <= Self.maximumBytes, let text = String(data: data, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n")
        guard let header = lines.first, header == Self.header else { return }
        for key in lines.dropFirst().suffix(self.maximumCount) {
            insert(String(key))
        }
    }

    public var data: Data {
        Data((Self.header + "\n" + order.joined(separator: "\n") + "\n").utf8)
    }

    public func contains(_ key: String) -> Bool { keys.contains(key) }

    public func contains(fingerprint: String) -> Bool {
        fingerprintCounts[fingerprint] != nil
    }

    public func contains(fingerprint: String, digest: String) -> Bool {
        keys.contains(fingerprint + ":" + digest)
    }

    private static func validHash(_ key: Substring) -> Bool {
        key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private mutating func insert(_ key: String) {
        guard key.utf8.count == 64 || key.utf8.count == 129 else { return }
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy(Self.validHash), keys.insert(key).inserted else { return }
        if parts.count == 2 { fingerprintCounts[String(parts[0]), default: 0] += 1 }
        order.append(key)
        if order.count > maximumCount {
            let oldest = order.removeFirst()
            keys.remove(oldest)
            if let separator = oldest.firstIndex(of: ":") {
                let fingerprint = String(oldest[..<separator])
                fingerprintCounts[fingerprint]? -= 1
                if fingerprintCounts[fingerprint] == 0 { fingerprintCounts.removeValue(forKey: fingerprint) }
            }
        }
    }

    public mutating func record(key: String, marker: UInt32) -> Bool {
        guard marker == 2 || marker == 3, !keys.contains(key) else { return false }
        insert(key)
        return keys.contains(key)
    }

    public mutating func record(fingerprint: String, digest: String) -> Bool {
        let key = fingerprint + ":" + digest
        insert(key)
        return keys.contains(key)
    }
}
