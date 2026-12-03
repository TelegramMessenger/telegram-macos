import Foundation

public struct LocalAgentTaskDetail: Equatable {
    public struct Entry: Equatable {
        public enum Kind: String {
            case text
            case tool
            case status
        }

        public let kind: Kind
        public let emoji: String
        public let title: String
        public let text: String
        public let started: Date
        public let ended: Date?

        public var seconds: Int? {
            return ended.map { max(0, Int($0.timeIntervalSince(started))) }
        }

        init?(_ object: [String: Any]) {
            guard let kind = (object["kind"] as? String).flatMap(Kind.init), let started = (object["started"] as? NSNumber)?.doubleValue else {
                return nil
            }
            let text = (object["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.kind = kind
            self.started = Date(timeIntervalSince1970: started)
            self.ended = (object["ended"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            switch kind {
            case .tool:
                let tool = object["tool"] as? String ?? ""
                let (emoji, title) = AIAssistantActivity.describe(tool: tool)
                self.emoji = (object["emoji"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? emoji
                self.title = title
                self.text = text == tool || text.lowercased() == title.lowercased() ? "" : text
            case .status:
                self.emoji = "ℹ️"
                self.title = text
                self.text = ""
            case .text:
                self.emoji = ""
                self.title = ""
                self.text = text
            }
        }
    }

    public let task: LocalAgentTask
    public let prompt: String
    public let started: Date
    public let ended: Date?
    public let attempts: Int
    public let transcript: [Entry]

    public init?(_ object: [String: Any]) {
        guard let task = LocalAgentTask(object) else {
            return nil
        }
        self.task = task
        self.prompt = object["prompt"] as? String ?? ""
        self.started = (object["started"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date(timeIntervalSinceNow: -Double(task.seconds))
        self.ended = (object["ended"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        self.attempts = (object["attempts"] as? NSNumber)?.intValue ?? 1
        self.transcript = (object["transcript"] as? [[String: Any]] ?? []).compactMap(Entry.init)
    }

    public var steps: Int {
        return transcript.filter { $0.kind == .tool }.count
    }
}
