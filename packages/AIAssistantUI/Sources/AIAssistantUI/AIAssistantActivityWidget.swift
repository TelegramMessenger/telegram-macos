import Foundation
import ChatModeTypes
import LocalAgent

enum AIAssistantActivityWidget {
    static let stopRequest = "stop"
    static let retryRequest = "retry"
    static let detailsRequest = "details"

    static func title(_ data: String) -> String? {
        return AIAssistantActivityFacts.read(data)?.title
    }

    static func task(_ data: String) -> Int? {
        return AIAssistantActivityFacts.read(data)?.task
    }

    static let continueKey = AIAssistantActivityFacts.continueKey

    static func continueTarget(_ data: String) -> Int32? {
        return AIAssistantActivityFacts.read(data)?.continueTarget
    }

    static func stopped(start: Int32, end: Int32, continueAfter: Int32?) -> AIAssistantRecord.Widget {
        var object: [String: Any] = ["state": "stopped", "start": Int(start), "end": Int(end), "steps": [] as [Any], "total": 0]
        if let continueAfter {
            object[continueKey] = Int(continueAfter)
        }
        let data = AIAssistantWidgetData.sortedJSON(object, fallback: "{\"state\":\"stopped\"}")
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data)
    }

    static let settleSeconds: Int32 = 1

    static let keepKey = AIAssistantActivityFacts.keepKey

    static func finishedTurn(_ data: String, now: Int32) -> Bool {
        return AIAssistantActivityFacts.read(data)?.isFinishedTurn(now: now, settle: settleSeconds, goalPrefix: goalPrefix) == true
    }

    static func kept(_ data: String) -> String? {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return nil
        }
        object[keepKey] = 1
        return (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func isRunning(_ data: String) -> Bool {
        return AIAssistantActivityFacts.read(data)?.isRunning == true
    }

    static func interrupted(_ data: String) -> String? {
        return settled(data, state: "failed")
    }

    static func settled(_ data: String, state: String) -> String? {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["state"] as? String == "running" else {
            return nil
        }
        var steps = object["steps"] as? [[String: Any]] ?? []
        let times = steps.flatMap { [$0["a"], $0["b"]].compactMap { ($0 as? NSNumber)?.intValue } } + [(object["start"] as? NSNumber)?.intValue].compactMap { $0 }
        for index in steps.indices {
            steps[index]["s"] = 1
        }
        object["steps"] = steps
        object["state"] = state
        object["end"] = times.max() ?? 0
        object.removeValue(forKey: "note")
        guard let encoded = try? JSONSerialization.data(withJSONObject: object) else {
            return nil
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    static func activity(_ data: String, canStop: Bool, canContinue: Bool = false, details: [String: (input: String, output: String)] = [:]) -> ChatCustomActivity? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else {
            return nil
        }
        func int(_ value: Any?) -> Int32? {
            return (value as? NSNumber).map { Int32(clamping: $0.int64Value) }
        }
        let raw = object["state"] as? String ?? "running"
        let state: ChatCustomActivity.State
        switch raw {
        case "done":
            state = .done
        case "failed":
            state = .failed
        case "stopped":
            state = .stopped
        default:
            state = .running
        }
        let steps = (object["steps"] as? [[String: Any]] ?? []).map { step in
            let item = ChatCustomActivity.Step(icon: step["e"] as? String ?? "•", title: step["t"] as? String ?? "", detail: (step["d"] as? String).flatMap { $0.isEmpty ? nil : $0 }, start: int(step["a"]) ?? 0, end: int(step["b"]), finished: int(step["s"]) == 1, progress: (step["p"] as? String).flatMap { $0.isEmpty ? nil : $0 }, fraction: (step["f"] as? NSNumber)?.doubleValue, group: (step[AIAssistantActivityRuns.groupKey] as? String).flatMap { $0.isEmpty ? nil : $0 })
            guard let io = details[item.key] else {
                return item
            }
            return item.with(input: io.input.isEmpty ? nil : io.input, output: io.output.isEmpty ? nil : io.output)
        }
        let title = (object["ti"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let headline: String
        switch state {
        case .done:
            headline = L.aiAssistant.activityWidgetDone
        case .failed:
            headline = L.aiAssistant.activityWidgetDidNotFinish
        case .stopped:
            headline = L.aiAssistant.activityWidgetStopped
        case .running:
            if let step = steps.last(where: { !$0.finished }) {
                headline = step.progress.map { step.title + " · " + $0 } ?? step.title + "…"
            } else if let note = object["note"] as? String, !note.isEmpty {
                headline = note
            } else if let title {
                headline = title + "…"
            } else {
                headline = L.aiAssistant.activityWidgetThinking
            }
        }
        let task = object["task"] != nil
        let continuable = state == .stopped && canContinue && object[continueKey] != nil
        return ChatCustomActivity(state: state, headline: headline, title: title, start: int(object["start"]) ?? 0, end: int(object["end"]), total: (object["total"] as? NSNumber)?.intValue ?? steps.count, steps: steps, canStop: state == .running && canStop, canRetry: state != .running && (task || continuable), hasDetails: task)
    }

    static let goalPrefix = L.aiAssistant.activityWidgetGoalPrefix

    static func isGoal(_ data: String) -> Bool {
        return title(data)?.hasPrefix(goalPrefix) == true
    }

    static func isActivity(_ html: String) -> Bool {
        if let stock = AIAssistantStockWidget.kind(html) {
            return stock.isActivity
        }
        return matches(html)
    }

    static func matches(_ html: String) -> Bool {
        return !AIAssistantStatusWidget.isStatus(html) && html.contains("<div id=\"card\" class=\"card\">") && html.contains("TelegramWidget.onEvent('chatDataChanged', render)")
    }
}
