import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentStealthMode: Equatable {
    public var activeUntil: Int32?
    public var cooldownUntil: Int32?
    public var premium: Bool

    public init(activeUntil: Int32?, cooldownUntil: Int32?, premium: Bool) {
        self.activeUntil = activeUntil
        self.cooldownUntil = cooldownUntil
        self.premium = premium
    }

    func json(now: Int32) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        var object: [String: Any] = ["active": (activeUntil ?? 0) > now, "premium": premium]
        if let activeUntil, activeUntil > now {
            object["active_until"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(activeUntil)))
        }
        if let cooldownUntil, cooldownUntil > now {
            object["available_again"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(cooldownUntil)))
        }
        return object
    }
}

public protocol LocalAgentStoryStealthEnvironment: AnyObject {
    func stealthMode() -> LocalAgentStealthMode?
    func enableStealthMode() -> Bool
}

public extension LocalAgentStoryStealthEnvironment {
    func stealthMode() -> LocalAgentStealthMode? {
        return nil
    }

    func enableStealthMode() -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performStoryStealth(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "story_stealth" else {
            return nil
        }
        let now = Int32(Date().timeIntervalSince1970)
        guard let state = environment.stealthMode() else {
            return .failure(.failed(L10n.storyStealthActionsTheStorySettingsDidnTLoadTryAgain))
        }
        guard params["enable"] as? Bool == true else {
            return .success(state.json(now: now).merging(["note": "Pass enable: true to hide the user from story viewer lists: the last 5 minutes and the next 25 minutes."]) { value, _ in value })
        }
        guard state.premium else {
            return .failure(.failed(L10n.storyStealthActionsStealthModeNeedsTelegramPremium))
        }
        if let activeUntil = state.activeUntil, activeUntil > now {
            return .success(state.json(now: now).merging(["note": "Stealth mode is already on."]) { value, _ in value })
        }
        if let cooldownUntil = state.cooldownUntil, cooldownUntil > now {
            return .failure(.failed(L10n.storyStealthActionsStealthModeWasUsedRecentlyItCanBeTurnedOn(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(cooldownUntil))))))
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.storyStealthActionsStealthModeTitle, text: L10n.storyStealthActionsEnableStealthMode, actionTitle: L10n.storyStealthActionsTurnOn)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard self.environment.enableStealthMode() else {
                return .failure(.failed(L10n.storyStealthActionsTelegramDidnTTurnOnStealthModeTryAgain))
            }
            return .success((self.environment.stealthMode() ?? state).json(now: now))
        }
    }
}

extension TelegramAgentEnvironment {
    func stealthMode() -> LocalAgentStealthMode? {
        guard let config = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState()), timeout: 20) else {
            return nil
        }
        let premium = wait(context.account.postbox.transaction { ($0.getPeer(self.context.peerId) as? TelegramUser)?.isPremium ?? false }) ?? false
        return LocalAgentStealthMode(activeUntil: config.stealthModeState.activeUntilTimestamp, cooldownUntil: config.stealthModeState.cooldownUntilTimestamp, premium: premium)
    }

    func enableStealthMode() -> Bool {
        return finish(context.engine.messages.enableStoryStealthMode(), timeout: 20) != nil
    }
}
