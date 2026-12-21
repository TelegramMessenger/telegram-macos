import Foundation
import LocalAgent
import LoomAssetClient

enum AIAssistantPlanWidget {
    enum State: String {
        case ready
        case approved
    }

    struct Card {
        let plan: AIAssistantPlan
        let state: State
    }

    static func isPlan(_ html: String) -> Bool {
        return html == self.html
    }

    static func widget(_ plan: AIAssistantPlan, state: State) -> AIAssistantRecord.Widget {
        return AIAssistantRecord.Widget(html: html, width: 0, height: 0, data: data(plan, state: state))
    }

    static func kicker(_ plan: AIAssistantPlan, state: State) -> String {
        let steps = L.aiAssistant.planWidgetSteps(plan.steps.count)
        switch state {
        case .ready:
            return steps + L.aiAssistant.planWidgetNothingChangesUntilYouRunIt
        case .approved:
            return steps + L.aiAssistant.planWidgetApproved
        }
    }

    static func data(_ plan: AIAssistantPlan, state: State) -> String {
        let object: [String: Any] = ["v": 1, "state": state.rawValue, "title": plan.title, "steps": plan.steps, "note": plan.note, "kicker": kicker(plan, state: state)]
        let text = AIAssistantWidgetData.sortedJSON(object)
        if !plan.steps.isEmpty {
            remember(Card(plan: plan, state: state), for: text)
        }
        return text
    }

    private static let lock = NSLock()
    private static let queue = DispatchQueue(label: "AIAssistantUI.planCards", qos: .userInitiated)
    private static let maximumCards = 256
    private static var cards: [String: Card] = [:]
    private static var rejected: Set<String> = []
    private static var parsing: Set<String> = []

    static func remember(_ card: Card, for text: String) {
        lock.lock()
        if cards.count >= maximumCards { cards.removeAll() }
        cards[text] = card
        lock.unlock()
    }

    static func card(_ record: AIAssistantRecord, ready: (() -> Void)? = nil) -> Card? {
        guard let widget = record.widget, isPlan(widget.html), let text = widget.data else {
            return nil
        }
        lock.lock()
        if let card = cards[text] {
            lock.unlock()
            return card
        }
        guard !rejected.contains(text), parsing.insert(text).inserted else {
            lock.unlock()
            return nil
        }
        lock.unlock()
        queue.async {
            var card: Card?
            var malformed = false
            do {
                card = (try LoomAssetClient.shared.value(Data(text.utf8), operation: .json).foundationObject as? [String: Any]).flatMap(self.card(from:))
                malformed = card == nil
            } catch LoomAssetClient.Failure.malformed {
                malformed = true
            } catch {
                malformed = false
            }
            lock.lock()
            parsing.remove(text)
            if malformed {
                if rejected.count >= maximumCards { rejected.removeAll() }
                rejected.insert(text)
            }
            lock.unlock()
            if let card {
                remember(card, for: text)
                if let ready { DispatchQueue.main.async(execute: ready) }
            }
        }
        return nil
    }

    static func card(from object: [String: Any]) -> Card? {
        guard let state = (object["state"] as? String).flatMap(State.init), let steps = object["steps"] as? [String], !steps.isEmpty else {
            return nil
        }
        return Card(plan: AIAssistantPlan(title: object["title"] as? String ?? AIAssistantPlan.defaultTitle, steps: steps, note: object["note"] as? String ?? ""), state: state)
    }
}
