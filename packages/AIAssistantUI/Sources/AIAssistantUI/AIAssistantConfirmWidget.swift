import ChatModeTypes
import LocalAgent

extension AIAssistantConfirmWidget {
    static func data(_ confirmation: LocalAgentConfirmation, state: State, expires: Int32? = nil, always stored: LocalAgentAlwaysStored? = nil) -> String {
        let always = stored ?? LocalAgentAlwaysStored.of(confirmation)
        return data(title: confirmation.title, text: confirmation.text, action: confirmation.actionTitle, state: state, expires: expires, always: always?.offer?.label, once: always?.once?.text, reset: always?.reset?.text)
    }

    static var dictatorButton: ChatAssistantCard.Button {
        return .init(L.aiAssistant.setupStageOpenDictator, request: dictatorRequest)
    }

    static func card(for draft: AIAssistantRecord.Draft, sending: Bool, always: LocalAgentAlwaysStored? = nil) -> ChatAssistantCard {
        let status: String
        var buttons: [ChatAssistantCard.Button] = []
        switch draft.state {
        case .pending where sending:
            status = L.aiAssistant.chatContentsSending
        case .pending:
            status = L.aiAssistant.builtInCardConfirmWaiting
            buttons = [.init(L.alert.cancel, request: prefix + "no"), .init(draft.action, request: prefix + "yes")]
            if let label = always?.offer?.label {
                buttons.append(.init(label, request: alwaysRequest))
            }
            if always?.reset != nil {
                buttons.append(dictatorButton)
            }
        case .sent:
            status = draft.scheduled == true ? L.aiAssistant.chatContentsScheduled : L.aiAssistant.chatContentsSent
        case .declined:
            status = L.aiAssistant.chatContentsNotSent
        case .expired:
            status = L.aiAssistant.chatContentsExpired
        case .opened:
            status = L.aiAssistant.chatContentsInChat
        }
        let notes = draft.state == .pending ? [always?.once?.text, always?.reset?.text].compactMap { $0 }.joined(separator: "\n\n") : ""
        return ChatAssistantCard(.confirm, badge: "✉", title: L.aiAssistant.chatContentsToChat(draft.chat), subtitle: status, body: notes, buttons: buttons)
    }

    static func clock(_ data: [String: Any]) -> ChatAssistantCard.Clock? {
        return deadline(data).map { .countdown(to: $0) }
    }
}
