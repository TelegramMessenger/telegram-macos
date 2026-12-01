import Localization
import Foundation
import ChatModeTypes

enum AIAssistantCompactWidget {
    static func isCompact(_ html: String) -> Bool {
        if let stock = AIAssistantStockWidget.kind(html) {
            return stock.isCompact
        }
        return matches(html)
    }

    static func matches(_ html: String) -> Bool {
        return html.contains("Compacting conversation…") && html.contains("<div id=\"summary\" class=\"summary\">")
    }

    static func refit(_ data: String) -> String {
        guard data.utf8.count > AIAssistantWidgetData.maxBytes, let object = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
            return data
        }
        let summary = object["summary"] as? String ?? ""
        return AIAssistantWidgetData.fit(trimming: summary) { summary in
            var object = object
            object["summary"] = summary
            return object
        }
    }

    static func data(state: String, count: Int, summary: String = "", error: String = "") -> String {
        let started = Int(Date().timeIntervalSince1970)
        return AIAssistantWidgetData.fit(trimming: summary) { summary in
            ["state": state, "count": count, "summary": summary, "error": error, "started": started]
        }
    }

    static let toggleEarlierRequest = "toggle_earlier"
    static let concealEarlierRequest = "conceal_earlier"

    static func isDone(_ data: String?) -> Bool {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return false
        }
        return object["state"] as? String == "done"
    }

    static func activity(_ data: String, earlier: Int = 0, showsEarlier: Bool = false, concealing: Bool = false) -> ChatCustomActivity? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return nil
        }
        let count = (object["count"] as? NSNumber)?.intValue ?? 0
        let started = (object["started"] as? NSNumber).map { Int32(clamping: $0.int64Value) } ?? 0
        let summary = object["summary"] as? String ?? ""
        let error = (object["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let state: ChatCustomActivity.State
        let headline: String
        switch object["state"] as? String {
        case "done":
            state = .done
            headline = strings().aiAssistantCompactWidgetConversationCompacted
        case "failed":
            state = .failed
            headline = strings().aiAssistantCompactWidgetCompactionFailed
        default:
            state = .running
            headline = strings().aiAssistantCompactWidgetCompactingConversation
        }
        return ChatCustomActivity(state: state, headline: headline, title: nil, start: started, end: nil, total: 0, steps: [], canStop: false, canRetry: false, hasDetails: false, compaction: ChatCustomActivity.Compaction(count: count, summary: summary, error: error, earlier: state == .done ? earlier : 0, showsEarlier: showsEarlier, concealing: state == .done && concealing))
    }

    static let html = "<!doctype html><div id=\"card\">Compacting conversation\u{2026}</div><div id=\"summary\" class=\"summary\"></div>"
}
