import Foundation

public struct TelegramActivityEntry: Decodable, Equatable, Sendable {
    public enum Outcome: String, Sendable {
        case done
        case declined
        case blocked
        case failed
    }

    public let date: Date
    public let action: String
    public let chat: String?
    public let detail: String?
    public let chatKey: String?
    public let agent: Int?
    public let source: String
    public let outcome: Outcome
    public let error: String?

    public init(date: Date, action: String, chat: String? = nil, detail: String? = nil, chatKey: String? = nil, agent: Int? = nil, source: String = "agent", outcome: Outcome = .done, error: String? = nil) {
        self.date = date
        self.action = action
        self.chat = chat
        self.detail = detail
        self.chatKey = chatKey
        self.agent = agent
        self.source = source
        self.outcome = outcome
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case date, action, chat, detail, chatKey, agent, source, outcome, error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(Date.self, forKey: .date)
        action = try container.decode(String.self, forKey: .action)
        chat = try container.decodeIfPresent(String.self, forKey: .chat)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        chatKey = try container.decodeIfPresent(String.self, forKey: .chatKey)
        agent = try container.decodeIfPresent(Int.self, forKey: .agent)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "agent"
        outcome = Outcome(rawValue: try container.decodeIfPresent(String.self, forKey: .outcome) ?? "") ?? .failed
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }
}

public struct TelegramActivitySnapshot: Equatable, Sendable {
    public let entries: [TelegramActivityEntry]
    public let total: Int

    public init(entries: [TelegramActivityEntry], total: Int) {
        self.entries = entries
        self.total = total
    }

    public static let empty = TelegramActivitySnapshot(entries: [], total: 0)
}

public enum TelegramActivityLog {
    public static let fileName = "telegram-actions.log"
    public static let shown = 500

    public static func url(root: URL) -> URL {
        return root.appendingPathComponent(fileName)
    }

    public static func parse(_ data: Data, limit: Int = shown) -> TelegramActivitySnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var entries: [TelegramActivityEntry] = []
        var total = 0
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let entry = try? decoder.decode(TelegramActivityEntry.self, from: Data(line)) else {
                continue
            }
            total += 1
            if entries.count < limit {
                entries.append(entry)
            }
        }
        return TelegramActivitySnapshot(entries: entries, total: total)
    }

    public static func read(_ url: URL, limit: Int = shown) -> TelegramActivitySnapshot {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .empty
        }
        return parse(data, limit: limit)
    }

    public static func read(_ urls: [URL], limit: Int = shown) -> TelegramActivitySnapshot {
        let snapshots = urls.map { read($0, limit: limit) }.filter { $0.total > 0 }
        guard snapshots.count > 1 else {
            return snapshots.first ?? .empty
        }
        let entries = snapshots.flatMap(\.entries).enumerated().sorted { lhs, rhs in
            lhs.element.date == rhs.element.date ? lhs.offset < rhs.offset : lhs.element.date > rhs.element.date
        }.prefix(limit).map(\.element)
        return TelegramActivitySnapshot(entries: Array(entries), total: snapshots.reduce(0) { $0 + $1.total })
    }

    public static func clear(_ urls: [URL]) throws {
        for url in urls {
            try clear(url)
        }
    }

    public static func export(_ urls: [URL], to destination: URL) throws {
        var data = Data()
        for url in urls {
            guard let part = try? Data(contentsOf: url), !part.isEmpty else {
                continue
            }
            data.append(part)
            if part.last != UInt8(ascii: "\n") {
                data.append(UInt8(ascii: "\n"))
            }
        }
        try data.write(to: destination, options: .atomic)
    }

    public static func clear(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        try Data().write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func export(_ url: URL, to destination: URL) throws {
        let data = (try? Data(contentsOf: url)) ?? Data()
        try data.write(to: destination, options: .atomic)
    }

    public static func days(_ entries: [TelegramActivityEntry], calendar: Calendar = .current) -> [(day: Date, entries: [TelegramActivityEntry])] {
        var result: [(day: Date, entries: [TelegramActivityEntry])] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            if result.last?.day == day {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append((day, [entry]))
            }
        }
        return result
    }
}
