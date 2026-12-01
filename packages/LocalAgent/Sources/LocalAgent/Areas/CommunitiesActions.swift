import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LocalAgentCommunityEdit: Equatable {
    case create(title: String, chat: LocalAgentChat, visible: Bool)
    case link(community: LocalAgentChat, chat: LocalAgentChat, visible: Bool)
    case unlink(community: LocalAgentChat, chat: LocalAgentChat)
    case collapse(community: LocalAgentChat, collapsed: Bool)
}

public protocol LocalAgentCommunitiesEnvironment: AnyObject {
    func communities() -> [LocalAgentChat]?
    func communityChats(_ community: LocalAgentChat) -> [(chat: LocalAgentChat, visible: Bool?)]?
    func editCommunity(_ edit: LocalAgentCommunityEdit) -> Result<LocalAgentChat?, LocalAgentActionError>
}

public extension LocalAgentCommunitiesEnvironment {
    func communities() -> [LocalAgentChat]? {
        return nil
    }

    func communityChats(_ community: LocalAgentChat) -> [(chat: LocalAgentChat, visible: Bool?)]? {
        return nil
    }

    func editCommunity(_ edit: LocalAgentCommunityEdit) -> Result<LocalAgentChat?, LocalAgentActionError> {
        return .failure(.failed("communities are not supported here"))
    }
}

extension LocalAgentActionDispatcher {
    func performCommunities(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "communities" else {
            return nil
        }
        let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "list"
        guard ["list", "chats", "create", "link", "unlink", "collapse", "requests", "approve", "decline"].contains(operation) else {
            return .failure(.invalid("action is list, chats, create, link, unlink, collapse, requests, approve or decline"))
        }
        guard let joined = environment.communities() else {
            return .failure(.failed(L10n.communitiesActionsLoadFailed))
        }
        func community() -> Result<LocalAgentChat, LocalAgentActionError> {
            let wanted = LocalAgentActionDispatcher.string(params["community"]).map { "\($0)".lowercased() } ?? ""
            guard let found = joined.first(where: { $0.id == wanted || $0.title.lowercased() == wanted || $0.username?.lowercased() == wanted.trimmingCharacters(in: CharacterSet(charactersIn: "@")) }) else {
                return .failure(.invalid("community is the id or title of one of yours: " + (joined.isEmpty ? "you're in none" : joined.map(\.title).joined(separator: ", "))))
            }
            return .success(found)
        }
        let visible = params["visible"] as? Bool ?? true
        if ["requests", "approve", "decline"].contains(operation) {
            return community().flatMap { found in
                self.performCommunityRequests(operation, community: found, params: params, rule: rule, permissions: permissions)
            }
        }
        switch operation {
        case "list":
            return confirmIfNeeded(rule, request(L10n.communitiesActionsViewCommunities)).flatMap { () -> Result<Any, LocalAgentActionError> in
                .success(["communities": joined.filter { !permissions.isBlocked($0) }.map(\.json), "note": "chats with community lists its groups and channels."])
            }
        case "chats":
            return community().flatMap { found in
                self.confirmIfNeeded(rule, self.request(L10n.communitiesActionsViewChats(found.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let chats = self.environment.communityChats(found) else {
                        return .failure(.failed(L10n.communitiesActionsChatsLoadFailed))
                    }
                    return .success(["community": found.json, "chats": chats.filter { !permissions.isBlocked($0.chat) }.map { item -> [String: Any] in
                        var object = item.chat.json
                        if let visible = item.visible {
                            object["visible"] = visible
                        }
                        return object
                    }])
                }
            }
        case "create":
            let title = LocalAgentActionDispatcher.string(params["title"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else {
                return .failure(.invalid("title is the community's name"))
            }
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.communitiesActionsCreateCommunity, text: L10n.communitiesActionsCreateConfirmation(title, chat.title, visible ? L10n.communitiesActionsVisibleToMembers : ""), actionTitle: L10n.communitiesActionsCreate)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.editCommunity(.create(title: title, chat: chat, visible: visible)).map { created -> Any in
                        ["created": created.map { $0.json as Any } ?? title]
                    }
                }
            }
        case "link", "unlink":
            return community().flatMap { found in
                self.administeredChat(params, permissions: permissions).flatMap { chat in
                    let link = operation == "link"
                    let text = link ? L10n.communitiesActionsAddChatConfirmation(chat.title, found.title) : L10n.communitiesActionsRemoveChatConfirmation(chat.title, found.title)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: link ? L10n.communitiesActionsAddToCommunity : L10n.communitiesActionsRemoveFromCommunity, text: text, actionTitle: link ? L10n.communitiesActionsAdd : L10n.communitiesActionsRemove)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        self.environment.editCommunity(link ? .link(community: found, chat: chat, visible: visible) : .unlink(community: found, chat: chat)).map { _ -> Any in
                            ["community": found.json, "chat": chat.json, "done": operation]
                        }
                    }
                }
            }
        default:
            guard let collapsed = params["collapsed"] as? Bool else {
                return .failure(.invalid("collapsed is true (show the community as one row in the chat list) or false"))
            }
            return community().flatMap { found in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: collapsed ? L10n.communitiesActionsCollapseCommunity : L10n.communitiesActionsExpandCommunity, text: collapsed ? L10n.communitiesActionsCollapseConfirmation(found.title) : L10n.communitiesActionsExpandConfirmation(found.title), actionTitle: collapsed ? L10n.communitiesActionsCollapse : L10n.communitiesActionsExpand)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.editCommunity(.collapse(community: found, collapsed: collapsed)).map { _ -> Any in
                        ["community": found.json, "collapsed": collapsed]
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func communities() -> [LocalAgentChat]? {
        return wait(context.engine.peers.joinedCommunities() |> take(1), timeout: 20).map { peers in
            peers.filter { self.agentCanSee($0.id) }.map { self.chat(from: $0._asPeer(), unread: nil) }
        }
    }

    func communityChats(_ community: LocalAgentChat) -> [(chat: LocalAgentChat, visible: Bool?)]? {
        guard let peerId = peerId(community) else {
            return nil
        }
        _ = wait(context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId) |> take(1), timeout: 15)
        return wait(context.account.postbox.transaction { transaction -> [(chat: LocalAgentChat, visible: Bool?)]? in
            guard let cached = transaction.getPeerCachedData(peerId: peerId) as? CachedCommunityData else {
                return nil
            }
            return cached.linkedPeers.filter { self.agentCanSee($0.peerId) }.compactMap { linked in
                transaction.getPeer(linked.peerId).map { (chat: self.chat(from: $0, unread: nil), visible: linked.visible) }
            }
        }).flatMap { $0 }
    }

    private func communityError(_ error: CommunityPeerLinkError) -> LocalAgentActionError {
        switch error {
        case .adminRequired:
            return .failed(L10n.communitiesActionsAdminRequired)
        case .requestCreated:
            return .failed(L10n.communitiesActionsAddRequested)
        case .peersTooMuch:
            return .failed(L10n.communitiesActionsChatLimitReached)
        case let .serverProvided(text):
            return .failed(text)
        case .generic:
            return .failed(L10n.communitiesActionsChangeFailed)
        }
    }

    private func linkToCommunity(_ community: LocalAgentChat, chat: LocalAgentChat, action: CommunityPeerLinkAction) -> Result<LocalAgentChat?, LocalAgentActionError> {
        guard let communityId = peerId(community), let peerId = peerId(chat) else {
            return .failure(.failed(L10n.communitiesActionsChatUnavailable))
        }
        switch finish(context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: action), timeout: 20) {
        case .some(.none):
            return .success(nil)
        case let .some(.some(error)):
            return .failure(communityError(error))
        case .none:
            return .failure(.failed(L10n.communitiesActionsRequestTimedOut))
        }
    }

    func editCommunity(_ edit: LocalAgentCommunityEdit) -> Result<LocalAgentChat?, LocalAgentActionError> {
        let peers = context.engine.peers
        switch edit {
        case let .create(title, chat, visible):
            guard let peerId = peerId(chat) else {
                return .failure(.failed(L10n.communitiesActionsChatUnavailable))
            }
            var created: PeerId?
            let signal = peers.createCommunity(title: title, about: nil, peerId: peerId, visible: visible) |> map { id -> Void in
                created = id
            }
            switch finish(signal, timeout: 30) {
            case .some(.none):
                let peer = created.flatMap { id in wait(context.account.postbox.transaction { $0.getPeer(id) }).flatMap { $0 } }
                return .success(peer.map { self.chat(from: $0, unread: nil) })
            case .some(.some(.adminRequired)):
                return .failure(.failed(L10n.communitiesActionsChatAdminRequired(chat.title)))
            case .some(.some):
                return .failure(.failed(L10n.communitiesActionsCreateFailed))
            case .none:
                return .failure(.failed(L10n.communitiesActionsRequestTimedOut))
            }
        case let .link(community, chat, visible):
            return linkToCommunity(community, chat: chat, action: .link(visible: visible))
        case let .unlink(community, chat):
            return linkToCommunity(community, chat: chat, action: .unlink)
        case let .collapse(community, collapsed):
            guard let communityId = peerId(community) else {
                return .failure(.failed(L10n.communitiesActionsCommunityUnavailable))
            }
            switch finish(peers.toggleCommunityCollapsedInDialogs(communityId: communityId, collapsed: collapsed), timeout: 20) {
            case .some(.none):
                return .success(nil)
            case .some(.some):
                return .failure(.failed(L10n.communitiesActionsUpdateFailed))
            case .none:
                return .failure(.failed(L10n.communitiesActionsRequestTimedOut))
            }
        }
    }
}
