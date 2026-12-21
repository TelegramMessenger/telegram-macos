import Foundation
import LocalAgent

enum AIAssistantStatusWidget {
    enum State: String {
        case offline
        case opening
        case retrying
        case queued
        case checking
        case replaying
        case answered
        case superseded

        var card: AIAssistantStatusCard {
            switch self {
            case .offline, .opening, .retrying:
                return .offline
            case .queued, .checking, .replaying:
                return .queued
            case .answered, .superseded:
                return .settled
            }
        }
    }

    struct Card {
        let state: State
        let after: Int32?
        var detail: String? = nil
    }

    static func isStatus(_ html: String) -> Bool {
        return html == self.html
    }

    static func isQueuedReply(_ text: String) -> Bool {
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(LocalAgentClient.queuedReplyPrefix)
    }

    static func queuedDetail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(LocalAgentClient.queuedReplyPrefix) else {
            return nil
        }
        let rest = trimmed.dropFirst(LocalAgentClient.queuedReplyPrefix.count)
        guard rest.hasPrefix(":") else {
            return nil
        }
        let detail = rest.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? nil : detail
    }

    static func card(_ record: AIAssistantRecord) -> Card? {
        guard let widget = record.widget, isStatus(widget.html), let data = widget.data?.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let state = (object["state"] as? String).flatMap(State.init) else {
            return nil
        }
        return Card(state: state, after: (object["after"] as? NSNumber).map { $0.int32Value }, detail: object["detail"] as? String)
    }

    static func widget(_ state: State, after: Int32?, detail: String? = nil) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data(state, after: after, detail: detail))
    }

    static func data(_ state: State, after: Int32?, detail: String? = nil) -> String {
        let text = self.text(state)
        var object: [String: Any] = ["state": state.rawValue, "title": text.title, "text": text.text, "kicker": text.kicker]
        if let detail, state.card == .queued {
            object["detail"] = detail
            if state == .queued {
                object["title"] = L.aiAssistant.statusWidgetWaitingForModel
                object["text"] = detail
            }
        }
        if let after {
            object["after"] = Int(after)
        }
        return AIAssistantWidgetData.sortedJSON(object)
    }

    private static func text(_ state: State) -> (title: String, kicker: String, text: String) {
        switch state {
        case .offline:
            return (L.aiAssistant.statusWidgetDictatorNotRunning, L.aiAssistant.statusWidgetNotSent, L.aiAssistant.statusWidgetOpenDictatorInfo)
        case .opening:
            return (L.aiAssistant.statusWidgetOpeningDictator, L.aiAssistant.statusWidgetWaitingToConnect, L.aiAssistant.statusWidgetWaitingToConnectInfo)
        case .retrying:
            return (L.aiAssistant.statusWidgetSendingAgain, L.aiAssistant.statusWidgetConnecting, L.aiAssistant.statusWidgetTryingAgainInfo)
        case .queued:
            return (L.aiAssistant.statusWidgetAgentAway, L.aiAssistant.statusWidgetMessageSaved, L.aiAssistant.statusWidgetMessageSavedInfo)
        case .checking:
            return (L.aiAssistant.statusWidgetCheckingAgent, L.aiAssistant.statusWidgetMessageSaved, L.aiAssistant.statusWidgetCheckingAgentInfo)
        case .replaying:
            return (L.aiAssistant.statusWidgetAgentBack, L.aiAssistant.statusWidgetAnsweringNow, L.aiAssistant.statusWidgetAnsweringInfo)
        case .answered:
            return (L.aiAssistant.statusWidgetAgentBack, L.aiAssistant.statusWidgetAnswered, L.aiAssistant.statusWidgetAnsweredInfo)
        case .superseded:
            return (L.aiAssistant.statusWidgetDictatorWasNotRunning, L.aiAssistant.statusWidgetNotSent, L.aiAssistant.statusWidgetMessageNotSentInfo)
        }
    }
}
