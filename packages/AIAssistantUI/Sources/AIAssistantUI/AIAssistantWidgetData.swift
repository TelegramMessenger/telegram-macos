import Foundation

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
