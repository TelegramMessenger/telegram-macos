import Foundation

public struct UsageEvent: Codable, Equatable {
    public enum Kind: String, Codable {
        case chat
        case feature
    }

    public let kind: Kind
    public let name: String
    public let type: String?
    public let date: Date

    public init(kind: Kind, name: String, type: String? = nil, date: Date) {
        self.kind = kind
        self.name = name
        self.type = type
        self.date = date
    }
}

public final class UsageLog {
    public static let keepDays = 30
    public static let maximumEvents = 20_000
    public static let maximumNameLength = 80
    public static let repeatWindow: TimeInterval = 120
    public static let digestDays = 14

    private struct Stored: Codable {
        var enabled = false
        var events: [UsageEvent] = []
    }

    private let url: URL?
    private let journal: Journal
    private let now: () -> Date
    private let calendar: Calendar
    private let lock = NSLock()
    private var stored = Stored()
    public var onChange: (() -> Void)?

    public init(url: URL?, journal: Journal, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.journal = journal
        self.calendar = calendar
        self.now = now
        if let value = StateFile.load(Stored.self, from: url, dates: true, journal: journal) {
            stored = value
        }
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stored.enabled
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return stored.events.count
    }

    public func setEnabled(_ enabled: Bool) {
        lock.lock()
        stored.enabled = enabled
        if !enabled {
            stored.events = []
        }
        saveLocked()
        lock.unlock()
        journal.log("usage", enabled ? "learning from how the user uses Telegram" : "stopped learning from app usage and deleted the usage log")
        onChange?()
    }

    public func clearEvents() {
        lock.lock()
        stored.events = []
        saveLocked()
        lock.unlock()
    }

    @discardableResult
    public func record(_ events: [UsageEvent]) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard stored.enabled else {
            return 0
        }
        let current = now()
        var added = 0
        for event in events.sorted(by: { $0.date < $1.date }) {
            let name = event.name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            guard !name.isEmpty, event.date <= current.addingTimeInterval(60), current.timeIntervalSince(event.date) < Double(UsageLog.keepDays) * 86400 else {
                continue
            }
            let clean = UsageEvent(kind: event.kind, name: String(name.prefix(UsageLog.maximumNameLength)), type: event.type.map { String($0.prefix(16)) }, date: event.date)
            if let last = stored.events.last(where: { $0.kind == clean.kind && $0.name == clean.name }), abs(clean.date.timeIntervalSince(last.date)) < UsageLog.repeatWindow {
                continue
            }
            stored.events.append(clean)
            added += 1
        }
        guard added > 0 else {
            return 0
        }
        let cutoff = current.addingTimeInterval(-Double(UsageLog.keepDays) * 86400)
        stored.events = stored.events.filter { $0.date >= cutoff }.sorted { $0.date < $1.date }.suffix(UsageLog.maximumEvents)
        saveLocked()
        return added
    }

    func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    func digest(_ events: [UsageEvent], day: String) -> String? {
        guard !events.isEmpty else {
            return nil
        }
        let weekday = calendar.component(.weekday, from: events[0].date)
        let weekdayName = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][(weekday - 1) % 7]
        var lines = ["On \(weekdayName) \(day) the user used Telegram between \(time(events[0].date)) and \(time(events[events.count - 1].date))."]
        for kind in [UsageEvent.Kind.chat, .feature] {
            var groups: [String: [UsageEvent]] = [:]
            for event in events where event.kind == kind {
                groups[event.name, default: []].append(event)
            }
            guard !groups.isEmpty else {
                continue
            }
            let ranked = groups.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }.prefix(25)
            let parts = ranked.map { name, opened -> String in
                let label = opened[0].type.map { "\(name) (\($0))" } ?? name
                let times = opened.count <= 4 ? opened.map { time($0.date) }.joined(separator: ", ") : "\(opened.count)× between \(time(opened[0].date)) and \(time(opened[opened.count - 1].date))"
                return "\(label) at \(times)"
            }
            lines.append((kind == .chat ? "Chats opened: " : "Features used: ") + parts.joined(separator: "; ") + ".")
        }
        return lines.joined(separator: "\n")
    }

    public func digests(after day: String?) -> [(day: String, digest: String)] {
        lock.lock()
        let events = stored.events
        lock.unlock()
        let today = dayKey(now())
        var byDay: [String: [UsageEvent]] = [:]
        for event in events {
            byDay[dayKey(event.date), default: []].append(event)
        }
        return byDay.keys.sorted().filter { $0 < today && (day == nil || $0 > day!) }.suffix(UsageLog.digestDays).compactMap { key in
            digest(byDay[key] ?? [], day: key).map { (key, $0) }
        }
    }

    public func recentSummary(days: Int = 7) -> String? {
        let recent = digests(after: nil).suffix(days)
        return recent.isEmpty ? nil : recent.map(\.digest).joined(separator: "\n\n")
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(stored).write(to: url, options: .atomic)
        onChange?()
    }
}
