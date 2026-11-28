import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentCallHistoryEnvironment: AnyObject {
    func clearCallHistory(forEveryone: Bool) -> String?
}

public extension LocalAgentCallHistoryEnvironment {
    func clearCallHistory(forEveryone: Bool) -> String? {
        return "clearing call history is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performCallHistory(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "clear_call_history" else {
            return nil
        }
        let forEveryone = params["for_everyone"] as? Bool ?? false
        let text = forEveryone ? L10n.callHistoryActionsDeleteForEveryone : L10n.callHistoryActionsDeleteForYou
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.callHistoryActionsClearCallHistory, text: text, actionTitle: L10n.callHistoryActionsDelete)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.clearCallHistory(forEveryone: forEveryone).map { .failure(.failed($0)) } ?? .success(["cleared": true, "for_everyone": forEveryone])
        }
    }
}

extension TelegramAgentEnvironment {
    func clearCallHistory(forEveryone: Bool) -> String? {
        switch finish(context.engine.messages.clearCallHistory(forEveryone: forEveryone), timeout: 30) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.callHistoryActionsClearFailed
        case .none:
            return L10n.callHistoryActionsClearTimedOut
        }
    }
}
