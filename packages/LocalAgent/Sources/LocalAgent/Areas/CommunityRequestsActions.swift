import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentCommunityRequest: Equatable {
    public let chat: LocalAgentChat
    public let requestedBy: String
    public let date: Int32

    public init(chat: LocalAgentChat, requestedBy: String, date: Int32) {
        self.chat = chat
        self.requestedBy = requestedBy
        self.date = date
    }

    var json: [String: Any] {
        var object = chat.json
        object["requested_by"] = requestedBy
        object["date"] = Int(date)
        return object
    }
}

public protocol LocalAgentCommunityRequestsEnvironment: AnyObject {
    func communityRequests(_ community: LocalAgentChat) -> [LocalAgentCommunityRequest]?
    func reviewCommunityRequest(_ community: LocalAgentChat, chat: LocalAgentChat, approve: Bool) -> String?
}

public extension LocalAgentCommunityRequestsEnvironment {
    func communityRequests(_ community: LocalAgentChat) -> [LocalAgentCommunityRequest]? {
        return nil
    }

    func reviewCommunityRequest(_ community: LocalAgentChat, chat: LocalAgentChat, approve: Bool) -> String? {
        return L10n.communityRequestsActionsReviewUnavailable
    }
}

extension LocalAgentActionDispatcher {
    func performCommunityRequests(_ operation: String, community: LocalAgentChat, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError> {
        guard let requests = environment.communityRequests(community) else {
            return .failure(.failed(L10n.communityRequestsActionsLoadFailed(community.title)))
        }
        if operation == "requests" {
            return confirmIfNeeded(rule, request(L10n.communityRequestsActionsViewRequests(community.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                .success(["community": community.json, "requests": requests.filter { !permissions.isBlocked($0.chat) }.map(\.json), "note": requests.isEmpty ? L10n.communityRequestsActionsEmptyRequests : L10n.communityRequestsActionsReviewRequestsNote])
            }
        }
        let wanted = (LocalAgentActionDispatcher.string(params["chat"]) ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        guard let request = requests.first(where: { $0.chat.id == wanted || $0.chat.title.lowercased() == wanted || $0.chat.username?.lowercased() == wanted }) else {
            return .failure(.invalid("chat is the id or title of a chat waiting to join; action requests lists them"))
        }
        let approve = operation == "approve"
        let text = approve ? L10n.communityRequestsActionsApproveConfirmation(request.chat.title, community.title, request.requestedBy.isEmpty ? L10n.communityRequestsActionsRequested : request.requestedBy + L10n.communityRequestsActionsAsked) : L10n.communityRequestsActionsDeclineConfirmation(request.chat.title, community.title)
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: approve ? L10n.communityRequestsActionsAddChatToCommunity : L10n.communityRequestsActionsDeclineRequest, text: text, actionTitle: approve ? L10n.communityRequestsActionsAdd : L10n.communityRequestsActionsDecline)).flatMap { () -> Result<Any, LocalAgentActionError> in
            if let error = self.environment.reviewCommunityRequest(community, chat: request.chat, approve: approve) {
                return .failure(.failed(error))
            }
            return .success(["community": community.json, "chat": request.chat.json, "approved": approve])
        }
    }
}

extension TelegramAgentEnvironment {
    func communityRequests(_ community: LocalAgentChat) -> [LocalAgentCommunityRequest]? {
        guard let communityId = peerId(community), let list = wait(context.engine.peers.communityPeerLinkRequests(communityId: communityId, offset: nil, limit: 100) |> take(1), timeout: 20) else {
            return nil
        }
        return list.requests.compactMap { request -> LocalAgentCommunityRequest? in
            guard let peer = list.peers[request.peerId] else {
                return nil
            }
            let by = list.peers[request.requestedBy].map { $0._asPeer().debugDisplayTitle } ?? ""
            return LocalAgentCommunityRequest(chat: self.chat(from: peer._asPeer(), unread: nil), requestedBy: by, date: request.date)
        }
    }

    func reviewCommunityRequest(_ community: LocalAgentChat, chat: LocalAgentChat, approve: Bool) -> String? {
        guard let communityId = peerId(community), let chatId = peerId(chat) else {
            return "unknown chat"
        }
        let signal: Signal<CommunityPeerRequestApprovalError?, NoError> = context.engine.peers.toggleCommunityPeerLinkRequestApproval(communityId: communityId, peerId: chatId, approve: approve)
            |> map { _ -> CommunityPeerRequestApprovalError? in
                return nil
            }
            |> `catch` { error -> Signal<CommunityPeerRequestApprovalError?, NoError> in
                return .single(error)
            }
            |> then(.single(nil))
        guard let outcome = wait(signal |> take(1), timeout: 20) else {
            return L10n.communityRequestsActionsRequestFailed
        }
        switch outcome {
        case .none:
            return nil
        case .adminRequired?:
            return L10n.communityRequestsActionsAdminRequired(community.title)
        case .peersTooMuch?:
            return L10n.communityRequestsActionsChatLimitReached(community.title)
        case let .serverProvided(text)?:
            return text
        case .generic?:
            return L10n.communityRequestsActionsChangeFailed
        }
    }
}
