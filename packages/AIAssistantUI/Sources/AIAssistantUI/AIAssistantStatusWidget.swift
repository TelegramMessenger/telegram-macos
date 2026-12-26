import Foundation
import LocalAgent
import LoomCore

extension AIAssistantStatusWidget.State {
    var card: AIAssistantStatusCard {
        switch stage {
        case .offline: return .offline
        case .queued: return .queued
        case .settled: return .settled
        }
    }
}

extension AIAssistantStatusWidget {
    static func isStatus(_ html: String) -> Bool {
        return html == self.html
    }

    static func isQueuedReply(_ text: String) -> Bool {
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(LocalAgentClient.queuedReplyPrefix)
    }

    static func queuedDetail(_ text: String) -> String? {
        return queuedDetail(text, prefix: LocalAgentClient.queuedReplyPrefix)
    }

    static func card(_ record: AIAssistantRecord) -> Card? {
        guard let widget = record.widget, isStatus(widget.html) else { return nil }
        return widget.data.flatMap(Card.init(data:))
    }

    static func widget(_ state: State, after: Int32?, detail: String? = nil) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data(state, after: after, detail: detail))
    }

    static func data(_ state: State, after: Int32?, detail: String? = nil) -> String {
        guard case let .record(text)? = AIAssistantBuiltInCard.rule("statusTexts", .string(state.rawValue)) else { return "" }
        func string(_ key: String) -> String { text[key]?.asString ?? "" }
        return AIAssistantWidgetData.sortedJSON(Card(state: state, after: after, detail: detail).object(title: string("title"), kicker: string("kicker"), text: string("text"), waitingTitle: string("waiting")))
    }
}
