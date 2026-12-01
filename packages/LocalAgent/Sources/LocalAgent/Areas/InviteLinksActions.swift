import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentInviteLink: Equatable {
    public let link: String
    public let title: String?
    public let isPermanent: Bool
    public let needsApproval: Bool
    public let isRevoked: Bool
    public let expires: Int32?
    public let usageLimit: Int32?
    public let joined: Int
    public let requested: Int
    public let isSubscription: Bool

    public init(link: String, title: String? = nil, isPermanent: Bool = false, needsApproval: Bool = false, isRevoked: Bool = false, expires: Int32? = nil, usageLimit: Int32? = nil, joined: Int = 0, requested: Int = 0, isSubscription: Bool = false) {
        self.link = link
        self.title = title
        self.isPermanent = isPermanent
        self.needsApproval = needsApproval
        self.isRevoked = isRevoked
        self.expires = expires
        self.usageLimit = usageLimit
        self.joined = joined
        self.requested = requested
        self.isSubscription = isSubscription
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["link": link, "joined": joined]
        if let title, !title.isEmpty {
            object["title"] = title
        }
        if isPermanent {
            object["primary"] = true
        }
        if needsApproval {
            object["needs_approval"] = true
            object["pending_requests"] = requested
        }
        if isRevoked {
            object["revoked"] = true
        }
        if let expires, expires > 0 {
            object["expires"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(expires)))
            if TimeInterval(expires) < Date().timeIntervalSince1970 {
                object["expired"] = true
            }
        }
        if let usageLimit, usageLimit > 0 {
            object["usage_limit"] = Int(usageLimit)
        }
        if isSubscription {
            object["paid_subscription"] = true
        }
        return object
    }

    func matches(_ reference: String) -> Bool {
        let reference = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty else {
            return false
        }
        return link == reference || link.hasSuffix("/" + reference) || link.hasSuffix("/+" + reference) || (title?.lowercased() == reference.lowercased())
    }
}

public protocol LocalAgentInviteLinksEnvironment: AnyObject {
    func inviteLinks(_ chat: LocalAgentChat, revoked: Bool) -> (links: [LocalAgentInviteLink], total: Int)?
    func editInviteLink(_ chat: LocalAgentChat, link: String, title: String?, expireDate: Int32?, usageLimit: Int32?, approval: Bool?) -> Result<LocalAgentInviteLink, LocalAgentActionError>
    func revokeInviteLink(_ chat: LocalAgentChat, link: String) -> Result<LocalAgentInviteLink?, LocalAgentActionError>
    func deleteRevokedInviteLinks(_ chat: LocalAgentChat, link: String?) -> String?
    func inviteLinkJoins(_ chat: LocalAgentChat, link: String, limit: Int) -> [(user: LocalAgentChat, date: Int32)]?
}

public extension LocalAgentInviteLinksEnvironment {
    func inviteLinks(_ chat: LocalAgentChat, revoked: Bool) -> (links: [LocalAgentInviteLink], total: Int)? {
        return nil
    }

    func editInviteLink(_ chat: LocalAgentChat, link: String, title: String?, expireDate: Int32?, usageLimit: Int32?, approval: Bool?) -> Result<LocalAgentInviteLink, LocalAgentActionError> {
        return .failure(.failed("editing invite links is not supported here"))
    }

    func revokeInviteLink(_ chat: LocalAgentChat, link: String) -> Result<LocalAgentInviteLink?, LocalAgentActionError> {
        return .failure(.failed("revoking invite links is not supported here"))
    }

    func deleteRevokedInviteLinks(_ chat: LocalAgentChat, link: String?) -> String? {
        return "deleting invite links is not supported here"
    }

    func inviteLinkJoins(_ chat: LocalAgentChat, link: String, limit: Int) -> [(user: LocalAgentChat, date: Int32)]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    private func inviteLink(_ params: [String: Any], in chat: LocalAgentChat, revoked: Bool) -> Result<LocalAgentInviteLink, LocalAgentActionError> {
        guard let reference = LocalAgentActionDispatcher.string(params["link"]), !reference.isEmpty else {
            return .failure(.invalid("link is required; invite_links lists them"))
        }
        guard let links = environment.inviteLinks(chat, revoked: revoked)?.links else {
            return .failure(.failed(L10n.inviteLinksActionsInviteLinksLoadFailed(chat.title)))
        }
        guard let match = links.first(where: { $0.matches(reference) }) else {
            return .failure(.invalid("“\(chat.title)” has no \(revoked ? "revoked " : "")link \(reference); invite_links\(revoked ? " with revoked: true" : "") lists them"))
        }
        return .success(match)
    }

    func performInviteLinks(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "invite_links":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let revoked = params["revoked"] as? Bool ?? false
                return self.confirmIfNeeded(rule, self.request(L10n.inviteLinksActionsViewInviteLinks(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let found = self.environment.inviteLinks(chat, revoked: revoked) else {
                        return .failure(.failed(L10n.inviteLinksActionsInviteLinksLoadFailed(chat.title)))
                    }
                    return .success(["chat": chat.json, "revoked": revoked, "total": found.total, "links": found.links.map(\.json), "note": revoked ? "delete_invite_link removes revoked links for good." : "invite_link creates one; edit_invite_link changes name, expiry, limit or approval; revoke_invite_link stops one; invite_link_joins shows who joined."])
                }
            }
        case "edit_invite_link":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.inviteLink(params, in: chat, revoked: false).flatMap { link -> Result<Any, LocalAgentActionError> in
                    let title = LocalAgentActionDispatcher.string(params["title"])
                    if let title, title.count > 32 {
                        return .failure(.invalid("title is at most 32 characters"))
                    }
                    var expireDate: Int32?
                    if let hours = LocalAgentActionDispatcher.optionalInt(params["expire_hours"]) {
                        guard (0...(24 * 366)).contains(hours) else {
                            return .failure(.invalid("expire_hours is 1 to 8784, or 0 for never"))
                        }
                        expireDate = hours == 0 ? 0 : Int32(Date().timeIntervalSince1970) + Int32(hours * 3600)
                    }
                    var usageLimit: Int32?
                    if let limit = LocalAgentActionDispatcher.optionalInt(params["usage_limit"]) {
                        guard (0...99999).contains(limit) else {
                            return .failure(.invalid("usage_limit is 1 to 99999, or 0 for no limit"))
                        }
                        usageLimit = Int32(limit)
                    }
                    let approval = params["approval"] as? Bool
                    guard title != nil || expireDate != nil || usageLimit != nil || approval != nil else {
                        return .failure(.invalid("pass title, expire_hours, usage_limit or approval"))
                    }
                    if link.isPermanent && (title != nil || expireDate != nil || usageLimit != nil || approval != nil) {
                        return .failure(.invalid("the primary link can't be edited; revoke_invite_link replaces it with a new one"))
                    }
                    if approval == true && usageLimit.map({ $0 > 0 }) ?? (link.usageLimit.map { $0 > 0 } ?? false) {
                        return .failure(.invalid("a link that needs approval can't have a usage limit; pass usage_limit: 0 with approval: true"))
                    }
                    var changes: [String] = []
                    if let title {
                        changes.append(title.isEmpty ? "remove its name" : "name it “\(title)”")
                    }
                    if let hours = LocalAgentActionDispatcher.optionalInt(params["expire_hours"]) {
                        changes.append(hours == 0 ? "make it never expire" : "make it expire in \(hours) h")
                    }
                    if let usageLimit {
                        changes.append(usageLimit == 0 ? "remove the usage limit" : "limit it to \(usageLimit) people")
                    }
                    if let approval {
                        changes.append(approval ? "require admin approval to join" : "let people join without approval")
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.inviteLinksActionsEditInviteLinkTitle, text: L10n.inviteLinksActionsEditInviteLinkConfirmation(link.link, chat.title, changes.joined(separator: ", ")), actionTitle: L10n.inviteLinksActionsSave)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        self.environment.editInviteLink(chat, link: link.link, title: title, expireDate: expireDate, usageLimit: usageLimit, approval: approval).map { edited -> Any in
                            ["chat": chat.json, "link": edited.json]
                        }
                    }
                }
            }
        case "revoke_invite_link":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.inviteLink(params, in: chat, revoked: false).flatMap { link -> Result<Any, LocalAgentActionError> in
                    let text = link.isPermanent ? L10n.inviteLinksActionsReplacePrimaryLinkConfirmation(chat.title, link.link) : L10n.inviteLinksActionsRevokeLinkConfirmation(link.link, chat.title)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.inviteLinksActionsRevokeInviteLinkTitle, text: text, actionTitle: L10n.inviteLinksActionsRevoke)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        self.environment.revokeInviteLink(chat, link: link.link).map { replacement -> Any in
                            var result: [String: Any] = ["chat": chat.json, "revoked": link.link]
                            if let replacement {
                                result["new_primary_link"] = replacement.link
                            }
                            return result
                        }
                    }
                }
            }
        case "delete_invite_link":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let all = params["all_revoked"] as? Bool ?? false
                let target: Result<LocalAgentInviteLink?, LocalAgentActionError> = all ? .success(nil) : self.inviteLink(params, in: chat, revoked: true).map { Optional($0) }
                return target.flatMap { link -> Result<Any, LocalAgentActionError> in
                    let text = link.map { L10n.inviteLinksActionsDeleteRevokedLinkConfirmation($0.link, chat.title) } ?? L10n.inviteLinksActionsDeleteAllRevokedLinksConfirmation(chat.title)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.inviteLinksActionsDeleteInviteLinkTitle, text: text, actionTitle: L10n.inviteLinksActionsDelete)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.deleteRevokedInviteLinks(chat, link: link?.link) {
                            return .failure(.failed(error))
                        }
                        return .success(["chat": chat.json, "deleted": link?.link ?? "all revoked links"])
                    }
                }
            }
        case "invite_link_joins":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let revoked = params["revoked"] as? Bool ?? false
                return self.inviteLink(params, in: chat, revoked: revoked).flatMap { link -> Result<Any, LocalAgentActionError> in
                    let limit = LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1...200)
                    return self.confirmIfNeeded(rule, self.request(L10n.inviteLinksActionsViewJoinedMembers(chat.title, link.link))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        guard let joins = self.environment.inviteLinkJoins(chat, link: link.link, limit: limit) else {
                            return .failure(.failed(L10n.inviteLinksActionsJoinedMembersLoadFailed))
                        }
                        let formatter = ISO8601DateFormatter()
                        let people = joins.filter { !permissions.isBlocked($0.user) }.map { join -> [String: Any] in
                            var object = join.user.json
                            object["joined"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(join.date)))
                            return object
                        }
                        return .success(["chat": chat.json, "link": link.json, "people": people])
                    }
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func inviteLink(_ invitation: ExportedInvitation) -> LocalAgentInviteLink? {
        guard case let .link(link, title, isPermanent, requestApproval, isRevoked, _, _, _, expireDate, usageLimit, count, requestedCount, pricing) = invitation else {
            return nil
        }
        return LocalAgentInviteLink(link: link, title: title, isPermanent: isPermanent, needsApproval: requestApproval, isRevoked: isRevoked, expires: expireDate, usageLimit: usageLimit, joined: Int(count ?? 0), requested: Int(requestedCount ?? 0), isSubscription: pricing != nil)
    }

    private func exportedInvitations(_ peerId: PeerId, revoked: Bool) -> ExportedInvitations? {
        return wait(context.engine.peers.direct_peerExportedInvitations(peerId: peerId, revoked: revoked, adminId: context.peerId), timeout: 15).flatMap { $0 }
    }

    private func exportedInvitation(_ peerId: PeerId, link: String, revoked: Bool) -> ExportedInvitation? {
        return exportedInvitations(peerId, revoked: revoked)?.list?.first { $0.link == link }
    }

    func inviteLinks(_ chat: LocalAgentChat, revoked: Bool) -> (links: [LocalAgentInviteLink], total: Int)? {
        guard let peerId = peerId(chat), let found = exportedInvitations(peerId, revoked: revoked) else {
            return nil
        }
        let links = (found.list ?? []).compactMap(inviteLink)
        return (links, max(Int(found.totalCount), links.count))
    }

    func editInviteLink(_ chat: LocalAgentChat, link: String, title: String?, expireDate: Int32?, usageLimit: Int32?, approval: Bool?) -> Result<LocalAgentInviteLink, LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed(L10n.inviteLinksActionsChatUnavailable))
        }
        var failed = false
        let signal = context.engine.peers.editPeerExportedInvitation(peerId: peerId, link: link, title: title, expireDate: expireDate, usageLimit: usageLimit, requestNeeded: approval) |> `catch` { _ -> Signal<ExportedInvitation?, NoError> in
            failed = true
            return .single(nil)
        }
        guard let result = wait(signal, timeout: 15) else {
            return .failure(.failed(L10n.inviteLinksActionsRequestTimedOut))
        }
        guard !failed, let edited = result.flatMap(inviteLink) else {
            return .failure(.failed(L10n.inviteLinksActionsEditLinkFailed))
        }
        return .success(edited)
    }

    func revokeInviteLink(_ chat: LocalAgentChat, link: String) -> Result<LocalAgentInviteLink?, LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed(L10n.inviteLinksActionsChatUnavailable))
        }
        var failed = false
        let signal = context.engine.peers.revokePeerExportedInvitation(peerId: peerId, link: link) |> `catch` { _ -> Signal<RevokeExportedInvitationResult?, NoError> in
            failed = true
            return .single(nil)
        }
        guard let result = wait(signal, timeout: 15) else {
            return .failure(.failed(L10n.inviteLinksActionsRequestTimedOut))
        }
        guard !failed else {
            return .failure(.failed(L10n.inviteLinksActionsRevokeLinkFailed))
        }
        if case let .some(.replace(_, replacement)) = result {
            return .success(inviteLink(replacement))
        }
        return .success(nil)
    }

    func deleteRevokedInviteLinks(_ chat: LocalAgentChat, link: String?) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.inviteLinksActionsChatUnavailable
        }
        guard let link else {
            let signal = context.engine.peers.deleteAllRevokedPeerExportedInvitations(peerId: peerId, adminId: context.peerId) |> map { _ in () } |> then(.single(()))
            return wait(signal, timeout: 15) == nil ? L10n.inviteLinksActionsDeleteLinksTimedOut : nil
        }
        switch finish(context.engine.peers.deletePeerExportedInvitation(peerId: peerId, link: link), timeout: 15) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.inviteLinksActionsDeleteLinkFailed
        case .none:
            return L10n.inviteLinksActionsDeleteLinkTimedOut
        }
    }

    func inviteLinkJoins(_ chat: LocalAgentChat, link: String, limit: Int) -> [(user: LocalAgentChat, date: Int32)]? {
        guard let peerId = peerId(chat), let invitation = exportedInvitation(peerId, link: link, revoked: false) ?? exportedInvitation(peerId, link: link, revoked: true) else {
            return nil
        }
        guard let importers = makeOnMain({ self.context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: invitation, requested: false)) }) else {
            return nil
        }
        guard var state = wait(importers.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore } |> take(1), timeout: 15) else {
            return nil
        }
        while state.importers.count < limit && state.canLoadMore {
            onMain { importers.loadMore() }
            guard let next = wait(importers.state |> filter { !$0.isLoadingMore && ($0.importers.count > state.importers.count || !$0.canLoadMore) } |> take(1), timeout: 15) else {
                break
            }
            state = next
        }
        withExtendedLifetime(importers) {}
        return state.importers.prefix(limit).compactMap { importer in
            importer.peer.peer.map { (self.chat(from: $0, unread: nil), importer.date) }
        }
    }
}
