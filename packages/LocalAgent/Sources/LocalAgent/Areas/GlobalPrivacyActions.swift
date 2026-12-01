import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentGlobalPrivacy: Equatable {
    public let messages: String
    public let stars: Int?
    public let acceptedGifts: [String]
    public let giftButton: Bool
    public let premium: Bool
    public let messagesLimitAvailable: Bool
    public let paidAvailable: Bool
    public let maxStars: Int

    public init(messages: String, stars: Int?, acceptedGifts: [String], giftButton: Bool, premium: Bool, messagesLimitAvailable: Bool, paidAvailable: Bool, maxStars: Int) {
        self.messages = messages
        self.stars = stars
        self.acceptedGifts = acceptedGifts
        self.giftButton = giftButton
        self.premium = premium
        self.messagesLimitAvailable = messagesLimitAvailable
        self.paidAvailable = paidAvailable
        self.maxStars = maxStars
    }

    var messagesText: String {
        switch messages {
        case "premium":
            return L10n.globalPrivacyActionsContactsAndPremium
        case "paid":
            return L10n.globalPrivacyActionsPaidMessagesOther(Int(stars ?? 0))
        default:
            return L10n.globalPrivacyActionsEverybody
        }
    }

    var giftsText: String {
        let accepted = acceptedGifts.isEmpty ? L10n.globalPrivacyActionsNoGifts : acceptedGifts.joined(separator: ", ")
        return L10n.globalPrivacyActionsGiftsSummary(accepted, giftButton ? L10n.globalPrivacyActionsGiftButtonShown : L10n.globalPrivacyActionsGiftButtonHidden)
    }
}

public protocol LocalAgentGlobalPrivacyEnvironment: AnyObject {
    func globalPrivacy() -> LocalAgentGlobalPrivacy?
    func setMessagesPrivacy(_ value: String, stars: Int?) -> String?
    func setGiftsPrivacy(accept: [String], giftButton: Bool) -> String?
}

public extension LocalAgentGlobalPrivacyEnvironment {
    func globalPrivacy() -> LocalAgentGlobalPrivacy? {
        return nil
    }

    func setMessagesPrivacy(_ value: String, stars: Int?) -> String? {
        return L10n.globalPrivacyActionsMessagePrivacyUnavailable
    }

    func setGiftsPrivacy(accept: [String], giftButton: Bool) -> String? {
        return L10n.globalPrivacyActionsGiftPrivacyUnavailable
    }
}

extension LocalAgentActionDispatcher {
    static let giftKinds = ["unlimited", "limited", "unique", "channel", "premium"]
    static let globalPrivacyKeys = ["messages", "gifts"]

    func performGlobalPrivacy(key: String, params: [String: Any], rule: LocalAgentRule) -> Result<Any, LocalAgentActionError> {
        guard let current = environment.globalPrivacy() else {
            return .failure(.failed(L10n.globalPrivacyActionsPrivacySettingsLoadFailed))
        }
        if key == "messages" {
            guard let audience = LocalAgentActionDispatcher.string(params["audience"])?.lowercased(), ["everybody", "premium", "paid"].contains(audience) else {
                return .failure(.invalid("for messages, audience is everybody, premium (contacts and Premium users only) or paid (with stars)"))
            }
            if audience != "everybody" && !current.messagesLimitAvailable {
                return .failure(.failed(L10n.globalPrivacyActionsMessagePrivacyPremiumRequired))
            }
            if audience == "paid" && !current.paidAvailable {
                return .failure(.failed(L10n.globalPrivacyActionsPaidMessagesUnavailable))
            }
            var stars: Int?
            if audience == "paid" {
                let value = LocalAgentActionDispatcher.optionalInt(params["stars"]) ?? 10
                guard (1 ... current.maxStars).contains(value) else {
                    return .failure(.invalid("stars is 1 to \(current.maxStars)"))
                }
                stars = value
            }
            if audience == current.messages && stars == current.stars {
                return .success(["setting": key, "messages": current.messagesText, "changed": false])
            }
            let text: String
            switch audience {
            case "premium":
                text = L10n.globalPrivacyActionsLimitMessagesConfirmation
            case "paid":
                text = L10n.globalPrivacyActionsPaidMessagesConfirmationOther(Int(stars ?? 0))
            default:
                text = L10n.globalPrivacyActionsFreeMessagesConfirmation
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.globalPrivacyActionsChangeWhoCanMessageYouTitle, text: text, actionTitle: L10n.globalPrivacyActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setMessagesPrivacy(audience, stars: stars) {
                    return .failure(.failed(error))
                }
                return .success(["setting": key, "audience": audience, "stars": stars.map { $0 as Any } ?? NSNull(), "changed": true])
            }
        }
        guard current.premium else {
            return .failure(.failed(L10n.globalPrivacyActionsGiftPrivacyPremiumRequired))
        }
        var accept = current.acceptedGifts
        if let raw = params["accept"] {
            let list = (raw as? [Any])?.compactMap { ($0 as? String)?.lowercased() } ?? (raw as? String).map { [$0.lowercased()] } ?? []
            if let unknown = list.first(where: { !LocalAgentActionDispatcher.giftKinds.contains($0) }) {
                return .failure(.invalid("\(unknown) isn't a gift kind; accept lists \(LocalAgentActionDispatcher.giftKinds.joined(separator: ", "))"))
            }
            accept = LocalAgentActionDispatcher.giftKinds.filter { list.contains($0) }
        }
        let giftButton = params["gift_button"] as? Bool ?? current.giftButton
        guard params["accept"] != nil || params["gift_button"] != nil else {
            return .failure(.invalid("for gifts, pass accept (\(LocalAgentActionDispatcher.giftKinds.joined(separator: ", "))) and/or gift_button"))
        }
        if accept == current.acceptedGifts && giftButton == current.giftButton {
            return .success(["setting": key, "gifts": current.giftsText, "changed": false])
        }
        let refused = LocalAgentActionDispatcher.giftKinds.filter { !accept.contains($0) }
        let text = L10n.globalPrivacyActionsGiftPrivacyConfirmation(accept.isEmpty ? L10n.globalPrivacyActionsNoGifts : accept.joined(separator: ", "), refused.isEmpty ? "" : L10n.globalPrivacyActionsAndRefuse + refused.joined(separator: ", "), giftButton ? L10n.globalPrivacyActionsShown : L10n.globalPrivacyActionsHidden)
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.globalPrivacyActionsChangeWhichGiftsYouAcceptTitle, text: text, actionTitle: L10n.globalPrivacyActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            if let error = self.environment.setGiftsPrivacy(accept: accept, giftButton: giftButton) {
                return .failure(.failed(error))
            }
            return .success(["setting": key, "accept": accept, "gift_button": giftButton, "changed": true])
        }
    }
}

extension TelegramAgentEnvironment {
    static func disallowedGifts(accepting kinds: [String]) -> TelegramDisallowedGifts {
        var disallowed: TelegramDisallowedGifts = []
        let all: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("channel", .channel), ("premium", .premium)]
        for (name, flag) in all where !kinds.contains(name) {
            disallowed.insert(flag)
        }
        return disallowed
    }

    static func acceptedGifts(_ disallowed: TelegramDisallowedGifts) -> [String] {
        let all: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("channel", .channel), ("premium", .premium)]
        return all.filter { !disallowed.contains($0.1) }.map(\.0)
    }

    func globalPrivacy() -> LocalAgentGlobalPrivacy? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20) else {
            return nil
        }
        return describeGlobalPrivacy(settings.globalSettings)
    }

    func describeGlobalPrivacy(_ global: GlobalPrivacySettings) -> LocalAgentGlobalPrivacy {
        let configuration = context.appConfiguration
        let messages: String
        var stars: Int?
        switch global.nonContactChatsPrivacy {
        case .everybody:
            messages = "everybody"
        case .requirePremium:
            messages = "premium"
        case let .paidMessages(amount):
            messages = "paid"
            stars = Int(amount.value)
        }
        let premium = context.isPremium
        return LocalAgentGlobalPrivacy(messages: messages, stars: stars, acceptedGifts: TelegramAgentEnvironment.acceptedGifts(global.disallowedGifts), giftButton: global.displayGiftButton, premium: premium, messagesLimitAvailable: premium || configuration.getBoolValue("new_noncontact_peers_require_premium_without_ownpremium", orElse: false), paidAvailable: configuration.getBoolValue("stars_paid_messages_available", orElse: false), maxStars: Int(configuration.getGeneralValue("stars_paid_message_amount_max", orElse: 10000)))
    }

    func setMessagesPrivacy(_ value: String, stars: Int?) -> String? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20) else {
            return L10n.globalPrivacyActionsPrivacySettingsLoadFailed
        }
        var global = settings.globalSettings
        switch value {
        case "premium":
            global.nonContactChatsPrivacy = .requirePremium
        case "paid":
            global.nonContactChatsPrivacy = .paidMessages(StarsAmount(value: Int64(stars ?? 10), nanos: 0))
        default:
            global.nonContactChatsPrivacy = .everybody
        }
        guard wait(context.engine.privacy.updateGlobalPrivacySettings(settings: global) |> map { _ -> Bool in false } |> then(.single(true)) |> take(1), timeout: 20) == true else {
            return L10n.globalPrivacyActionsRequestTimedOut
        }
        return nil
    }

    func setGiftsPrivacy(accept: [String], giftButton: Bool) -> String? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20) else {
            return L10n.globalPrivacyActionsPrivacySettingsLoadFailed
        }
        var global = settings.globalSettings
        global.disallowedGifts = TelegramAgentEnvironment.disallowedGifts(accepting: accept)
        global.displayGiftButton = giftButton
        guard wait(context.engine.privacy.updateGlobalPrivacySettings(settings: global) |> map { _ -> Bool in false } |> then(.single(true)) |> take(1), timeout: 20) == true else {
            return L10n.globalPrivacyActionsRequestTimedOut
        }
        return nil
    }
}
