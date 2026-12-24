import Foundation

public enum AIAssistantWidgetData {
    public static let maxBytes = 1000

    public static func sortedJSON(_ object: [String: Any], fallback: String = "") -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? fallback
    }

    public static func fit(trimming text: String, _ make: (String) -> [String: Any]) -> String {
        func json(_ text: String) -> Data? {
            try? JSONSerialization.data(withJSONObject: make(text))
        }
        guard var data = json(text) else {
            return "{}"
        }
        if data.count > maxBytes, !text.isEmpty {
            var kept = -1
            var cut = text.count
            data = json("") ?? Data("{}".utf8)
            while cut - kept > 1 {
                let middle = (kept + cut) / 2
                if let shorter = json(text.prefix(middle) + "…"), shorter.count <= maxBytes {
                    kept = middle
                    data = shorter
                } else {
                    cut = middle
                }
            }
        }
        return String(decoding: data, as: UTF8.self)
    }
}
