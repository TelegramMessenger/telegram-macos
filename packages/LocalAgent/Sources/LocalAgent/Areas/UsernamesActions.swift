import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentUsername: Equatable {
    public let name: String
    public let active: Bool
    public let editable: Bool

    public init(name: String, active: Bool, editable: Bool) {
        self.name = name
        self.active = active
        self.editable = editable
    }

    var json: [String: Any] {
        return ["username": "@" + name, "active": active, "editable": editable]
    }
}

public protocol LocalAgentUsernamesEnvironment: AnyObject {
    func usernames(_ owner: LocalAgentChat?) -> Result<[LocalAgentUsername], LocalAgentActionError>
    func setUsernameActive(_ owner: LocalAgentChat?, name: String, active: Bool) -> String?
    func reorderUsernames(_ owner: LocalAgentChat?, names: [String]) -> String?
}

public extension LocalAgentUsernamesEnvironment {
    func usernames(_ owner: LocalAgentChat?) -> Result<[LocalAgentUsername], LocalAgentActionError> {
        return .failure(.failed(L.usernamesActions.usernamesCanTBeReadHere))
    }

    func setUsernameActive(_ owner: LocalAgentChat?, name: String, active: Bool) -> String? {
        return L.usernamesActions.usernamesCanTBeChangedHere
    }

    func reorderUsernames(_ owner: LocalAgentChat?, names: [String]) -> String? {
        return L.usernamesActions.usernamesCanTBeChangedHere
    }
}

extension LocalAgentActionDispatcher {
    static func bareUsername(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
    }

    static func reordered(_ current: [LocalAgentUsername], first names: [String]) -> [String] {
        var ordered: [String] = []
        for name in names {
            if let match = current.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }), !ordered.contains(match.name) {
                ordered.append(match.name)
            }
        }
        return ordered + current.map(\.name).filter { !ordered.contains($0) }
    }

    private func usernameOwner(_ params: [String: Any], permissions: LocalAgentPermissions) -> Result<LocalAgentChat?, LocalAgentActionError> {
        guard let reference = LocalAgentActionDispatcher.string(params["chat"]), !reference.isEmpty, reference.lowercased() != "me" else {
            return .success(nil)
        }
        return chat(params, permissions: permissions).flatMap { chat -> Result<LocalAgentChat?, LocalAgentActionError> in
            switch chat.kind {
            case .saved:
                return .success(nil)
            case .bot, .group, .channel:
                return .success(chat)
            default:
                return .failure(.invalid("usernames belong to you, a bot you own, or a group or channel you own; “\(chat.title)” is none of these"))
            }
        }
    }

    func performUsernames(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "usernames" else {
            return nil
        }
        return usernameOwner(params, permissions: permissions).flatMap { owner -> Result<Any, LocalAgentActionError> in
            let whose = owner.map { "“\($0.title)”" } ?? L.usernamesActions.you
            return self.environment.usernames(owner).flatMap { current -> Result<Any, LocalAgentActionError> in
                let ownerJSON: Any = owner?.json ?? "me"
                let activate = LocalAgentActionDispatcher.string(params["activate"]).map(LocalAgentActionDispatcher.bareUsername)
                let deactivate = LocalAgentActionDispatcher.string(params["deactivate"]).map(LocalAgentActionDispatcher.bareUsername)
                let order = (params["order"] as? [Any])?.compactMap { ($0 as? String).map(LocalAgentActionDispatcher.bareUsername) }
                if let name = activate ?? deactivate {
                    let active = activate != nil
                    guard let username = current.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                        return .failure(.invalid("@\(name) is not one of \(whose == L.usernamesActions.you ? "your" : whose + "'s") usernames; usernames without activate lists them"))
                    }
                    if username.active == active {
                        return .success(["owner": ownerJSON, "username": "@" + username.name, "active": active, "changed": false])
                    }
                    let text = active ? L.usernamesActions.turnOnForItWill(username.name, whose, whose == L.usernamesActions.you ? L.usernamesActions.yourProfile : whose) : L.usernamesActions.turnOffForItStays(username.name, whose)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: active ? L.usernamesActions.showUsername : L.usernamesActions.hideUsername, text: text, actionTitle: active ? L.usernamesActions.show : L.usernamesActions.hide)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.setUsernameActive(owner, name: username.name, active: active) {
                            return .failure(.failed(error))
                        }
                        return .success(["owner": ownerJSON, "username": "@" + username.name, "active": active, "changed": true])
                    }
                }
                if let order {
                    guard !order.isEmpty else {
                        return .failure(.invalid("order lists usernames in the order to show them"))
                    }
                    if let unknown = order.first(where: { name in !current.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }) {
                        return .failure(.invalid("@\(unknown) is not one of the usernames; usernames without order lists them"))
                    }
                    let names = LocalAgentActionDispatcher.reordered(current, first: order)
                    if names == current.map(\.name) {
                        return .success(["owner": ownerJSON, "order": names.map { "@" + $0 }, "changed": false])
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.usernamesActions.reorderUsernames, text: L.usernamesActions.showUsernamesInThisOrder(whose == L.usernamesActions.you ? L.usernamesActions.your : whose + "'s", names.map { "@" + $0 }.joined(separator: ", ")), actionTitle: L.usernamesActions.reorder)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.reorderUsernames(owner, names: names) {
                            return .failure(.failed(error))
                        }
                        return .success(["owner": ownerJSON, "order": names.map { "@" + $0 }, "changed": true])
                    }
                }
                return .success(["owner": ownerJSON, "usernames": current.map(\.json), "note": L.usernamesActions.setUsernameChangesTheEditableOneCollectibleOnesCanBe])
            }
        }
    }
}

extension TelegramAgentEnvironment {
    private func usernameDomain(_ owner: LocalAgentChat?) -> (domain: AddressNameDomain, peerId: PeerId)? {
        guard let owner else {
            return (AddressNameDomain.account, context.peerId)
        }
        guard let peerId = peerId(owner) else {
            return nil
        }
        let domain: AddressNameDomain = owner.kind == .bot ? .bot(peerId) : .peer(peerId)
        return (domain, peerId)
    }

    private func loadedUsernames(_ peerId: PeerId) -> [TelegramPeerUsername]? {
        return wait(context.account.postbox.transaction { transaction -> [TelegramPeerUsername]? in
            return transaction.getPeer(peerId)?.usernames
        }).flatMap { $0 }
    }

    func usernames(_ owner: LocalAgentChat?) -> Result<[LocalAgentUsername], LocalAgentActionError> {
        guard let target = usernameDomain(owner) else {
            return .failure(.invalid("unknown chat"))
        }
        guard let list = loadedUsernames(target.peerId) else {
            return .failure(.failed(L.usernamesActions.usernamesDidnTLoadTryAgain))
        }
        return .success(list.map { (username: TelegramPeerUsername) -> LocalAgentUsername in
            LocalAgentUsername(name: username.username, active: username.flags.contains(TelegramPeerUsername.Flags.isActive), editable: username.flags.contains(TelegramPeerUsername.Flags.isEditable))
        })
    }

    func setUsernameActive(_ owner: LocalAgentChat?, name: String, active: Bool) -> String? {
        guard let target = usernameDomain(owner) else {
            return "unknown chat"
        }
        let signal: Signal<ToggleAddressNameActiveError?, NoError> = context.engine.peers.toggleAddressNameActive(domain: target.domain, name: name, active: active)
            |> map { _ -> ToggleAddressNameActiveError? in
                return nil
            }
            |> `catch` { error -> Signal<ToggleAddressNameActiveError?, NoError> in
                return .single(error)
            }
        guard let outcome = wait(signal |> take(1), timeout: 20) else {
            return L.usernamesActions.telegramDidnTAnswerTryAgain
        }
        switch outcome {
        case .none:
            return nil
        case .activeLimitReached?:
            return L.usernamesActions.tooManyUsernamesAreShownAlreadyHideOneFirst
        case .generic?:
            return L.usernamesActions.telegramDidnTChangeOnlyTheOwnerCan(name)
        }
    }

    func reorderUsernames(_ owner: LocalAgentChat?, names: [String]) -> String? {
        guard let target = usernameDomain(owner) else {
            return "unknown chat"
        }
        guard let list = loadedUsernames(target.peerId) else {
            return L.usernamesActions.usernamesDidnTLoadTryAgain
        }
        let ordered = names.compactMap { name in list.first { $0.username == name } }
        let signal: Signal<Bool, NoError> = context.engine.peers.reorderAddressNames(domain: target.domain, names: ordered)
            |> map { _ -> Bool in
                return true
            }
            |> `catch` { _ -> Signal<Bool, NoError> in
                return .single(false)
            }
        guard let done = wait(signal |> take(1), timeout: 20) else {
            return L.usernamesActions.telegramDidnTAnswerTryAgain
        }
        return done ? nil : L.usernamesActions.telegramDidnTReorderTheUsernamesOnlyTheOwnerCan
    }
}
