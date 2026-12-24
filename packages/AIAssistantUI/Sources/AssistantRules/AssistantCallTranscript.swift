import Foundation

public enum AssistantCallTranscript {
    public typealias Part = (start: Double, speaker: String?, text: String)

    public static func text(_ parts: [Part]) -> String {
        var lines: [Part] = []
        for part in parts.sorted(by: { $0.start < $1.start }) {
            if let last = lines.last, last.speaker == part.speaker {
                lines[lines.count - 1].text += " " + part.text
            } else {
                lines.append(part)
            }
        }
        return lines.map { line in
            let seconds = Int(line.start)
            let time = String(format: "[%02d:%02d]", seconds / 60, seconds % 60)
            if let speaker = line.speaker {
                return "\(time) \(speaker): \(line.text)"
            }
            return "\(time) \(line.text)"
        }.joined(separator: "\n")
    }
}

public struct AssistantCallJournal {
    public let heading: String
    public let started: Date
    public let agent: Int
    public let agentName: String?
    public let parts: [AssistantCallTranscript.Part]

    public init(heading: String, started: Date, agent: Int, agentName: String?, parts: [AssistantCallTranscript.Part]) {
        self.heading = heading
        self.started = started
        self.agent = agent
        self.agentName = agentName
        self.parts = parts
    }

    public init?(data: Data, now: Date = Date()) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let agent = object["agent"] as? Int, let heading = object["heading"] as? String else {
            return nil
        }
        self.init(heading: heading, started: Date(timeIntervalSince1970: object["started"] as? Double ?? now.timeIntervalSince1970), agent: agent, agentName: object["agentName"] as? String, parts: (object["parts"] as? [[String: Any]] ?? []).compactMap { part in
            guard let text = part["text"] as? String else {
                return nil
            }
            return (part["start"] as? Double ?? 0, part["speaker"] as? String, text)
        })
    }

    public var data: Data? {
        var object: [String: Any] = [
            "heading": heading,
            "started": started.timeIntervalSince1970,
            "agent": agent,
            "parts": parts.map { part -> [String: Any] in
                var json: [String: Any] = ["start": part.start, "text": part.text]
                json["speaker"] = part.speaker
                return json
            },
        ]
        object["agentName"] = agentName
        return try? JSONSerialization.data(withJSONObject: object)
    }

    public var minutes: Int {
        return max(1, Int(((parts.last?.start ?? 0) / 60).rounded(.up)))
    }

    public static func fileName(_ id: UUID) -> String {
        return "call-in-progress-\(id.uuidString.lowercased()).json"
    }

    public static func interrupted(_ names: [String], live: Set<String>) -> [String] {
        return names.filter { name in
            (name == "call-in-progress.json" || (name.hasPrefix("call-in-progress-") && name.hasSuffix(".json"))) && !live.contains(name)
        }.sorted()
    }
}
