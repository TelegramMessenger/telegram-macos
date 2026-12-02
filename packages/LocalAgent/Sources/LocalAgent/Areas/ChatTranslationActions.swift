import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentChatTranslation: Equatable {
    public let from: String
    public let to: String
    public let enabled: Bool
    public let tone: String
    public let barHidden: Bool
    public let premium: Bool

    public init(from: String, to: String, enabled: Bool, tone: String, barHidden: Bool, premium: Bool) {
        self.from = from
        self.to = to
        self.enabled = enabled
        self.tone = tone
        self.barHidden = barHidden
        self.premium = premium
    }

    var json: [String: Any] {
        return ["chat_language": from, "translate_to": to, "translating": enabled, "tone": tone, "bar_hidden": barHidden]
    }
}

public protocol LocalAgentChatTranslationEnvironment: AnyObject {
    func chatTranslation(_ chat: LocalAgentChat) -> LocalAgentChatTranslation?
    func setChatTranslation(_ chat: LocalAgentChat, enabled: Bool?, to: String?, tone: String?, hideBar: Bool?) -> String?
}

public extension LocalAgentChatTranslationEnvironment {
    func chatTranslation(_ chat: LocalAgentChat) -> LocalAgentChatTranslation? {
        return nil
    }

    func setChatTranslation(_ chat: LocalAgentChat, enabled: Bool?, to: String?, tone: String?, hideBar: Bool?) -> String? {
        return "chat translation is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performChatTranslation(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "chat_translation" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            let enabled = params["enabled"] as? Bool
            let to = LocalAgentActionDispatcher.string(params["to"])?.lowercased()
            let tone = LocalAgentActionDispatcher.string(params["tone"])?.lowercased()
            let hideBar = params["hide_bar"] as? Bool
            if let to, !(2...10).contains(to.count) || !to.allSatisfy({ $0.isLetter || $0 == "-" }) {
                return .failure(.invalid("to is a language code like en, de or pt-br"))
            }
            if let tone, !["neutral", "casual", "formal"].contains(tone) {
                return .failure(.invalid("tone is neutral, casual or formal"))
            }
            guard let current = self.environment.chatTranslation(chat) else {
                return .failure(.failed(L.chatTranslation.actionsLanguageNotDetected(chat.title)))
            }
            guard enabled != nil || to != nil || tone != nil || hideBar != nil else {
                return .success(["chat": chat.json].merging(current.json) { $1 })
            }
            if (enabled == true || to != nil) && !current.premium {
                return .failure(.failed(L.chatTranslation.actionsPremiumRequired))
            }
            var changes: [String] = []
            if let to {
                changes.append("translate “\(chat.title)” into \(to)")
            } else if let enabled {
                changes.append(enabled ? "translate “\(chat.title)” into \(current.to)" : "stop translating “\(chat.title)”")
            }
            if let tone {
                changes.append("use a \(tone) tone")
            }
            if let hideBar {
                changes.append(hideBar ? "hide the translate bar" : "show the translate bar")
            }
            return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.chatTranslation.actionsTranslateChat, text: L.chatTranslation.actionsWantsChanges(changes.joined(separator: ", ")), actionTitle: L.chatTranslation.actionsApply)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setChatTranslation(chat, enabled: to != nil ? true : enabled, to: to, tone: tone, hideBar: hideBar) {
                    return .failure(.failed(error))
                }
                let now = self.environment.chatTranslation(chat) ?? current
                return .success(["chat": chat.json].merging(now.json) { $1 })
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func chatTranslation(_ chat: LocalAgentChat) -> LocalAgentChatTranslation? {
        guard let peerId = peerId(chat), let signal = AppActions.perform(.localAgentChatTranslation, context, peerId) else {
            return nil
        }
        return wait(signal |> take(1), timeout: 10).flatMap { $0 }
    }

    func setChatTranslation(_ chat: LocalAgentChat, enabled: Bool?, to: String?, tone: String?, hideBar: Bool?) -> String? {
        guard let peerId = peerId(chat), let signal = AppActions.perform(.localAgentSetChatTranslation, context, (peerId, enabled, to, tone, hideBar)) else {
            return L.chatTranslation.actionsTranslationUnavailable
        }
        guard let applied = wait(signal |> take(1), timeout: 10) else {
            return L.chatTranslation.actionsChangeTimedOut
        }
        return applied ? nil : L.chatTranslation.actionsChatLanguageNotDetected
    }
}
