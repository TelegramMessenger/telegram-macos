import Foundation
import LocalAgent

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
        let text = self.text(state)
        return AIAssistantWidgetData.sortedJSON(Card(state: state, after: after, detail: detail).object(title: text.title, kicker: text.kicker, text: text.text, waitingTitle: L.aiAssistant.statusWidgetWaitingForModel))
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
