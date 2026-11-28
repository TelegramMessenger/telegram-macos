import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentMemberTagEnvironment: AnyObject {
    func setMemberTag(_ user: LocalAgentChat, in chat: LocalAgentChat, tag: String?) -> String?
}

public extension LocalAgentMemberTagEnvironment {
    func setMemberTag(_ user: LocalAgentChat, in chat: LocalAgentChat, tag: String?) -> String? {
        return L10n.memberTagActionsChangeUnavailable
    }
}

extension LocalAgentActionDispatcher {
    static let memberTagLimit = 16

    static func memberTag(_ value: Any?) -> Result<String?, LocalAgentActionError> {
        let tag = LocalAgentActionDispatcher.string(value)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if tag.isEmpty {
            return .success(nil)
        }
        guard tag.count <= memberTagLimit else {
            return .failure(.invalid("tag is at most \(memberTagLimit) characters"))
        }
        guard !tag.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }), !tag.contains("\n") else {
            return .failure(.invalid("tag is plain text on one line, without emoji"))
        }
        return .success(tag)
    }

    func performMemberTag(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "member_tag" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            guard chat.kind == .group else {
                return .failure(.invalid("member tags are set in groups; “\(chat.title)” is not one"))
            }
            return self.person(params, permissions: permissions).flatMap { user in
                LocalAgentActionDispatcher.memberTag(params["tag"]).flatMap { tag -> Result<Any, LocalAgentActionError> in
                    let text = tag.map { L10n.memberTagActionsSetTagConfirmation(user.title, $0, chat.title) } ?? L10n.memberTagActionsRemoveTagConfirmation(user.title, chat.title)
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: tag == nil ? L10n.memberTagActionsRemoveTagQuestion : L10n.memberTagActionsSetTagQuestion, text: text, actionTitle: tag == nil ? L10n.memberTagActionsRemove : L10n.memberTagActionsSetTag)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.setMemberTag(user, in: chat, tag: tag) {
                            return .failure(.failed(error))
                        }
                        return .success(["user": user.json, "chat": chat.json, "tag": tag.map { $0 as Any } ?? NSNull()])
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func setMemberTag(_ user: LocalAgentChat, in chat: LocalAgentChat, tag: String?) -> String? {
        guard let chatId = peerId(chat), chatId.namespace == Namespaces.Peer.CloudChannel || chatId.namespace == Namespaces.Peer.CloudGroup, let userId = peerId(user) else {
            return L10n.memberTagActionsNotGroup(chat.title)
        }
        let signal: Signal<UpdateChatRankError?, NoError> = context.engine.peers.updateChatRank(peerId: chatId, userId: userId, rank: tag)
            |> map { _ -> UpdateChatRankError? in
                return nil
            }
            |> `catch` { error -> Signal<UpdateChatRankError?, NoError> in
                return .single(error)
            }
        guard let outcome = wait(signal |> take(1), timeout: 20) else {
            return L10n.memberTagActionsRequestFailed
        }
        switch outcome {
        case .none:
            return nil
        case .chatAdminRequired?:
            return L10n.memberTagActionsAdminRequired(chat.title)
        case .chatCreatorRequired?:
            return L10n.memberTagActionsOwnerRequired(chat.title)
        case .notParticipant?:
            return L10n.memberTagActionsNotMember(user.title, chat.title)
        case .changeForbidden?:
            return L10n.memberTagActionsChangeDisallowed(user.title, chat.title)
        case .generic?:
            return L10n.memberTagActionsChangeFailed
        }
    }
}
