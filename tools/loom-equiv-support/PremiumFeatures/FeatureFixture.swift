import AppKit
import LoomCore
import LoomTelegram

public typealias Window = NSWindow

public struct AppConfiguration {
    let data: [String: Double]?
}

protocol AccountContextProtocol {
    var premiumLimits: PremiumLimitConfig { get }
}

private struct FixtureAccount: AccountContextProtocol {
    let premiumLimits: PremiumLimitConfig
}

struct TelegramPresentationTheme {
    struct Colors {
        let text: NSColor
        let background: NSColor
        let grayIcon = NSColor(deviceWhite: 0.55, alpha: 1)
        let grayForeground = NSColor(deviceWhite: 0.92, alpha: 1)
        let grayText = NSColor(deviceWhite: 0.45, alpha: 1)
        let border = NSColor(deviceWhite: 0.8, alpha: 1)
    }

    let colors: Colors
}

public enum PremiumDemoPosition { case top, bottom }
enum PremiumDemoPhone { static let size = NSSize(width: 236, height: 486) }

enum LinkHooks {
    static let shared = LinkHooks.self
    enum Kind { case Links }

    static func detectLinks(_ text: NSMutableAttributedString, _ kinds: [Kind]) {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(location: 0, length: text.length)
        detector?.enumerateMatches(in: text.string, range: range) { match, _, _ in
            if let match {
                text.addAttribute(.foregroundColor, value: NSColor(deviceRed: 0.14, green: 0.51, blue: 0.8, alpha: 1), range: match.range)
            }
        }
    }
}

public let featureIds = [
    "stories", "business", "double_limits", "more_upload", "faster_download", "voice_to_text", "no_ads", "infinite_reactions",
    "emoji_status", "premium_stickers", "animated_emoji", "advanced_chat_management", "profile_badge", "animated_userpics",
    "translations", "peer_colors", "wallpapers", "saved_tags", "last_seen", "message_privacy", "pm_noforwards", "folder_tags",
    "business_location", "business_hours", "quick_replies", "greeting_message", "away_message", "business_bots",
    "business_intro", "business_links", "todo", "ai_compose", "rich_formatting",
]

public struct FeatureOffer {
    let months: Int
    let fullAmount: String
    let renewal: Bool
    let canPay: Bool
    let activateForFree: Bool

    public init(months: Int, renewal: Bool = false, canPay: Bool = true, activateForFree: Bool = false) {
        self.months = months
        self.fullAmount = "$12.99"
        self.renewal = renewal
        self.canPay = canPay
        self.activateForFree = activateForFree
    }
}

public func featureState(id: String, width: Double = 380, height: Double = 530, title: String? = nil,
                         enabled: Bool = true, ok: Bool = false, heightOfAccept: Double = 40,
                         config: [String: Double]? = nil, dark: Bool = false, standard: Bool = false, offer: FeatureOffer? = nil) -> [String: Value] {
    let context = FixtureAccount(premiumLimits: PremiumLimitConfig(appConfiguration: AppConfiguration(data: config)))
    let colors = TelegramPresentationTheme.Colors(text: dark ? .white : .black, background: dark ? .black : .white)
    let accept = standard ? standardAccept(offer) : title.map {
        PremiumFeaturesAccept(title: $0, enabled: enabled, kind: ok ? .ok : .subscribe, height: heightOfAccept) { _ in }
    }
    let initial = PremiumValue(rawValue: id)
    let value = PremiumBoardingFeaturesLoomLibrary.record(context: context, presentation: TelegramPresentationTheme(colors: colors),
        value: initial ?? .stories, size: NSSize(width: width, height: height), accept: accept)
    guard initial == nil, case let .record(fields) = value else { return ["data": value] }
    var data = fields.dictionary
    data["initial"] = .string(id)
    return ["data": .record(data)]
}
