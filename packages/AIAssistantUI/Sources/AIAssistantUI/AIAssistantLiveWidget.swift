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

    static func data(key: String, live: Bool, title: String, started: Date, speaking: String?, speakers: Int, lines: Int, error: String?) -> String {
        var object: [String: Any] = ["key": key, "state": live ? "live" : "ended", "title": title, "started": Int(started.timeIntervalSince1970), "speakers": speakers, "lines": lines]
        object["speaking"] = speaking
        object["error"] = error
        if !live {
            object["ended"] = Int(Date().timeIntervalSince1970)
        }
        let json = (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
        return json ?? "{}"
    }
}
