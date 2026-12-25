import Foundation

public enum AIAssistantLiveWidget {
    public static let stopRequest = "live:stop"

    public static func isLive(_ html: String) -> Bool {
        return html.contains("<div id=\"live\" class=\"live\">")
    }

    public static func key(_ data: String) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]
        return object?["key"] as? String
    }

    public struct Card {
        public let key: String
        public let title: String
        public let started: Date
        public var speaking: String?
        public var speakers = 0
        public var lines = 0
        public var error: String?
        public var ended: Date?

        public init(key: String, title: String, started: Date) {
            self.key = key
            self.title = title
            self.started = started
        }

        public var data: String {
            var object: [String: Any] = ["key": key, "state": ended == nil ? "live" : "ended", "title": title, "started": Int(started.timeIntervalSince1970), "speakers": speakers, "lines": lines]
            if let ended {
                object["ended"] = Int(ended.timeIntervalSince1970)
            } else {
                object["speaking"] = speaking
                object["error"] = error
            }
            return AIAssistantWidgetData.sortedJSON(object, fallback: "{}")
        }
    }
}
