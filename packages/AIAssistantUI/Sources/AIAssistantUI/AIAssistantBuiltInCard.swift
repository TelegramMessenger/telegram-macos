import Foundation
import ChatModeTypes
import LocalAgent
import Localization
import LoomAssetClient

enum AIAssistantBuiltInCard {
    static func kind(_ html: String) -> ChatAssistantCard.Kind? {
        if AIAssistantStatusWidget.isStatus(html) { return .status }
        if AIAssistantLoopWidget.isLoop(html) { return .loop }
        if AIAssistantPlanWidget.isPlan(html) { return .plan }
        if html == AIAssistantConfirmWidget.html { return .confirm }
        if AIAssistantLiveWidget.isLive(html) { return .transcript }
        return nil
    }

    static func prepare(_ kind: ChatAssistantCard.Kind, json: String) -> ChatAssistantCard? {
        guard !json.isEmpty, json.utf8.count <= 64 * 1024,
              let value = try? LoomAssetClient.shared.value(Data(json.utf8), operation: .json),
              let data = value.foundationObject as? [String: Any] else { return nil }
        return make(kind, json: json, data: data)
    }

    #if LOOM_BENCH
    static func fixture(_ kind: ChatAssistantCard.Kind, json: String) -> ChatAssistantCard? {
        guard let data = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
        return make(kind, json: json, data: data)
    }
    #endif

    static func make(_ kind: ChatAssistantCard.Kind, json: String, data: [String: Any]) -> ChatAssistantCard? {
        let title = data["title"] as? String ?? ""
        let state = data["state"] as? String ?? ""
        let body = data["text"] as? String ?? ""
        let count = { (key: String) in max(0, (data[key] as? NSNumber)?.intValue ?? 0) }

        switch kind {
        case .status:
            guard let status = AIAssistantStatusWidget.State(rawValue: state), !title.isEmpty else { return nil }
            let badge = status.card == .offline ? "!" : status.card == .queued ? "…" : "✓"
            return .init(kind, badge: badge, title: title, subtitle: data["kicker"] as? String ?? "", body: body)
        case .loop:
            guard let id = (data["id"] as? NSNumber)?.intValue else { return nil }
            let ended = data["ended"] as? Bool == true
            let running = data["running"] as? Bool == true
            let kicker = joined([L.aiAssistant.builtInCardLoop(id), data["pace"] as? String ?? ""])
            let runs = count("runs")
            let quiet = count("quiet")
            let activity = ended ? L.aiAssistant.builtInCardLoopStopped(runs) : joined([running ? L.aiAssistant.builtInCardLoopRunning : L.aiAssistant.builtInCardLoopWaiting,
                                                                                       L.aiAssistant.builtInCardLoopRuns(runs), quiet > 0 ? L.aiAssistant.builtInCardLoopQuiet(quiet) : ""])
            let reason = ended ? "" : data["reason"] as? String ?? ""
            let clock: ChatAssistantCard.Clock? = ended || running ? nil : (data["next"] as? NSNumber).map { .countdown(to: $0.int32Value) }
            return .init(kind, badge: ended ? "✓" : "↻", title: title.isEmpty ? kicker : title, subtitle: title.isEmpty ? "" : kicker,
                         body: [activity, reason].filter { !$0.isEmpty }.joined(separator: "\n"), clock: clock)
        case .plan:
            guard let card = AIAssistantPlanWidget.card(from: data) else { return nil }
            AIAssistantPlanWidget.remember(card, for: json)
            return .init(kind, badge: card.state == .approved ? "✓" : "≡", title: card.plan.title, subtitle: AIAssistantPlanWidget.kicker(card.plan, state: card.state),
                         body: card.plan.note, steps: card.plan.steps)
        case .confirm:
            guard let confirmation = AIAssistantConfirmWidget.State(rawValue: state), !title.isEmpty else { return nil }
            switch confirmation {
            case .pending:
                let action = data["action"] as? String ?? ""
                let clock = AIAssistantConfirmWidget.clock(data)
                var buttons: [ChatAssistantCard.Button] = [
                    .init(L.alert.cancel, request: AIAssistantConfirmWidget.prefix + "no"),
                    .init(action.isEmpty ? L.alert.ok : action, request: AIAssistantConfirmWidget.prefix + "yes")
                ]
                if let always = data["always"] as? String, !always.isEmpty {
                    buttons.append(.init(always, request: AIAssistantConfirmWidget.alwaysRequest))
                }
                let once = data["once"] as? String ?? ""
                let reset = data["reset"] as? String ?? ""
                if !reset.isEmpty {
                    buttons.append(AIAssistantConfirmWidget.dictatorButton)
                }
                return .init(kind, badge: "!", title: title, subtitle: L.aiAssistant.builtInCardConfirmWaiting, body: [body, once, reset].filter { !$0.isEmpty }.joined(separator: "\n\n"), buttons: buttons, clock: clock)
            case .approved:
                return .init(kind, badge: "✓", title: title, subtitle: L.aiAssistant.builtInCardConfirmApproved, body: body, footer: L.aiAssistant.builtInCardConfirmApprovedDetail)
            case .declined:
                return .init(kind, badge: "×", title: title, subtitle: L.aiAssistant.builtInCardConfirmCancelled, body: body, footer: L.aiAssistant.builtInCardConfirmCancelledDetail)
            case .expired:
                return .init(kind, badge: "×", title: title, subtitle: L.aiAssistant.builtInCardConfirmExpired, body: body, footer: L.aiAssistant.builtInCardConfirmExpiredDetail)
            }
        case .transcript:
            guard state == "live" || state == "ended" else { return nil }
            let live = state == "live"
            let speakers = count("speakers")
            let lines = count("lines")
            let heading = joined([live ? L.aiAssistant.builtInCardLiveTranscript : L.aiAssistant.builtInCardTranscript, title])
            let lineCount = lines > 0 ? L.aiAssistant.builtInCardTranscriptLines(lines) : live ? L.chat.transcriptionListening : L.aiAssistant.liveTranscriptNothingWasSaid
            let kicker = joined([speakers > 0 ? L.aiAssistant.builtInCardTranscriptSpeakers(speakers) : "", lineCount, live ? "" : L.aiAssistant.builtInCardTranscriptEnded])
            let speaking = live ? (data["speaking"] as? String).map(L.aiAssistant.builtInCardTranscriptSpeaking) ?? L.aiAssistant.builtInCardTranscriptWaiting : ""
            let detail = [speaking, data["error"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            let clock: ChatAssistantCard.Clock? = (data["started"] as? NSNumber).map { start in
                .elapsed(from: start.int32Value, until: live ? nil : (data["ended"] as? NSNumber)?.int32Value ?? start.int32Value)
            }
            return .init(kind, badge: live ? "●" : "✓", title: heading, subtitle: kicker, body: detail,
                         buttons: live ? [.init(L.aiAssistant.liveTranscriptStopTheLiveTranscript, request: AIAssistantLiveWidget.stopRequest)] : [], clock: clock)
        }
    }

    private static func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

#if LOOM_BENCH
public func assistantWidgetFixture(_ kind: ChatAssistantCard.Kind, json: String) -> ChatAssistantCard? {
    AIAssistantBuiltInCard.fixture(kind, json: json)
}
#endif
