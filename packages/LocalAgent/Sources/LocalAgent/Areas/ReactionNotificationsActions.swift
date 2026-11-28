import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentReactionNotificationsEnvironment: AnyObject {
    func setReactionNotifications(messages: String?, stories: String?) -> String?
}

public extension LocalAgentReactionNotificationsEnvironment {
    func setReactionNotifications(messages: String?, stories: String?) -> String? {
        return "reaction notifications are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    static let reactionSources = ["nobody", "contacts", "everyone"]

    func performReactionNotifications(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "set_reaction_notifications" else {
            return nil
        }
        let messages = LocalAgentActionDispatcher.string(params["messages"])?.lowercased()
        let stories = LocalAgentActionDispatcher.string(params["stories"])?.lowercased()
        guard messages != nil || stories != nil else {
            return .failure(.invalid("messages or stories is required: nobody, contacts or everyone"))
        }
        for value in [messages, stories].compactMap({ $0 }) where !LocalAgentActionDispatcher.reactionSources.contains(value) {
            return .failure(.invalid("\(value) isn't one of nobody, contacts, everyone"))
        }
        let parts = [messages.map { L10n.reactionNotificationsActionsReactionsToYourMessagesFrom($0) }, stories.map { L10n.reactionNotificationsActionsReactionsToYourStoriesFrom($0) }].compactMap { $0 }.joined(separator: L10n.reactionNotificationsActionsAnd)
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.reactionNotificationsActionsChangeReactionNotifications, text: L10n.reactionNotificationsActionsChangeNotificationsInfo(parts), actionTitle: L10n.reactionNotificationsActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            if let problem = self.environment.setReactionNotifications(messages: messages, stories: stories) {
                return .failure(.failed(problem))
            }
            var result: [String: Any] = ["changed": true]
            if let messages {
                result["messages"] = messages
            }
            if let stories {
                result["stories"] = stories
            }
            return .success(result)
        }
    }
}

extension TelegramAgentEnvironment {
    func setReactionNotifications(messages: String?, stories: String?) -> String? {
        let parse: (String?) -> PeerReactionNotificationSettings.Sources? = { value in
            switch value {
            case "nobody"?:
                return .nobody
            case "contacts"?:
                return .contacts
            case "everyone"?:
                return .everyone
            default:
                return nil
            }
        }
        let update = updateGlobalNotificationSettingsInteractively(postbox: context.account.postbox) { current in
            var settings = current
            if let value = parse(messages) {
                settings.reactionSettings.messages = value
            }
            if let value = parse(stories) {
                settings.reactionSettings.stories = value
            }
            return settings
        }
        return wait(update) == nil ? L10n.reactionNotificationsActionsChangeTimedOut : nil
    }
}
