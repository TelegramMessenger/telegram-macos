import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public protocol LocalAgentProfileOpenEnvironment: AnyObject {
    func openProfile(_ chat: LocalAgentChat, tab: String?) -> Bool
}

public extension LocalAgentProfileOpenEnvironment {
    func openProfile(_ chat: LocalAgentChat, tab: String?) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    public static let profileTabs = ["media", "files", "links", "music", "voice", "gifs", "members", "groups_in_common", "stories", "gifts", "polls"]

    func performOpenProfile(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "open_profile" else {
            return nil
        }
        let tab = LocalAgentActionDispatcher.string(params["tab"])?.lowercased()
        if let tab, !LocalAgentActionDispatcher.profileTabs.contains(tab) {
            return .failure(.invalid("tab is one of " + LocalAgentActionDispatcher.profileTabs.joined(separator: ", ")))
        }
        return chat(params, permissions: permissions).flatMap { chat in
            self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.profileOpen.actionsAgentRequest, text: L.profileOpen.actionsOpenProfileInfo(chat.title), actionTitle: L.profileOpen.actionsOpen)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard self.environment.openProfile(chat, tab: tab) else {
                    return .failure(.failed("could not open the profile"))
                }
                var result: [String: Any] = ["opened": chat.json]
                if let tab {
                    result["tab"] = tab
                }
                return .success(result)
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func openProfile(_ chat: LocalAgentChat, tab: String?) -> Bool {
        guard AppActions.isRegistered(.localAgentOpenProfile), let peerId = peerId(chat) else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            AppActions.perform(.localAgentOpenProfile, context, (peerId, tab))
        }
        return true
    }
}
