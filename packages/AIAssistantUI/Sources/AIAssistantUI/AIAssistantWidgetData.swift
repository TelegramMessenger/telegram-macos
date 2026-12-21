import Foundation

enum AIAssistantWidgetData {
    static let maxBytes = 1000

    static func sortedJSON(_ object: [String: Any], fallback: String = "") -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? fallback
    }

    static func fit(trimming text: String, _ make: (String) -> [String: Any]) -> String {
        var text = text
        while true {
            guard let data = try? JSONSerialization.data(withJSONObject: make(text)) else {
                return "{}"
            }
            if data.count <= maxBytes || text.isEmpty {
                return String(decoding: data, as: UTF8.self)
            }
            let drop = max(8, (data.count - maxBytes) / 2 + 2)
            text = text.count > drop ? String(text.prefix(text.count - drop - 1)) + "…" : ""
        }
    }
}

enum AIAssistantStockWidget {
    struct Kind {
        let html: String
        let literal: NSString
        let isActivity: Bool
        let isCompact: Bool
    }

    static let kinds: [Kind] = [AIAssistantActivityWidget.html, AIAssistantCompactWidget.html, AIAssistantStatusWidget.html, AIAssistantLoopWidget.html, AIAssistantPlanWidget.html, AIAssistantLiveWidget.html, AIAssistantConfirmWidget.html].map { html in
        Kind(html: html, literal: html as NSString, isActivity: AIAssistantActivityWidget.matches(html), isCompact: AIAssistantCompactWidget.matches(html))
    }

    static func kind(_ html: String) -> Kind? {
        let count = html.utf8.count
        return kinds.first { $0.html.utf8.count == count && $0.literal.isEqual(to: html) }
    }
}
