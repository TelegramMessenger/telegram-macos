import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentPrivacyExceptions: Equatable {
    public var audience: String
    public var allow: [LocalAgentChat]
    public var deny: [LocalAgentChat]

    public init(audience: String, allow: [LocalAgentChat], deny: [LocalAgentChat]) {
        self.audience = audience
        self.allow = allow
        self.deny = deny
    }

    var json: [String: Any] {
        var object: [String: Any] = ["audience": audience]
        if audience != "everybody" {
            object["always_allow"] = allow.map { $0.json }
        }
        if audience != "nobody" {
            object["never_allow"] = deny.map { $0.json }
        }
        return object
    }
}

public protocol LocalAgentPrivacyExceptionsEnvironment: AnyObject {
    func privacyExceptions(_ key: String) -> LocalAgentPrivacyExceptions?
    func setPrivacyExceptions(_ key: String, _ exceptions: LocalAgentPrivacyExceptions) -> String?
}

public extension LocalAgentPrivacyExceptionsEnvironment {
    func privacyExceptions(_ key: String) -> LocalAgentPrivacyExceptions? {
        return nil
    }

    func setPrivacyExceptions(_ key: String, _ exceptions: LocalAgentPrivacyExceptions) -> String? {
        return "privacy exceptions are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performPrivacyExceptions(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "privacy_exceptions" else {
            return nil
        }
        guard let key = LocalAgentActionDispatcher.string(params["setting"]), let label = LocalAgentActionDispatcher.privacyKeys[key] else {
            return .failure(.invalid("setting is one of \(LocalAgentActionDispatcher.privacyKeys.keys.sorted().joined(separator: ", "))"))
        }
        guard let current = environment.privacyExceptions(key) else {
            return .failure(.failed(L10n.privacyExceptionsActionsPrivacyLoadFailed))
        }
        return chats(params, key: "always_allow", permissions: permissions).flatMap { allow in
            self.chats(params, key: "never_allow", permissions: permissions).flatMap { deny in
                self.chats(params, key: "remove", permissions: permissions).flatMap { remove -> Result<Any, LocalAgentActionError> in
                    if let wrong = (allow + deny).first(where: { $0.kind != .user && $0.kind != .group }) {
                        return .failure(.invalid(L10n.privacyExceptionsActionsInvalidException(wrong.title)))
                    }
                    if !allow.isEmpty, current.audience == "everybody" {
                        return .failure(.invalid(L10n.privacyExceptionsActionsEverybodyAlreadyAllowed(label)))
                    }
                    if !deny.isEmpty, current.audience == "nobody" {
                        return .failure(.invalid(L10n.privacyExceptionsActionsNobodyAlreadyDenied(label)))
                    }
                    let dropping = Set(remove.map { $0.id } + allow.map { $0.id } + deny.map { $0.id })
                    var updated = current
                    updated.allow = current.allow.filter { !dropping.contains($0.id) } + allow
                    updated.deny = current.deny.filter { !dropping.contains($0.id) } + deny
                    guard updated.allow.map({ $0.id }) != current.allow.map({ $0.id }) || updated.deny.map({ $0.id }) != current.deny.map({ $0.id }) else {
                        return .success(current.json.merging(["setting": key, "note": "Pass always_allow, never_allow or remove with people or groups to change the exceptions."]) { value, _ in value })
                    }
                    var changes: [String] = []
                    if !allow.isEmpty {
                        changes.append(L10n.privacyExceptionsActionsAlwaysLet + allow.map { $0.title }.joined(separator: ", "))
                    }
                    if !deny.isEmpty {
                        changes.append(L10n.privacyExceptionsActionsNeverLet + deny.map { $0.title }.joined(separator: ", "))
                    }
                    let cleared = (current.allow + current.deny).filter { chat in remove.contains { $0.id == chat.id } }
                    if !cleared.isEmpty {
                        changes.append(L10n.privacyExceptionsActionsDropTheExceptionFor + cleared.map { $0.title }.joined(separator: ", "))
                    }
                    let text = changes.isEmpty ? L10n.privacyExceptionsActionsChangeExceptionsInfoChangeWhoCan(label) : L10n.privacyExceptionsActionsChangeExceptionsInfo + changes.joined(separator: "; ") + L10n.privacyExceptionsActionsPrivacyAction(label)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.privacyExceptionsActionsChangePrivacyExceptions, text: text, actionTitle: L10n.privacyExceptionsActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        self.environment.setPrivacyExceptions(key, updated).map { .failure(.failed($0)) } ?? .success(updated.json.merging(["setting": key]) { value, _ in value })
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    static func privacyRule(_ key: String, in settings: AccountPrivacySettings) -> (SelectivePrivacySettings, UpdateSelectiveAccountPrivacySettingsType)? {
        switch key {
        case "phone_number": return (settings.phoneNumber, .phoneNumber)
        case "last_seen": return (settings.presence, .presence)
        case "profile_photo": return (settings.profilePhoto, .profilePhoto)
        case "bio": return (settings.bio, .bio)
        case "birthday": return (settings.birthday, .birthday)
        case "forwards": return (settings.forwards, .forwards)
        case "calls": return (settings.voiceCalls, .voiceCalls)
        case "voice_messages": return (settings.voiceMessages, .voiceMessages)
        case "group_invites": return (settings.groupInvitations, .groupInvitations)
        default: return nil
        }
    }

    private func exceptionChats(_ peers: [PeerId: SelectivePrivacyPeer]) -> [LocalAgentChat] {
        return peers.values.filter { self.agentCanSee($0.peer.id) }.map { self.chat(from: $0.peer, unread: nil) }.sorted { $0.title < $1.title }
    }

    func privacyExceptions(_ key: String) -> LocalAgentPrivacyExceptions? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20), let (current, _) = TelegramAgentEnvironment.privacyRule(key, in: settings) else {
            return nil
        }
        switch current {
        case let .enableEveryone(disabled):
            return LocalAgentPrivacyExceptions(audience: "everybody", allow: [], deny: exceptionChats(disabled))
        case let .enableContacts(enabled, disabled, _, _):
            return LocalAgentPrivacyExceptions(audience: "contacts", allow: exceptionChats(enabled), deny: exceptionChats(disabled))
        case let .disableEveryone(enabled, _, _, _):
            return LocalAgentPrivacyExceptions(audience: "nobody", allow: exceptionChats(enabled), deny: [])
        }
    }

    func setPrivacyExceptions(_ key: String, _ exceptions: LocalAgentPrivacyExceptions) -> String? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20), let (current, type) = TelegramAgentEnvironment.privacyRule(key, in: settings) else {
            return L10n.privacyExceptionsActionsPrivacyUnavailable
        }
        let ids = (exceptions.allow + exceptions.deny).compactMap { peerId($0) }
        let peers = wait(context.account.postbox.transaction { transaction -> [PeerId: Peer] in
            var found: [PeerId: Peer] = [:]
            for id in ids {
                if let peer = transaction.getPeer(id) {
                    found[id] = peer
                }
            }
            return found
        }) ?? [:]
        let selective: ([LocalAgentChat]) -> [PeerId: SelectivePrivacyPeer] = { chats in
            var result: [PeerId: SelectivePrivacyPeer] = [:]
            for chat in chats {
                if let id = self.peerId(chat), let peer = peers[id] {
                    result[id] = SelectivePrivacyPeer(peer: peer, participantCount: nil)
                }
            }
            return result
        }
        let unseen: ([PeerId: SelectivePrivacyPeer]) -> [PeerId: SelectivePrivacyPeer] = { peers in
            return peers.filter { !self.agentCanSee($0.key) }
        }
        let keptAllow: [PeerId: SelectivePrivacyPeer]
        let keptDeny: [PeerId: SelectivePrivacyPeer]
        switch current {
        case let .enableEveryone(disabled):
            keptAllow = [:]
            keptDeny = unseen(disabled)
        case let .enableContacts(enabled, disabled, _, _):
            keptAllow = unseen(enabled)
            keptDeny = unseen(disabled)
        case let .disableEveryone(enabled, _, _, _):
            keptAllow = unseen(enabled)
            keptDeny = [:]
        }
        let allow = selective(exceptions.allow).merging(keptAllow, uniquingKeysWith: { current, _ in current })
        let deny = selective(exceptions.deny).merging(keptDeny, uniquingKeysWith: { current, _ in current })
        let next: SelectivePrivacySettings
        switch current {
        case .enableEveryone:
            next = .enableEveryone(disableFor: deny)
        case let .enableContacts(_, _, premium, bots):
            next = .enableContacts(enableFor: allow, disableFor: deny, enableForPremium: premium, enableForBots: bots)
        case let .disableEveryone(_, closeFriends, premium, bots):
            next = .disableEveryone(enableFor: allow, enableForCloseFriends: closeFriends, enableForPremium: premium, enableForBots: bots)
        }
        let done = context.engine.privacy.updateSelectiveAccountPrivacySettings(type: type, settings: next) |> map { true }
        return wait(done, timeout: 20) == nil ? L10n.privacyExceptionsActionsSaveFailed : nil
    }
}
