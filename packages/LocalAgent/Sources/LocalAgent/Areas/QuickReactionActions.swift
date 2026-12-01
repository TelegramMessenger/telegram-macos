import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentQuickReactionEnvironment: AnyObject {
    func quickReaction() -> (current: String?, available: [String])?
    func setQuickReaction(_ emoji: String) -> String?
}

public extension LocalAgentQuickReactionEnvironment {
    func quickReaction() -> (current: String?, available: [String])? {
        return nil
    }

    func setQuickReaction(_ emoji: String) -> String? {
        return "the quick reaction is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performQuickReaction(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "quick_reaction" else {
            return nil
        }
        guard let state = environment.quickReaction() else {
            return .failure(.failed(L10n.quickReactionActionsReactionsLoadFailed))
        }
        guard let wanted = LocalAgentActionDispatcher.string(params["emoji"])?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty else {
            return .success(["current": state.current ?? "a custom emoji", "available": state.available, "note": "Pass emoji to change the reaction a double-click sends."])
        }
        guard let emoji = state.available.first(where: { LocalAgentActionDispatcher.sameEmoji($0, wanted) }) else {
            return .failure(.invalid("emoji is one of: \(state.available.joined(separator: " "))"))
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.quickReactionActionsChangeTheQuickReaction, text: L10n.quickReactionActionsChangeQuickReactionInfo(emoji), actionTitle: L10n.quickReactionActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.setQuickReaction(emoji).map { .failure(.failed($0)) } ?? .success(["quick_reaction": emoji])
        }
    }
}

extension TelegramAgentEnvironment {
    func quickReaction() -> (current: String?, available: [String])? {
        guard let reactions = wait(context.engine.stickers.availableReactions() |> take(1), timeout: 15).flatMap({ $0 }) else {
            return nil
        }
        let premium = context.isPremium
        let available = reactions.reactions.filter { $0.isEnabled && (premium || !$0.isPremium) }.compactMap { reaction -> String? in
            if case let .builtin(emoji) = reaction.value {
                return emoji
            }
            return nil
        }
        let settings = wait(context.account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.reactionSettings)?.get(ReactionSettings.self) }).flatMap { $0 } ?? ReactionSettings.default
        var current: String?
        if case let .builtin(emoji) = settings.quickReaction {
            current = emoji
        }
        return (current, available)
    }

    func setQuickReaction(_ emoji: String) -> String? {
        return wait(context.engine.stickers.updateQuickReaction(reaction: .builtin(emoji)) |> map { _ -> Void in } |> then(.single(Void())) |> take(1), timeout: 15) == nil ? L10n.quickReactionActionsChangeTimedOut : nil
    }
}
