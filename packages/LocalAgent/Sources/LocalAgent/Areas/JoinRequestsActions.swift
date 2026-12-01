import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentJoinRequest: Equatable {
    public let user: LocalAgentChat
    public let date: Int32
    public let about: String?

    public init(user: LocalAgentChat, date: Int32, about: String?) {
        self.user = user
        self.date = date
        self.about = about
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["user": user.json, "date": date]
        if let about, !about.isEmpty {
            object["about"] = about
        }
        return object
    }
}

public protocol LocalAgentJoinRequestsEnvironment: AnyObject {
    func joinRequests(_ chat: LocalAgentChat, query: String?, limit: Int) -> (requests: [LocalAgentJoinRequest], total: Int)?
    func reviewJoinRequests(_ chat: LocalAgentChat, userId: String?, approve: Bool) -> String?
}

public extension LocalAgentJoinRequestsEnvironment {
    func joinRequests(_ chat: LocalAgentChat, query: String?, limit: Int) -> (requests: [LocalAgentJoinRequest], total: Int)? {
        return nil
    }

    func reviewJoinRequests(_ chat: LocalAgentChat, userId: String?, approve: Bool) -> String? {
        return "join requests are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performJoinRequests(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "join_requests":
            return chat(params, permissions: permissions).flatMap { chat in
                guard chat.kind == .group || chat.kind == .channel else {
                    return .failure(.invalid("join requests belong to groups and channels"))
                }
                let limit = LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1...200)
                let query = LocalAgentActionDispatcher.string(params["query"]).flatMap { $0.isEmpty ? nil : $0 }
                guard let found = self.environment.joinRequests(chat, query: query, limit: limit) else {
                    return .failure(.failed(L10n.joinRequestsActionsJoinRequestsUnavailable(chat.title)))
                }
                return .success(["chat": chat.json, "total": found.total, "requests": found.requests.map(\.json), "note": "review_join_request approves or declines one person (user_id) or everyone (all: true)"])
            }
        case "review_join_request":
            return chat(params, permissions: permissions).flatMap { chat in
                guard chat.kind == .group || chat.kind == .channel else {
                    return .failure(.invalid("join requests belong to groups and channels"))
                }
                let approve: Bool
                switch LocalAgentActionDispatcher.string(params["decision"])?.lowercased() {
                case "approve":
                    approve = true
                case "decline":
                    approve = false
                default:
                    return .failure(.invalid("decision is approve or decline"))
                }
                let userId = LocalAgentActionDispatcher.string(params["user_id"]).flatMap { $0.isEmpty ? nil : $0 }
                guard userId != nil || params["all"] as? Bool == true else {
                    return .failure(.invalid("give user_id from join_requests, or all: true for everyone"))
                }
                let who: String
                if let userId {
                    guard let request = self.environment.joinRequests(chat, query: nil, limit: 200)?.requests.first(where: { $0.user.id == userId }) else {
                        return .failure(.failed(L10n.joinRequestsActionsUserRequestNotFound(userId, chat.title)))
                    }
                    who = request.user.title
                } else {
                    who = "everyone waiting"
                }
                let text = approve ? (userId == nil ? L10n.joinRequestsActionsApproveEveryone(chat.title) : L10n.joinRequestsActionsApprovePerson(who, chat.title)) : (userId == nil ? L10n.joinRequestsActionsDeclineEveryone(chat.title) : L10n.joinRequestsActionsDeclinePerson(who, chat.title))
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: approve ? L10n.joinRequestsActionsApproveJoinRequestTitle : L10n.joinRequestsActionsDeclineJoinRequestTitle, text: text, actionTitle: approve ? L10n.joinRequestsActionsApprove : L10n.joinRequestsActionsDecline)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.reviewJoinRequests(chat, userId: userId, approve: approve) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "decision": approve ? "approved" : "declined", "who": who])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func joinRequestsContext(_ chat: LocalAgentChat, query: String?) -> PeerInvitationImportersContext? {
        guard let peerId = peerId(chat), let channel = wait(context.account.postbox.transaction({ $0.getPeer(peerId) as? TelegramChannel })).flatMap({ $0 }), channel.hasPermission(.inviteMembers) else {
            return nil
        }
        return context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: query))
    }

    private func loaded(_ requests: PeerInvitationImportersContext) -> PeerInvitationImportersState? {
        return wait(requests.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore } |> take(1), timeout: 15)
    }

    func joinRequests(_ chat: LocalAgentChat, query: String?, limit: Int) -> (requests: [LocalAgentJoinRequest], total: Int)? {
        guard let requests = joinRequestsContext(chat, query: query), var state = loaded(requests) else {
            return nil
        }
        while state.importers.count < limit && state.canLoadMore {
            requests.loadMore()
            guard let next = wait(requests.state |> filter { !$0.isLoadingMore && ($0.importers.count > state.importers.count || !$0.canLoadMore) } |> take(1), timeout: 15) else {
                break
            }
            state = next
        }
        let list = state.importers.prefix(limit).compactMap { importer -> LocalAgentJoinRequest? in
            guard let peer = importer.peer.peer else {
                return nil
            }
            return LocalAgentJoinRequest(user: self.chat(from: peer, unread: nil), date: importer.date, about: importer.about)
        }
        return (list, Int(state.count))
    }

    func reviewJoinRequests(_ chat: LocalAgentChat, userId: String?, approve: Bool) -> String? {
        guard let requests = joinRequestsContext(chat, query: nil), let state = loaded(requests) else {
            return L10n.joinRequestsActionsJoinRequestsLoadFailed
        }
        let action: PeerInvitationImportersContext.UpdateAction = approve ? .approve : .deny
        if let userId {
            guard let importer = state.importers.first(where: { $0.peer.peerId.toInt64() == Int64(userId) }) else {
                return L10n.joinRequestsActionsNoPendingRequest
            }
            requests.update(importer.peer.peerId, action: action)
            let removed = wait(requests.state |> filter { !$0.importers.contains(where: { $0.peer.peerId == importer.peer.peerId }) } |> take(1), timeout: 15)
            Queue.mainQueue().after(10) { _ = requests }
            return removed == nil ? L10n.joinRequestsActionsChangeNotConfirmed : nil
        }
        requests.updateAll(action: action)
        let cleared = wait(requests.state |> filter { $0.importers.isEmpty } |> take(1), timeout: 20)
        Queue.mainQueue().after(10) { _ = requests }
        return cleared == nil ? L10n.joinRequestsActionsChangeNotConfirmed : nil
    }
}
