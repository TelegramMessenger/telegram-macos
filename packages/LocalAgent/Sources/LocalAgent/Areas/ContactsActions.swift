import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentContactsEnvironment: AnyObject {
    func addContact(_ user: LocalAgentChat, firstName: String, lastName: String, phone: String?) -> String?
    func deleteContact(_ user: LocalAgentChat) -> Bool
    func block(_ user: LocalAgentChat, blocked: Bool) -> Bool
    func blockedPeers(limit: Int) -> [LocalAgentChat]?
    func shareContact(_ user: LocalAgentChat, to chat: LocalAgentChat) -> String?
}

public extension LocalAgentContactsEnvironment {
    func addContact(_ user: LocalAgentChat, firstName: String, lastName: String, phone: String?) -> String? {
        return "contacts are not supported here"
    }

    func deleteContact(_ user: LocalAgentChat) -> Bool {
        return false
    }

    func block(_ user: LocalAgentChat, blocked: Bool) -> Bool {
        return false
    }

    func blockedPeers(limit: Int) -> [LocalAgentChat]? {
        return nil
    }

    func shareContact(_ user: LocalAgentChat, to chat: LocalAgentChat) -> String? {
        return "sharing contacts is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performContacts(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "send_contact":
            return chat(params, key: "user", permissions: permissions).flatMap { user in
                guard user.kind == .user || user.kind == .saved else {
                    return .failure(.invalid("user must be a person"))
                }
                return self.chat(params, permissions: permissions).flatMap { target in
                    self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.contactsActionsShareAContact, text: L10n.contactsActionsShareConfirmation(user.title, target.title), actionTitle: L10n.contactsActionsSend)).flatMap {
                        self.environment.shareContact(user, to: target).map { .failure(.failed($0)) } ?? .success(["sent": user.json, "to": target.json])
                    }
                }
            }
        case "add_contact":
            return chat(params, key: "user", permissions: permissions).flatMap { user in
                guard user.kind == .user else {
                    return .failure(.invalid(user.kind == .bot ? "bots can't be saved as contacts" : "user must be a person"))
                }
                guard let first = LocalAgentActionDispatcher.string(params["first_name"]), first.count <= 64 else {
                    return .failure(.invalid("first_name is required"))
                }
                let last = LocalAgentActionDispatcher.string(params["last_name"]) ?? ""
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.contactsActionsAddContact, text: L10n.contactsActionsAddConfirmation(user.title, first, last), actionTitle: L10n.contactsActionsAdd)).flatMap {
                    self.environment.addContact(user, firstName: first, lastName: last, phone: LocalAgentActionDispatcher.string(params["phone"])).map { .failure(.failed($0)) } ?? .success(["added": user.json])
                }
            }
        case "delete_contact":
            return chat(params, key: "user", permissions: permissions).flatMap { user in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.contactsActionsDeleteContact, text: L10n.contactsActionsDeleteConfirmation(user.title), actionTitle: L10n.contactsActionsDelete)).flatMap {
                    self.environment.deleteContact(user) ? .success(["deleted": user.json]) : .failure(.failed("could not delete the contact"))
                }
            }
        case "block_user":
            return chat(params, key: "user", permissions: permissions).flatMap { user in
                guard user.kind == .user || user.kind == .bot else {
                    return .failure(.invalid("only people and bots can be blocked"))
                }
                let blocked = !(params["unblock"] as? Bool ?? false)
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: blocked ? L10n.contactsActionsBlockTitle : L10n.contactsActionsUnblockTitle, text: L10n.contactsActionsBlockConfirmation(blocked ? L10n.contactsActionsBlockVerb : L10n.contactsActionsUnblockVerb, user.title), actionTitle: blocked ? L10n.contactsActionsBlock : L10n.contactsActionsUnblock)).flatMap {
                    self.environment.block(user, blocked: blocked) ? .success(["blocked": blocked, "user": user.json]) : .failure(.failed("could not change the block"))
                }
            }
        case "list_blocked":
            let limit = LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1 ... 200)
            return confirmIfNeeded(rule, request(L10n.contactsActionsSeeWhoYouBlocked)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let peers = self.environment.blockedPeers(limit: limit) else {
                    return .failure(.failed(L10n.contactsActionsBlockedListLoadFailed))
                }
                return .success(["blocked": peers.prefix(limit).map { chat -> [String: Any] in
                    var object = chat.json
                    object.removeValue(forKey: "unread")
                    return object
                }])
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func shareContact(_ user: LocalAgentChat, to chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(user), let peer = wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap({ $0 }) as? TelegramUser else {
            return L10n.contactsActionsUnknownUser
        }
        guard let phone = peer.phone, !phone.isEmpty else {
            return L10n.contactsActionsPhoneUnavailable(user.title)
        }
        let contact = TelegramMediaContact(firstName: peer.firstName ?? "", lastName: peer.lastName ?? "", phoneNumber: phone, peerId: peer.id, vCardData: nil)
        return enqueue(contact, to: chat, topic: nil) ? nil : L10n.contactsActionsSendFailed
    }

    func addContact(_ user: LocalAgentChat, firstName: String, lastName: String, phone: String?) -> String? {
        guard let peerId = peerId(user) else {
            return "unknown user"
        }
        let signal = context.engine.contacts.addContactInteractively(peerId: peerId, firstName: firstName, lastName: lastName, phoneNumber: phone ?? "", noteText: "", noteEntities: [], addToPrivacyExceptions: false)
        switch finish(signal, timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.contactsActionsAddRefused
        case .none:
            return "adding timed out"
        }
    }

    func deleteContact(_ user: LocalAgentChat) -> Bool {
        guard let peerId = peerId(user) else {
            return false
        }
        return finish(context.engine.contacts.deleteContactPeerInteractively(peerId: peerId), timeout: 20) != nil
    }

    func block(_ user: LocalAgentChat, blocked: Bool) -> Bool {
        guard let peerId = peerId(user) else {
            return false
        }
        return wait(context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peerId, isBlocked: blocked), timeout: 20) != nil
    }

    func blockedPeers(limit: Int) -> [LocalAgentChat]? {
        let account = context.account
        guard let blocked = makeOnMain({ BlockedPeersContext(account: account, subject: .blocked) }) else {
            return nil
        }
        guard let state = wait(blocked.state |> filter { !$0.isLoadingMore }, timeout: 20) else {
            return nil
        }
        let peers = state.peers.filter { agentCanSee($0.peerId) }.prefix(limit).compactMap { $0.peer.map { chat(from: $0, unread: nil) } }
        withExtendedLifetime(blocked) {}
        return peers
    }
}
