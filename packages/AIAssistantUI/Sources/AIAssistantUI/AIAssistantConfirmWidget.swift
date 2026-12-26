import ChatModeTypes
import LocalAgent
import LoomCore

extension AIAssistantConfirmWidget {
    static func data(_ confirmation: LocalAgentConfirmation, state: State, expires: Int32? = nil, always stored: LocalAgentAlwaysStored? = nil) -> String {
        let always = stored ?? LocalAgentAlwaysStored.of(confirmation)
        return data(title: confirmation.title, text: confirmation.text, action: confirmation.actionTitle, state: state, expires: expires, always: always?.offer?.label, once: always?.once?.text, reset: always?.reset?.text)
    }

    static func card(for draft: AIAssistantRecord.Draft, sending: Bool, always: LocalAgentAlwaysStored? = nil) -> ChatAssistantCard {
        func text(_ value: String?) -> Value { value.map(Value.string) ?? .null }
        return AIAssistantBuiltInCard.card(.confirm, "draft", .record(["chat": .string(draft.chat), "action": .string(draft.action), "state": .string(draft.state.rawValue),
            "scheduled": .bool(draft.scheduled == true), "sending": .bool(sending), "always": text(always?.offer?.label), "once": text(always?.once?.text), "reset": text(always?.reset?.text)]))
            ?? ChatAssistantCard(.confirm, badge: "", title: "")
    }
}
