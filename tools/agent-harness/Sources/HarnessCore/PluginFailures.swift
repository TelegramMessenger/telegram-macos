import Foundation

public struct PluginFailures {
    public struct Entry: Codable, Equatable {
        public var count: Int
        public var last: Date
    }

    public static let giveUpAfter = 3
    public static let retryAfter: [TimeInterval] = [3600, 6 * 3600]

    private(set) var entries: [String: Entry] = [:]
    private let url: URL?

    public init(url: URL?) {
        self.url = url
        entries = StateFile.load([String: Entry].self, from: url, dates: true) ?? [:]
    }

    public func skips(_ signature: String, now: Date = Date()) -> Bool {
        guard let entry = entries[signature] else {
            return false
        }
        if entry.count >= PluginFailures.giveUpAfter {
            return true
        }
        let wait = PluginFailures.retryAfter[min(entry.count, PluginFailures.retryAfter.count) - 1]
        return now.timeIntervalSince(entry.last) < wait
    }

    public mutating func record(_ signature: String, now: Date = Date()) {
        let count = (entries[signature]?.count ?? 0) + 1
        entries[signature] = Entry(count: count, last: now)
        save()
    }

    public mutating func clear() {
        entries.removeAll()
        save()
    }

    private func save() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(entries).write(to: url, options: .atomic)
    }
}

public struct PendingDiskPlugins {
    public static let attempts = 3

    private(set) var entries: [String: Int] = [:]
    private let url: URL?

    public init(url: URL?) {
        self.url = url
        entries = StateFile.load([String: Int].self, from: url) ?? [:]
    }

    public var due: [String] {
        entries.filter { $0.value < PendingDiskPlugins.attempts }.keys.sorted()
    }

    public mutating func recordFailure(_ ids: [String]) {
        for id in ids {
            entries[id, default: 0] += 1
        }
        save()
    }

    public mutating func installed(_ ids: [String]) {
        for id in ids {
            entries.removeValue(forKey: id)
        }
        save()
    }

    public mutating func clear() {
        guard !entries.isEmpty else { return }
        entries.removeAll()
        save()
    }

    private func save() {
        guard let url else { return }
        try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}
