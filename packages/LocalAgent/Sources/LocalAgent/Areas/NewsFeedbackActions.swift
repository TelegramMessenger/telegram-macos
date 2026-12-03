import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentNewsInterest: Equatable {
    public let id: Int32
    public let title: String
    public let emoji: String?
    public let selected: Bool

    public init(id: Int32, title: String, emoji: String?, selected: Bool) {
        self.id = id
        self.title = title
        self.emoji = emoji
        self.selected = selected
    }

    var json: [String: Any] {
        var object: [String: Any] = ["id": Int(id), "title": title, "selected": selected]
        if let emoji {
            object["emoji"] = emoji
        }
        return object
    }
}

public enum LocalAgentNewsAccess: Equatable {
    case available
    case needsPremium
    case unavailable
}

public enum LocalAgentNewsAvailability {
    public static let unavailable = L.newsFeedbackActions.serverNewsUnavailable
    public static let premiumRequired = L.newsFeedbackActions.serverNewsNeedsPremium

    public static func text(_ access: LocalAgentNewsAccess) -> String? {
        switch access {
        case .available:
            return nil
        case .needsPremium:
            return premiumRequired
        case .unavailable:
            return unavailable
        }
    }
}

public protocol LocalAgentNewsFeedbackEnvironment: AnyObject {
    var newsAccess: LocalAgentNewsAccess { get }
    func newsFeedback(_ chat: LocalAgentChat, messageId: Int32, like: Bool) -> String?
    func newsInterests() -> [LocalAgentNewsInterest]?
    func setNewsInterests(_ ids: [Int32]) -> String?
}

public extension LocalAgentNewsFeedbackEnvironment {
    var newsAccess: LocalAgentNewsAccess {
        return .available
    }

    var newsServerAvailable: Bool {
        return newsAccess == .available
    }

    var newsUnavailableText: String {
        return LocalAgentNewsAvailability.text(newsAccess) ?? LocalAgentNewsAvailability.unavailable
    }

    func newsFeedback(_ chat: LocalAgentChat, messageId: Int32, like: Bool) -> String? {
        return L.newsFeedbackActions.feedbackUnavailable
    }

    func newsInterests() -> [LocalAgentNewsInterest]? {
        return nil
    }

    func setNewsInterests(_ ids: [Int32]) -> String? {
        return L.newsFeedbackActions.topicsUnavailable
    }
}

extension LocalAgentActionDispatcher {
    func performNewsFeedback(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "news_feedback":
            guard environment.newsServerAvailable else {
                return .failure(.failed(environment.newsUnavailableText))
            }
            guard let like = params["like"] as? Bool else {
                return .failure(.invalid("like is true (more posts like this) or false (fewer)"))
            }
            guard case let .success(messageId) = self.messageId(params) else {
                return .failure(.invalid("message_id is the post's id from news_feed"))
            }
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard chat.kind == .channel else {
                    return .failure(.invalid("News posts come from channels; “\(chat.title)” is not one"))
                }
                return self.confirmIfNeeded(rule, self.request(like ? L.newsFeedbackActions.showYouMorePostsLikeThisOne(chat.title) : L.newsFeedbackActions.showYouFewerPostsLikeThisOne(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.newsFeedback(chat, messageId: messageId, like: like) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "message_id": Int(messageId), "like": like])
                }
            }
        case "news_interests":
            guard environment.newsServerAvailable else {
                return .failure(.failed(environment.newsUnavailableText))
            }
            guard let interests = environment.newsInterests() else {
                return .failure(.failed(L.newsFeedbackActions.topicsLoadFailed))
            }
            guard let raw = params["set"] else {
                return confirmIfNeeded(rule, request(L.newsFeedbackActions.seeYourNewsTopics)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    .success(["topics": interests.map(\.json), "note": L.newsFeedbackActions.chooseTopicsNote])
                }
            }
            let wanted = (raw as? [Any]) ?? [raw]
            var ids: [Int32] = []
            for item in wanted {
                let text = "\(item)".trimmingCharacters(in: .whitespaces).lowercased()
                guard let match = interests.first(where: { String($0.id) == text || $0.title.lowercased() == text }) else {
                    return .failure(.invalid("\(item) isn't a News topic; news_interests without set lists them"))
                }
                if !ids.contains(match.id) {
                    ids.append(match.id)
                }
            }
            let titles = interests.filter { ids.contains($0.id) }.map(\.title)
            if Set(ids) == Set(interests.filter(\.selected).map(\.id)) {
                return .success(["topics": titles, "changed": false])
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.newsFeedbackActions.changeNewsTopicsQuestion, text: titles.isEmpty ? L.newsFeedbackActions.clearTopicsConfirmation : L.newsFeedbackActions.setTopicsConfirmation(titles.joined(separator: ", ")), actionTitle: L.newsFeedbackActions.change)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setNewsInterests(ids) {
                    return .failure(.failed(error))
                }
                return .success(["topics": titles, "changed": true])
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    var newsAccess: LocalAgentNewsAccess {
        return LocalAgentHooks.shared?.newsAccess?(context) ?? .unavailable
    }

    func newsFeedback(_ chat: LocalAgentChat, messageId: Int32, like: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)
        let vote = like ? context.engine.feed.likePost(id: id) : context.engine.feed.dislikePost(id: id)
        guard wait(vote |> map { _ -> Bool in false } |> then(.single(true)) |> take(1), timeout: 20) == true else {
            return L.newsFeedbackActions.requestFailed
        }
        return nil
    }

    func newsInterests() -> [LocalAgentNewsInterest]? {
        guard let loaded = wait(context.engine.feed.interestCategories() |> take(1), timeout: 20).flatMap({ $0 }) else {
            return nil
        }
        return loaded.categories.map { LocalAgentNewsInterest(id: $0.id, title: $0.title, emoji: $0.emoji, selected: loaded.selectedIds.contains($0.id)) }
    }

    func setNewsInterests(_ ids: [Int32]) -> String? {
        guard wait(context.engine.feed.setInterestCategories(ids: ids) |> map { _ -> Bool in false } |> then(.single(true)) |> take(1), timeout: 20) == true else {
            return L.newsFeedbackActions.requestFailed
        }
        return nil
    }
}
