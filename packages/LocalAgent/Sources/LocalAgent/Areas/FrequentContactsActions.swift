import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentFrequentContactsEnvironment: AnyObject {
    func frequentContacts() -> [LocalAgentChat]??
    func setFrequentContactsEnabled(_ enabled: Bool) -> Bool
    func removeFrequentContact(_ chat: LocalAgentChat) -> Bool
}

public extension LocalAgentFrequentContactsEnvironment {
    func frequentContacts() -> [LocalAgentChat]?? {
        return nil
    }

    func setFrequentContactsEnabled(_ enabled: Bool) -> Bool {
        return false
    }

    func removeFrequentContact(_ chat: LocalAgentChat) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performFrequentContacts(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "frequent_contacts" else {
            return nil
        }
        guard let current = environment.frequentContacts() else {
            return .failure(.failed(L10n.frequentContactsActionsFrequentContactsLoadFailed))
        }
        if let enabled = params["enabled"] as? Bool, enabled != (current != nil) {
            let text = enabled ? L10n.frequentContactsActionsEnableFrequentContacts : L10n.frequentContactsActionsDisableFrequentContacts
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.frequentContactsActionsFrequentContacts, text: L10n.frequentContactsActionsChangeConfirmation(text), actionTitle: enabled ? L10n.frequentContactsActionsTurnOn : L10n.frequentContactsActionsTurnOff)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.setFrequentContactsEnabled(enabled) ? .success(["enabled": enabled]) : .failure(.failed(L10n.frequentContactsActionsChangeFrequentContactsFailed))
            }
        }
        guard let people = current else {
            return .success(["enabled": false, "note": "Frequent contacts are off. Pass enabled: true to turn them on."])
        }
        if params["remove"] != nil {
            return chat(params, key: "remove", permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard people.contains(where: { $0.id == chat.id }) else {
                    return .failure(.invalid(L10n.frequentContactsActionsContactNotFrequent(chat.title)))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.frequentContactsActionsFrequentContacts, text: L10n.frequentContactsActionsRemoveContactConfirmation(chat.title), actionTitle: L10n.frequentContactsActionsRemove)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.removeFrequentContact(chat) ? .success(["removed": chat.json]) : .failure(.failed(L10n.frequentContactsActionsRemoveContactFailed(chat.title)))
                }
            }
        }
        let visible = people.filter { !permissions.isBlocked($0) }
        return .success(["enabled": true, "count": visible.count, "people": visible.map { $0.json }])
    }
}

extension TelegramAgentEnvironment {
    func frequentContacts() -> [LocalAgentChat]?? {
        guard let recent = wait(context.engine.peers.recentPeers() |> take(1), timeout: 20) else {
            return nil
        }
        switch recent {
        case let .peers(peers):
            return .some(chats(from: peers))
        case .disabled:
            return .some(nil)
        }
    }

    func setFrequentContactsEnabled(_ enabled: Bool) -> Bool {
        return finish(context.engine.peers.updateRecentPeersEnabled(enabled: enabled), timeout: 20) != nil
    }

    func removeFrequentContact(_ chat: LocalAgentChat) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        return finish(context.engine.peers.removeRecentPeer(peerId: peerId), timeout: 20) != nil
    }
}
