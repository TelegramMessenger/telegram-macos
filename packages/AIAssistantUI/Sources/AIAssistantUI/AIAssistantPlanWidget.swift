import Foundation
import LocalAgent
import LoomAssetClient
import LoomCore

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

    static func data(_ plan: AIAssistantPlan, state: State) -> String {
        let object: [String: Any] = ["v": 1, "state": state.rawValue, "title": plan.title, "steps": plan.steps, "note": plan.note, "kicker": AIAssistantBuiltInCard.rule("planKicker", .int(plan.steps.count), .string(state.rawValue))?.asString ?? ""]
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
                card = self.card(from: try LoomAssetClient.shared.value(Data(text.utf8), operation: .json).loomValue)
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

    static func card(from data: Value) -> Card? {
        guard case let .record(object) = data, let state = object["state"]?.asString.flatMap(State.init), let list = object["steps"]?.asList, !list.isEmpty else { return nil }
        let steps = list.compactMap(\.asString)
        guard steps.count == list.count else { return nil }
        return Card(plan: AIAssistantPlan(title: object["title"]?.asString ?? AIAssistantPlan.defaultTitle, steps: steps, note: object["note"]?.asString ?? ""), state: state)
    }
}
