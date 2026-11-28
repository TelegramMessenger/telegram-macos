import Foundation

public struct HarnessIncident: Codable, Identifiable, Equatable {
    public let id: UUID
    public let date: Date
    public let title: String
    public var detail: String
    public var count: Int
    public var resolved: Date?
    public var lasting: Bool?
}

public final class HarnessIncidents {
    public static let maxKept = 20
    static let coalesceWindow: TimeInterval = 600

    private let lock = NSLock()
    private let url: URL?
    private var items: [HarnessIncident] = []
    public var onChange: (() -> Void)?

    public init(url: URL?, journal: Journal? = nil) {
        self.url = url
        items = StateFile.load([HarnessIncident].self, from: url, dates: true, journal: journal) ?? []
    }

    public var all: [HarnessIncident] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public var needsAttention: Bool {
        return all.contains { $0.resolved == nil }
    }

    public func report(_ title: String, _ detail: String, lasting: Bool = false, now: Date = Date()) {
        lock.lock()
        if let index = items.firstIndex(where: { $0.title == title && $0.resolved == nil && now.timeIntervalSince($0.date) < HarnessIncidents.coalesceWindow }) {
            items[index].detail = detail
            items[index].count += 1
        } else {
            items.insert(HarnessIncident(id: UUID(), date: now, title: title, detail: detail, count: 1, resolved: nil, lasting: lasting ? true : nil), at: 0)
            items = Array(items.prefix(HarnessIncidents.maxKept))
        }
        saveLocked()
        lock.unlock()
        onChange?()
    }

    public func resolveOpen(now: Date = Date()) {
        lock.lock()
        let open = items.indices.filter { items[$0].resolved == nil && items[$0].lasting != true }
        open.forEach { items[$0].resolved = now }
        if !open.isEmpty {
            saveLocked()
        }
        lock.unlock()
        if !open.isEmpty {
            onChange?()
        }
    }

    public func dismiss(id: UUID? = nil) {
        lock.lock()
        if let id {
            items.removeAll { $0.id == id }
        } else {
            items.removeAll()
        }
        saveLocked()
        lock.unlock()
        onChange?()
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(items).write(to: url, options: .atomic)
    }
}
