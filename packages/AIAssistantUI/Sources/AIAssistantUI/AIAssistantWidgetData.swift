import Foundation

enum AIAssistantWidgetData {
    static let maxBytes = 1000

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
        let isActivity: Bool
        let isCompact: Bool
    }

    static let kinds: [Kind] = [AIAssistantActivityWidget.html, AIAssistantCompactWidget.html, AIAssistantStatusWidget.html, AIAssistantLoopWidget.html, AIAssistantPlanWidget.html, AIAssistantLiveWidget.html, AIAssistantConfirmWidget.html].map { html in
        Kind(html: html, isActivity: AIAssistantActivityWidget.matches(html), isCompact: AIAssistantCompactWidget.matches(html))
    }

    static func kind(_ html: String) -> Kind? {
        let found = html.utf8.withContiguousStorageIfAvailable { bytes -> Kind? in
            for kind in kinds {
                let same = kind.html.utf8.withContiguousStorageIfAvailable { stock -> Bool in
                    guard stock.count == bytes.count, let left = stock.baseAddress, let right = bytes.baseAddress else {
                        return false
                    }
                    return left == right || memcmp(left, right, stock.count) == 0
                }
                if same == true {
                    return kind
                }
            }
            return nil
        }
        return found ?? nil
    }
}
