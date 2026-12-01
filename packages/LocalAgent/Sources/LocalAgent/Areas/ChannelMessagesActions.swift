import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentDirectMessages: Equatable {
    public let enabled: Bool
    public let stars: Int64

    public init(enabled: Bool, stars: Int64) {
        self.enabled = enabled
        self.stars = stars
    }

    public var json: [String: Any] {
        return ["enabled": enabled, "price_stars": stars]
    }
}

public struct LocalAgentSuggestedPost: Equatable {
    public let id: Int32
    public let from: String
    public let text: String
    public let price: Int64?
    public let currency: String?
    public let publishAt: Int32?

    public init(id: Int32, from: String, text: String, price: Int64?, currency: String?, publishAt: Int32?) {
        self.id = id
        self.from = from
        self.text = text
        self.price = price
        self.currency = currency
        self.publishAt = publishAt
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["id": id, "from": from, "text": text]
        if let price, let currency {
            object["price"] = price
            object["currency"] = currency
        }
        if let publishAt {
            object["publish_at"] = publishAt
        }
        return object
    }
}

public struct LocalAgentBoost: Equatable {
    public let slot: Int32
    public let chat: LocalAgentChat?
    public let expires: Int32
    public let cooldownUntil: Int32?

    public init(slot: Int32, chat: LocalAgentChat?, expires: Int32, cooldownUntil: Int32?) {
        self.slot = slot
        self.chat = chat
        self.expires = expires
        self.cooldownUntil = cooldownUntil
    }

    public func isMovable(now: Int32) -> Bool {
        return (cooldownUntil ?? 0) <= now
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["slot": slot, "expires": expires]
        object["chat"] = chat?.json ?? NSNull()
        if let cooldownUntil {
            object["cooldown_until"] = cooldownUntil
        }
        return object
    }
}

public protocol LocalAgentChannelMessagesEnvironment: AnyObject {
    func myBoosts() -> [LocalAgentBoost]?
    func giveBoosts(_ slots: [Int32], to chat: LocalAgentChat) -> String?
    func directMessages(_ channel: LocalAgentChat) -> LocalAgentDirectMessages?
    func setDirectMessages(_ channel: LocalAgentChat, enabled: Bool, stars: Int64) -> String?
    func suggestedPosts(_ channel: LocalAgentChat, limit: Int) -> [LocalAgentSuggestedPost]?
    func reviewSuggestedPost(_ id: Int32, in channel: LocalAgentChat, approve: Bool, comment: String?, publishAt: Int32?) -> String?
}

public extension LocalAgentChannelMessagesEnvironment {
    func myBoosts() -> [LocalAgentBoost]? {
        return nil
    }

    func giveBoosts(_ slots: [Int32], to chat: LocalAgentChat) -> String? {
        return "boosts are not supported here"
    }

    func directMessages(_ channel: LocalAgentChat) -> LocalAgentDirectMessages? {
        return nil
    }

    func setDirectMessages(_ channel: LocalAgentChat, enabled: Bool, stars: Int64) -> String? {
        return "channel direct messages are not supported here"
    }

    func suggestedPosts(_ channel: LocalAgentChat, limit: Int) -> [LocalAgentSuggestedPost]? {
        return nil
    }

    func reviewSuggestedPost(_ id: Int32, in channel: LocalAgentChat, approve: Bool, comment: String?, publishAt: Int32?) -> String? {
        return "suggested posts are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    static let maxDirectMessageStars: Int64 = 10_000

    func channel(_ params: [String: Any], permissions: LocalAgentPermissions) -> Result<LocalAgentChat, LocalAgentActionError> {
        return chat(params, permissions: permissions).flatMap { chat in
            chat.kind == .channel ? .success(chat) : .failure(.invalid("this works for channels; \(chat.title) is not one"))
        }
    }

    func performChannelMessages(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "channel_direct_messages":
            return channel(params, permissions: permissions).flatMap { channel in
                guard let current = self.environment.directMessages(channel) else {
                    return .failure(.failed(L10n.channelMessagesActionsDirectMessagesReadFailed(channel.title)))
                }
                let enabled = params["enabled"] as? Bool
                let stars = LocalAgentActionDispatcher.optionalInt(params["price_stars"]).map(Int64.init)
                guard enabled != nil || stars != nil else {
                    return .success(["chat": channel.json, "direct_messages": current.json, "note": "pass enabled and/or price_stars to change it"])
                }
                if let stars, !(0...LocalAgentActionDispatcher.maxDirectMessageStars).contains(stars) {
                    return .failure(.invalid("price_stars is 0 to \(LocalAgentActionDispatcher.maxDirectMessageStars)"))
                }
                let next = LocalAgentDirectMessages(enabled: enabled ?? (stars != nil ? true : current.enabled), stars: stars ?? current.stars)
                let text = next.enabled ? L10n.channelMessagesActionsEnableDirectMessages(channel.title, next.stars > 0 ? L10n.channelMessagesActionsForStarsAMessageOther(Int(next.stars)) : L10n.channelMessagesActionsForFree) : L10n.channelMessagesActionsDisableDirectMessages(channel.title)
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.channelMessagesActionsChangeDirectMessages, text: text, actionTitle: L10n.channelMessagesActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setDirectMessages(channel, enabled: next.enabled, stars: next.stars) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": channel.json, "direct_messages": next.json])
                }
            }
        case "my_boosts":
            guard let boosts = environment.myBoosts() else {
                return .failure(.failed(L10n.channelMessagesActionsBoostsLoadFailed))
            }
            return .success(["boosts": boosts.map(\.json), "note": "give_boost assigns them to a channel or group"])
        case "give_boost":
            return chat(params, permissions: permissions).flatMap { chat in
                guard chat.kind == .channel || chat.kind == .group else {
                    return .failure(.invalid("boosts go to channels and groups"))
                }
                guard let boosts = self.environment.myBoosts() else {
                    return .failure(.failed(L10n.channelMessagesActionsBoostsLoadFailed))
                }
                let count = LocalAgentActionDispatcher.int(params["count"], default: 1, range: 1...10)
                let now = Int32(Date().timeIntervalSince1970)
                let candidates = boosts.filter { $0.chat?.id != chat.id && $0.isMovable(now: now) }.sorted { ($0.chat == nil ? 0 : 1) < ($1.chat == nil ? 0 : 1) }
                let picked = Array(candidates.prefix(count))
                guard !picked.isEmpty else {
                    return .failure(.failed(boosts.isEmpty ? L10n.channelMessagesActionsNoBoosts : L10n.channelMessagesActionsBoostUnavailable(chat.title)))
                }
                let moved = picked.compactMap { $0.chat?.title }
                let text = L10n.channelMessagesActionsGiveBoostsOther(picked.count, chat.title) + (moved.isEmpty ? "." : L10n.channelMessagesActionsMovingThemFrom(moved.map { "“\($0)”" }.joined(separator: ", ")))
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.channelMessagesActionsGiveBoosts, text: text, actionTitle: L10n.channelMessagesActionsBoost)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.giveBoosts(picked.map(\.slot), to: chat) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "boosts": picked.count, "moved_from": moved])
                }
            }
        case "suggested_posts":
            return channel(params, permissions: permissions).flatMap { channel in
                let limit = LocalAgentActionDispatcher.int(params["limit"], default: 20, range: 1...50)
                guard let posts = self.environment.suggestedPosts(channel, limit: limit) else {
                    return .failure(.failed(L10n.channelMessagesActionsSuggestedPostsUnavailable(channel.title)))
                }
                return .success(["chat": channel.json, "pending": posts.map(\.json), "note": "review_suggested_post approves or declines one by id"])
            }
        case "review_suggested_post":
            return channel(params, permissions: permissions).flatMap { channel in
                guard let id = LocalAgentActionDispatcher.optionalInt(params["id"]).flatMap({ Int32(exactly: $0) }), id > 0 else {
                    return .failure(.invalid("id is required, as listed by suggested_posts"))
                }
                guard let decision = LocalAgentActionDispatcher.string(params["decision"])?.lowercased(), decision == "approve" || decision == "decline" else {
                    return .failure(.invalid("decision is approve or decline"))
                }
                let approve = decision == "approve"
                let comment = LocalAgentActionDispatcher.string(params["comment"])
                guard (comment?.count ?? 0) <= 200 else {
                    return .failure(.invalid("comment is at most 200 characters"))
                }
                var publishAt: Int32?
                if params["publish_at"] != nil {
                    let now = Int(LocalAgentActionDispatcher.unixTime(Date()))
                    guard let raw = LocalAgentActionDispatcher.optionalInt(params["publish_at"]), raw > now else {
                        return .failure(.invalid("publish_at must be in the future (unix seconds)"))
                    }
                    guard raw <= now + 366 * 86_400 else {
                        return .failure(.invalid("publish_at is at most a year from now"))
                    }
                    publishAt = Int32(clamping: raw)
                }
                guard let post = self.environment.suggestedPosts(channel, limit: 50)?.first(where: { $0.id == id }) else {
                    return .failure(.invalid("no pending suggested post \(id) in “\(channel.title)”; suggested_posts lists them"))
                }
                let paid = post.price.map { " The author pays \($0) \(post.currency ?? "")." } ?? ""
                let text = approve ? L10n.channelMessagesActionsPublishSuggestedPostConfirmation(post.from, channel.title, publishAt != nil ? L10n.channelMessagesActionsAtTheChosenTime : "", paid) : L10n.channelMessagesActionsDeclineSuggestedPostConfirmation(post.from, comment.map { ": “\($0)”" } ?? "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: approve ? L10n.channelMessagesActionsPublishSuggestedPost : L10n.channelMessagesActionsDeclineSuggestedPost, text: text, actionTitle: approve ? L10n.channelMessagesActionsPublish : L10n.channelMessagesActionsDecline)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.reviewSuggestedPost(id, in: channel, approve: approve, comment: comment, publishAt: publishAt) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": channel.json, "post": id, "decision": decision])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func broadcastChannel(_ chat: LocalAgentChat) -> TelegramChannel? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        let peer = wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap { $0 }
        guard let channel = peer as? TelegramChannel, case .broadcast = channel.info else {
            return nil
        }
        return channel
    }

    private func monoforum(_ channel: TelegramChannel) -> TelegramChannel? {
        guard let id = channel.linkedMonoforumId else {
            return nil
        }
        return wait(context.account.postbox.transaction { $0.getPeer(id) as? TelegramChannel }).flatMap { $0 }
    }

    func directMessages(_ chat: LocalAgentChat) -> LocalAgentDirectMessages? {
        guard let channel = broadcastChannel(chat), channel.hasPermission(.changeInfo) else {
            return nil
        }
        guard case let .broadcast(info) = channel.info else {
            return nil
        }
        let stars = monoforum(channel)?.sendPaidMessageStars?.value ?? 0
        return LocalAgentDirectMessages(enabled: info.flags.contains(.hasMonoforum), stars: stars)
    }

    func setDirectMessages(_ chat: LocalAgentChat, enabled: Bool, stars: Int64) -> String? {
        guard let channel = broadcastChannel(chat) else {
            return L10n.channelMessagesActionsChannelUnavailable
        }
        let amount = stars > 0 ? StarsAmount(value: stars, nanos: 0) : nil
        let done = context.engine.peers.updateChannelPaidMessagesStars(peerId: channel.id, stars: amount, broadcastMessagesAllowed: enabled) |> map { _ in true } |> then(.single(true))
        return wait(done, timeout: 15) == nil ? L10n.channelMessagesActionsSettingSaveFailed : nil
    }

    func suggestedPosts(_ chat: LocalAgentChat, limit: Int) -> [LocalAgentSuggestedPost]? {
        guard let channel = broadcastChannel(chat), channel.hasPermission(.changeInfo), let monoforum = monoforum(channel) else {
            return nil
        }
        let signal = context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: monoforum.id, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 200, fixedCombinedReadStates: nil)
            |> filter { view, _, _ in !view.isLoading }
        guard let (view, _, _) = wait(signal, timeout: 15) else {
            return []
        }
        let posts = view.entries.reversed().compactMap { entry -> LocalAgentSuggestedPost? in
            let message = entry.message
            guard let attribute = message.attributes.first(where: { $0 is SuggestedPostMessageAttribute }) as? SuggestedPostMessageAttribute, attribute.state == nil, message.flags.contains(.Incoming) else {
                return nil
            }
            let text = message.text.isEmpty ? TelegramAgentEnvironment.describe(message) : message.text
            return LocalAgentSuggestedPost(id: message.id.id, from: message.author?.debugDisplayTitle ?? "someone", text: String(text.prefix(500)), price: attribute.amount?.amount.value, currency: attribute.amount.map { $0.currency == .ton ? "TON" : "Stars" }, publishAt: attribute.timestamp)
        }
        return Array(posts.prefix(limit))
    }

    func myBoosts() -> [LocalAgentBoost]? {
        guard let status = wait(context.engine.peers.getMyBoostStatus(), timeout: 15).flatMap({ $0 }) else {
            return nil
        }
        return status.boosts.map { boost in
            LocalAgentBoost(slot: boost.slot, chat: boost.peer.map { self.chat(from: $0._asPeer(), unread: nil) }, expires: boost.expires, cooldownUntil: boost.cooldownUntil)
        }
    }

    func giveBoosts(_ slots: [Int32], to chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.channelMessagesActionsChatUnavailable
        }
        return wait(context.engine.peers.applyChannelBoost(peerId: peerId, slots: slots), timeout: 15).flatMap({ $0 }) == nil ? L10n.channelMessagesActionsBoostApplyFailed : nil
    }

    func reviewSuggestedPost(_ id: Int32, in chat: LocalAgentChat, approve: Bool, comment: String?, publishAt: Int32?) -> String? {
        guard let channel = broadcastChannel(chat), let monoforum = monoforum(channel) else {
            return L10n.channelMessagesActionsNoDirectMessages
        }
        let messageId = MessageId(peerId: monoforum.id, namespace: Namespaces.Message.Cloud, id: id)
        let action: TelegramEngine.Messages.MonoforumSuggestedPostAction = approve ? .approve(timestamp: publishAt) : .reject(comment: comment)
        let done = context.engine.messages.monoforumPerformSuggestedPostAction(id: messageId, action: action) |> map { _ in true } |> then(.single(true))
        return wait(done, timeout: 15) == nil ? L10n.channelMessagesActionsAnswerFailed : nil
    }
}
