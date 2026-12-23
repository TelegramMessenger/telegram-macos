import Foundation

enum AIAssistantLiveWidget {
    static let stopRequest = "live:stop"

    static func isLive(_ html: String) -> Bool {
        return html.contains("<div id=\"live\" class=\"live\">")
    }

    static func key(_ data: String) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]
        return object?["key"] as? String
    }

    struct Card {
        let key: String
        let title: String
        let started: Date
        var speaking: String?
        var speakers = 0
        var lines = 0
        var error: String?
        var ended: Date?

        var data: String {
            var object: [String: Any] = ["key": key, "state": ended == nil ? "live" : "ended", "title": title, "started": Int(started.timeIntervalSince1970), "speakers": speakers, "lines": lines]
            if let ended {
                object["ended"] = Int(ended.timeIntervalSince1970)
            } else {
                object["speaking"] = speaking
                object["error"] = error
            }
            let json = (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
            return json ?? "{}"
        }
    }
}
