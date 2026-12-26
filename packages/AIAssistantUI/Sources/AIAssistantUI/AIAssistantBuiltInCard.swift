import Foundation
import ChatModeTypes
import InputDataUI
import LoomAssetClient
import LoomCore

enum AIAssistantBuiltInCard {
    private static let rules = LoomDocumentEvaluator(id: "ai.cards", document: try? LoomScreenSource.bundled(id: "ai.cards", bundle: .module).bundledDocument(),
                                                     environment: { LoomStrings.shared }, trust: .app)

    static func kind(_ html: String) -> ChatAssistantCard.Kind? {
        if AIAssistantStatusWidget.isStatus(html) { return .status }
        if AIAssistantLoopWidget.isLoop(html) { return .loop }
        if AIAssistantPlanWidget.isPlan(html) { return .plan }
        if html == AIAssistantConfirmWidget.html { return .confirm }
        if AIAssistantLiveWidget.isLive(html) { return .transcript }
        return nil
    }

    static func prepare(_ kind: ChatAssistantCard.Kind, json: String) -> ChatAssistantCard? {
        guard !json.isEmpty, json.utf8.count <= 64 * 1024 else { return nil }
        return (try? LoomAssetClient.shared.value(Data(json.utf8), operation: .json)).flatMap { make(kind, json: json, data: $0.loomValue) }
    }

    static func make(_ kind: ChatAssistantCard.Kind, json: String, data: Value) -> ChatAssistantCard? {
        guard kind == .plan else { return card(kind, kind.rawValue, data) }
        guard let card = AIAssistantPlanWidget.card(from: data) else { return nil }
        AIAssistantPlanWidget.remember(card, for: json)
        return self.card(kind, kind.rawValue, .record(["title": .string(card.plan.title), "note": .string(card.plan.note), "state": .string(card.state.rawValue),
                                                       "steps": .list(card.plan.steps.map(Value.string))]))
    }

    static func rule(_ name: String, _ arguments: Value...) -> Value? {
        rules.value(name, arguments, slot: "output")
    }

    static func card(_ kind: ChatAssistantCard.Kind, _ name: String, _ data: Value) -> ChatAssistantCard? {
        guard case let .record(card)? = rule(name, data) else { return nil }
        func text(_ key: String) -> String { card[key]?.asString ?? "" }
        func time(_ value: Value?) -> Int32? { value?.asInt.map(Int32.init(truncatingIfNeeded:)) }
        let elapsed = card["elapsed"]?.asList
        return .init(kind, badge: text("badge"), title: text("title"), subtitle: text("subtitle"), body: text("body"),
                     steps: card["steps"]?.asList?.compactMap(\.asString) ?? [], footer: text("footer"),
                     buttons: card["buttons"]?.asList?.compactMap { button in
                         guard case let .record(button) = button, let title = button["title"]?.asString, let request = button["request"]?.asString else { return nil }
                         return .init(title, request: request)
                     } ?? [],
                     clock: time(card["countdown"]).map { .countdown(to: $0) } ?? time(elapsed?.first).map { .elapsed(from: $0, until: time(elapsed?.last)) })
    }
}
