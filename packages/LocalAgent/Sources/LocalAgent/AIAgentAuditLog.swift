import Foundation

public struct AIAgentAuditEntry: Codable, Equatable {
    public enum Outcome: String, Codable {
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

    public init(date: Date = Date(), action: String, chat: String?, detail: String?, chatKey: String?, agent: Int?, source: String, outcome: Outcome, error: String?) {
        self.date = date
        self.action = action
        self.chat = nil
        self.detail = nil
        self.chatKey = chatKey
        self.agent = agent
        self.source = source
        self.outcome = outcome
        self.error = outcome == .done ? nil : outcome.rawValue
    }

    public init(action: String, params: [String: Any], result: Result<Any, LocalAgentActionError>, chatKey: String?, agent: Int?, source: String) {
        let outcome: Outcome
        var error: String?
        switch result {
        case .success:
            outcome = .done
        case let .failure(failure):
            switch failure {
            case .declined, .unanswered:
                outcome = .declined
            case .notAllowed, .blocked, .disabled, .passcodeLocked:
                outcome = .blocked
            default:
                outcome = .failed
            }
            error = outcome.rawValue
        }
        self.init(action: action, chat: nil, detail: nil, chatKey: chatKey, agent: agent, source: source, outcome: outcome, error: error)
    }

    fileprivate var sanitized: AIAgentAuditEntry {
        return AIAgentAuditEntry(date: date, action: action, chat: nil, detail: nil, chatKey: chatKey, agent: agent, source: source, outcome: outcome, error: nil)
    }

}

public final class AIAgentAuditLog {
    public static let fileName = "telegram-actions.log"
    public static let shared = AIAgentAuditLog()
    public static let limit = 5000
    public static let trimSize = 2 * 1024 * 1024

    private let lock = NSLock()
    private let url: URL
    private let trimSize: Int
    private let keep: Int

    public init(url: URL = LocalAgentPermissions.defaultURL.deletingLastPathComponent().appendingPathComponent(AIAgentAuditLog.fileName), trimSize: Int = AIAgentAuditLog.trimSize, keep: Int = AIAgentAuditLog.limit) {
        self.url = url
        self.trimSize = trimSize
        self.keep = keep
        lock.lock()
        _ = sanitizeLocked()
        lock.unlock()
    }

    public var all: [AIAgentAuditEntry] {
        lock.lock()
        defer { lock.unlock() }
        guard sanitizeLocked() else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            try? decoder.decode(AIAgentAuditEntry.self, from: Data(line.utf8))
        }
    }

    public func append(_ entry: AIAgentAuditEntry) {
        guard let data = try? JSONEncoder.audit.encode(entry.sanitized) else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        guard sanitizeLocked() else { return }
        appendLocked(data + Data("\n".utf8))
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > trimSize {
            trimLocked()
        }
    }

    private func sanitizeLocked() -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            let data = try Data(contentsOf: url)
            var sanitized = Data()
            let allowed: Set<String> = ["date", "action", "chatKey", "agent", "source", "outcome"]
            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
                let metadata = object.filter { allowed.contains($0.key) }
                sanitized.append(try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys]))
                sanitized.append(UInt8(ascii: "\n"))
            }
            if sanitized != data {
                try sanitized.write(to: url, options: .atomic)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }

    private func appendLocked(_ data: Data) {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else {
            return
        }
        handle.seekToEndOfFile()
        handle.write(data)
        handle.closeFile()
    }

    private func stamp() -> [AnyHashable]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return [attributes[.systemFileNumber] as? Int ?? -1, attributes[.size] as? Int ?? -1]
    }

    private func trimLocked() {
        let before = stamp()
        guard let data = try? Data(contentsOf: url) else {
            return
        }
        var kept: [Data.SubSequence] = []
        var bytes = 0
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            if !kept.isEmpty, kept.count >= keep || bytes + line.count + 1 > trimSize / 2 {
                break
            }
            kept.append(line)
            bytes += line.count + 1
        }
        let trimmed = kept.reversed().reduce(into: Data()) { $0.append(contentsOf: $1); $0.append(UInt8(ascii: "\n")) }
        guard trimmed.count < data.count, before != nil, before == stamp() else {
            return
        }
        try? trimmed.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

private extension JSONEncoder {
    static let audit: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        if #available(macOS 10.15, *) {
            encoder.outputFormatting.insert(.withoutEscapingSlashes)
        }
        return encoder
    }()
}
