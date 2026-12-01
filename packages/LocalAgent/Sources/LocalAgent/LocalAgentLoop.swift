import Foundation
import Localization

public struct LocalAgentLoop: Equatable {
    public let id: Int
    public let title: String
    public let paceText: String
    public let selfPaced: Bool
    public let next: Int32
    public let runs: Int
    public let quiet: Int
    public let running: Bool
    public let reason: String?

    public init(id: Int, title: String, paceText: String, selfPaced: Bool, next: Int32, runs: Int, quiet: Int, running: Bool, reason: String?) {
        self.id = id
        self.title = title
        self.paceText = paceText
        self.selfPaced = selfPaced
        self.next = next
        self.runs = runs
        self.quiet = quiet
        self.running = running
        self.reason = reason
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue else {
            return nil
        }
        self.init(id: id, title: object["title"] as? String ?? "", paceText: object["pace_text"] as? String ?? "", selfPaced: object["pace"] as? String == "self_paced", next: (object["next"] as? NSNumber)?.int32Value ?? 0, runs: (object["runs"] as? NSNumber)?.intValue ?? 0, quiet: (object["quiet"] as? NSNumber)?.intValue ?? 0, running: object["running"] as? Bool ?? false, reason: (object["reason"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    public var cardData: [String: Any] {
        var data: [String: Any] = ["id": id, "title": title, "pace": paceText, "next": Int(next), "runs": runs, "quiet": quiet, "running": running, "ended": false]
        data["reason"] = reason
        return data
    }

    public static func endedData(_ previous: [String: Any]?, id: Int) -> [String: Any] {
        var data = previous ?? ["id": id]
        data["ended"] = true
        data["running"] = false
        return data
    }

    public static func pinnedTitle(_ data: [String: Any]) -> String {
        let pace = data["pace"] as? String ?? ""
        let title = data["title"] as? String ?? ""
        return ["🔁 " + (pace.isEmpty ? strings().localAgentLoopLoop : pace), title].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
