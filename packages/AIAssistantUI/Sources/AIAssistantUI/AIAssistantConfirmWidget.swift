import ChatModeTypes
import Foundation
import LocalAgent

enum AIAssistantConfirmWidget {
    static let prefix = "confirm:"

    enum State: String {
        case pending
        case approved
        case declined
        case expired
    }

    static func data(_ confirmation: LocalAgentConfirmation, state: State, expires: Int32? = nil, always stored: LocalAgentAlwaysStored? = nil) -> String {
        let always = stored ?? LocalAgentAlwaysStored.of(confirmation)
        return AIAssistantWidgetData.fit(trimming: confirmation.text) { text in
            var object: [String: Any] = ["title": String(confirmation.title.prefix(80)), "text": text, "action": String(confirmation.actionTitle.prefix(24)), "state": state.rawValue]
            if state == .pending, let expires {
                object["expires"] = Int(expires)
            }
            if state == .pending, let label = always?.offer?.label {
                object["always"] = label
            }
            if state == .pending, let once = always?.once {
                object["once"] = once.text
            }
            if state == .pending, let reset = always?.reset {
                object["reset"] = reset.text
            }
            return object
        }
    }

    static let alwaysRequest = prefix + "always"

    static func isAlways(_ data: String) -> Bool {
        return data == alwaysRequest
    }

    static let dictatorRequest = prefix + "dictator"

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
        guard data["state"] as? String == State.pending.rawValue, let expires = data["expires"] as? NSNumber else {
            return nil
        }
        return .countdown(to: expires.int32Value)
    }

    static func expired(_ data: String?) -> String? {
        guard let data, var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["state"] as? String == State.pending.rawValue else {
            return data
        }
        object["state"] = State.expired.rawValue
        object.removeValue(forKey: "expires")
        return AIAssistantWidgetData.sortedJSON(object, fallback: data)
    }

    static func state(_ data: String?) -> State? {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["action"] != nil else {
            return nil
        }
        return (object["state"] as? String).flatMap(State.init(rawValue:))
    }

    static func answer(_ data: String) -> Bool? {
        guard data.hasPrefix(prefix) else {
            return nil
        }
        switch data.dropFirst(prefix.count) {
        case "yes", "always":
            return true
        case "no":
            return false
        default:
            return nil
        }
    }
}
