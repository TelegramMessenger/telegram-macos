import Foundation

public struct TelegramBotSuspicious: Equatable {
    public let sender: String
    public let kind: String
    public let preview: String?

    public init(sender: String, kind: String, preview: String?) {
        self.sender = sender
        self.kind = kind
        self.preview = preview
    }

    public static func describe(_ user: TelegramBotUser) -> String {
        let name = [user.firstName, user.lastName ?? ""].joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let handle = user.username.map { "@" + $0 }
        let shown = [name.isEmpty ? nil : name, handle].compactMap { $0 }.joined(separator: " ")
        return shown.isEmpty ? "id \(user.id)" : "\(shown) · id \(user.id)"
    }

    public static func preview(_ message: [String: Any]) -> String? {
        let text = ((message["text"] as? String) ?? (message["caption"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty {
            let flat = text.replacingOccurrences(of: "\n", with: " ")
            return flat.count > TelegramBotSecurityLog.previewLimit ? String(flat.prefix(TelegramBotSecurityLog.previewLimit)) + "…" : flat
        }
        for (key, label) in [("photo", "a photo"), ("video", "a video"), ("document", "a file"), ("voice", "a voice message"), ("audio", "audio"), ("sticker", "a sticker"), ("animation", "a GIF"), ("video_note", "a video message"), ("contact", "a contact"), ("location", "a location"), ("poll", "a poll")] where message[key] != nil {
            return label
        }
        return nil
    }

    public init?(update: [String: Any], kind: String) {
        guard let message = update["message"] as? [String: Any], let user = TelegramBotUser(json: message["from"]) else {
            return nil
        }
        self.init(sender: TelegramBotSuspicious.describe(user), kind: kind, preview: TelegramBotSuspicious.preview(message))
    }
}

public struct TelegramBotSecurityThrottle {
    public static let perWindow = 5
    private var seen: [Int64: (start: Date, count: Int)] = [:]

    public init() {}

    public enum Verdict: Equatable {
        case record
        case recordLast
        case skip
    }

    public mutating func verdict(_ user: Int64, now: Date) -> Verdict {
        if let current = seen[user], now.timeIntervalSince(current.start) < TelegramBotRefusals.interval {
            seen[user] = (current.start, current.count + 1)
            if current.count + 1 < TelegramBotSecurityThrottle.perWindow {
                return .record
            }
            return current.count + 1 == TelegramBotSecurityThrottle.perWindow ? .recordLast : .skip
        }
        if seen.count >= TelegramBotRefusals.capacity {
            seen = seen.filter { now.timeIntervalSince($0.value.start) < TelegramBotRefusals.interval }
        }
        seen[user] = (now, 1)
        return .record
    }
}

public enum TelegramBotSecurityLog {
    public static let fileName = "telegram-bot-security.log"
    public static let action = "bot_ignored"
    public static let previewLimit = 300
    public static let maxBytes = 512 * 1024

    public static func url(root: URL) -> URL {
        return root.appendingPathComponent(fileName)
    }

    public static func line(_ entry: TelegramBotSuspicious, date: Date, last: Bool) -> Data? {
        let formatter = ISO8601DateFormatter()
        var detail = entry.kind
        if let preview = entry.preview {
            detail += ": " + preview
        }
        if last {
            detail += " (" + CoreL10n.tr("telegramBotSecurity.more", CoreL10n.argument(Int(TelegramBotRefusals.interval / 60))) + ")"
        }
        let object: [String: Any] = ["date": formatter.string(from: date), "action": action, "chat": entry.sender, "detail": detail, "source": "bot", "outcome": "blocked"]
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    public static func append(_ entry: TelegramBotSuspicious, date: Date, last: Bool = false, to url: URL) {
        guard let data = line(entry, date: date, last: last) else {
            return
        }
        let manager = FileManager.default
        if let size = (try? manager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue, size + data.count > maxBytes, let existing = try? Data(contentsOf: url) {
            let keep = existing.suffix(maxBytes / 2)
            let start = keep.firstIndex(of: UInt8(ascii: "\n")).map { keep.index(after: $0) } ?? keep.startIndex
            try? Data(keep[start...]).write(to: url, options: .atomic)
        }
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else {
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}
