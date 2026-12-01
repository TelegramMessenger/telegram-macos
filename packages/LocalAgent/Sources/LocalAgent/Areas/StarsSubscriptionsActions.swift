import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentStarsSubscription {
    public var chat: LocalAgentChat?
    public var title: String?
    public var stars: Int64
    public var period: Int32
    public var until: Int32
    public var cancelled: Bool
    public var cancelledByBot: Bool
    public var missingBalance: Bool
    public var canRenew: Bool

    public init(chat: LocalAgentChat?, title: String? = nil, stars: Int64, period: Int32, until: Int32, cancelled: Bool = false, cancelledByBot: Bool = false, missingBalance: Bool = false, canRenew: Bool = false) {
        self.chat = chat
        self.title = title
        self.stars = stars
        self.period = period
        self.until = until
        self.cancelled = cancelled
        self.cancelledByBot = cancelledByBot
        self.missingBalance = missingBalance
        self.canRenew = canRenew
    }
}

public protocol LocalAgentStarsSubscriptionsEnvironment: AnyObject {
    func starsSubscriptions() -> (items: [LocalAgentStarsSubscription], more: Bool)?
}

public extension LocalAgentStarsSubscriptionsEnvironment {
    func starsSubscriptions() -> (items: [LocalAgentStarsSubscription], more: Bool)? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let starsSubscriptionMonth: Int32 = 30 * 24 * 3600

    func performStarsSubscriptions(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "stars_subscriptions" else {
            return nil
        }
        let limit = LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1 ... 100)
        return confirmIfNeeded(rule, request(L10n.starsSubscriptionsActionsViewSubscriptions)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard let loaded = self.environment.starsSubscriptions() else {
                return .failure(.failed(L10n.starsSubscriptionsActionsLoadFailed))
            }
            let formatter = ISO8601DateFormatter()
            var hidden = 0
            let items = loaded.items.compactMap { item -> [String: Any]? in
                if let chat = item.chat, chat.isNeverAvailable || permissions.isBlocked(chat) {
                    hidden += 1
                    return nil
                }
                var object: [String: Any] = ["stars": Int(item.stars), "period": LocalAgentActionDispatcher.subscriptionPeriod(item.period), "period_seconds": Int(item.period)]
                if let chat = item.chat {
                    object["chat"] = chat.json
                }
                if let title = item.title, !title.isEmpty {
                    object["title"] = title
                }
                let until = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.until)))
                if item.cancelled || item.cancelledByBot {
                    object["state"] = item.cancelledByBot ? "cancelled_by_bot" : "cancelled"
                    object["ends_at"] = until
                } else {
                    object["state"] = "active"
                    object["renews_at"] = until
                }
                if item.missingBalance {
                    object["missing_balance"] = true
                }
                if item.canRenew {
                    object["can_renew"] = true
                }
                return object
            }
            var result: [String: Any] = ["count": items.count, "subscriptions": Array(items.prefix(limit)), "note": L10n.starsSubscriptionsActionsReadOnlyNote]
            if loaded.more {
                result["more"] = true
            }
            if hidden > 0 {
                result["hidden"] = hidden
            }
            return .success(result)
        }
    }

    static func subscriptionPeriod(_ seconds: Int32) -> String {
        if seconds > 0, seconds % starsSubscriptionMonth == 0 {
            let months = seconds / starsSubscriptionMonth
            return L10n.starsSubscriptionsActionsMonthsOther(Int(months))
        }
        if seconds > 0, seconds % 86400 == 0 {
            return L10n.starsSubscriptionsActionsDaysOther(Int(seconds / 86400))
        }
        return L10n.starsSubscriptionsActionsSecondsOther(Int(seconds))
    }
}

extension TelegramAgentEnvironment {
    func starsSubscriptions() -> (items: [LocalAgentStarsSubscription], more: Bool)? {
        let subscriptions = context.engine.payments.peerStarsSubscriptionsContext(starsContext: nil)
        guard let state = wait(subscriptions.state |> filter { !$0.isLoading }, timeout: 15) else {
            return nil
        }
        let items = state.subscriptions.map { subscription in
            LocalAgentStarsSubscription(chat: chat(from: subscription.peer._asPeer(), unread: nil), title: subscription.title, stars: subscription.pricing.amount.value, period: subscription.pricing.period, until: subscription.untilDate, cancelled: subscription.flags.contains(.isCancelled), cancelledByBot: subscription.flags.contains(.isCancelledByBot), missingBalance: subscription.flags.contains(.missingBalance), canRenew: subscription.flags.contains(.canRefulfill))
        }
        return (items, state.canLoadMore)
    }
}
