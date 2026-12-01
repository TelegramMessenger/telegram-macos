import CryptoKit
import Foundation

public final class SentFiles {
    public struct Entry: Equatable {
        public let target: String?
        public let note: String
        public let at: Date
    }

    public static let window: TimeInterval = 600

    private let lock = NSLock()
    private var entries: [String: [Entry]] = [:]

    public init() {}

    public static func digest(_ data: Data) -> String {
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func earlier(chat: String, digest: String, target: String?, now: Date = Date()) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[SentFiles.key(chat, digest)]?.last { entry in
            now.timeIntervalSince(entry.at) < SentFiles.window && (target == nil || entry.target == target)
        }
    }

    public func note(chat: String, digest: String, target: String?, text: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        entries = entries.compactMapValues { list in
            let kept = list.filter { now.timeIntervalSince($0.at) < SentFiles.window }
            return kept.isEmpty ? nil : kept
        }
        entries[SentFiles.key(chat, digest), default: []].append(Entry(target: target, note: text, at: now))
    }

    static func key(_ chat: String, _ digest: String) -> String {
        return chat + "|" + digest
    }

    static let inChat = "This file is already in the user's chat: it was sent there as an attachment a moment ago. Nothing was sent again; don't send it another way, just mention it's in the chat."

    static func telegramNote(_ body: Data) -> String {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let title = (object["chat"] as? [String: Any])?["title"] as? String
        let place = title.map { "“\($0)”" } ?? "that chat"
        if object["awaiting_user"] as? Bool == true {
            return "This file is already in the user's chat as a draft for \(place) with Send and Forward buttons, waiting for them to press Send. Nothing was sent again; don't send it another way, just tell them it's waiting for their Send."
        }
        return "This file was already sent to \(place) a moment ago, and its card is in the user's chat. Nothing was sent again; don't send it another way."
    }
}
