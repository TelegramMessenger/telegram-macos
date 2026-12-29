import AppAnalytics
import InputDataUI
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramTheme

public extension AccountContextProtocol {
    func showPremium(_ source: PremiumLogEventsSource = .settings, features: Bool = false, in window: PlatformWindow? = nil, theme: TelegramPresentationTheme? = nil, analyticsContext: AnalyticsContext? = nil, from origin: LoomModalSource = .automatic) {
        let window = window ?? hostWindow
        guard !premiumIsBlocked else {
            LoomAppUI.toast(L.premium.boardingPaymentNotAvailalbe, for: window)
            return
        }
        let presentation = analyticsContext?.beginPresentation()
        defer { presentation?.end() }
        LoomScreens.present("premium.boarding", context: self, state: ["openFeatures": .bool(features)], native: ["source": source, "theme": theme as Any, "analytics": analyticsContext as Any], source: origin, window: window)
    }
}

public enum PremiumLogEventsSource: Equatable {
    public enum Subsource: String {
        case channels, channels_public, saved_gifs, stickers_faved, dialog_filters
        case dialog_filters_chats, dialog_filters_pinned, dialog_pinned, caption_length, upload_max_fileparts
        case dialogs_folder_pinned, accounts, about, community_invites, communities_joined
    }

    case deeplink(String?)
    case settings
    case double_limits(Subsource)
    case more_upload, infinite_reactions, premium_stickers, premium_emoji
    case profile(EnginePeer.Id)
    case gift(from: EnginePeer.Id, to: EnginePeer.Id, months: Int32, slug: String?, unclaimed: Bool)
    case story_viewers, stories_quality, send_as, translations, stories__stealth_mode, stories__save_to_gallery
    case channel_boost(EnginePeer.Id)
    case no_ads, recommended_channels, last_seen, message_privacy, noforwards, saved_tags, message_effects
    case business, business_intro, business_standalone, folder_tags, upload_limit, grace_period, emoji_status
    case todo, ai_compose, rich_formatting
    case limitedGift(StarGift.Gift)

    public var value: String {
        switch self {
        case let .deeplink(ref): return ref.map { "deeplink_" + $0 } ?? "deeplink"
        case let .double_limits(sub): return "double_limits__\(sub.rawValue)"
        case let .profile(peerId): return "profile__\(peerId.id._internalGetInt64Value())"
        case .gift: return "gift"
        case .story_viewers: return "stories__viewers"
        case .stories_quality: return "stories__quality"
        case let .channel_boost(peerId): return "channel_boost__\(peerId.id._internalGetInt64Value())"
        case .limitedGift: return "limited_gift"
        case .settings: return "settings"
        case .more_upload: return "more_upload"
        case .infinite_reactions: return "infinite_reactions"
        case .premium_stickers: return "premium_stickers"
        case .premium_emoji: return "premium_emoji"
        case .send_as: return "send_as"
        case .translations: return "translations"
        case .stories__stealth_mode: return "stories__stealth_mode"
        case .stories__save_to_gallery: return "stories__save_to_gallery"
        case .no_ads: return "no_ads"
        case .recommended_channels: return "recommended_channels"
        case .last_seen: return "last_seen"
        case .message_privacy: return "message_privacy"
        case .noforwards: return "noforwards"
        case .saved_tags: return "saved_tags"
        case .message_effects: return "message_effects"
        case .business: return "business"
        case .business_intro: return "business_intro"
        case .business_standalone: return "business_standalone"
        case .folder_tags: return "folder_tags"
        case .upload_limit: return "upload_limit"
        case .grace_period: return "grace_period"
        case .emoji_status: return "emoji_status"
        case .todo: return "todo"
        case .ai_compose: return "ai_compose"
        case .rich_formatting: return "rich_formatting"
        }
    }

    public static let loomNames: [String: PremiumLogEventsSource] = [
        "settings": .settings, "moreUpload": .more_upload, "infiniteReactions": .infinite_reactions,
        "premiumStickers": .premium_stickers, "premiumEmoji": .premium_emoji, "storyViewers": .story_viewers,
        "storiesQuality": .stories_quality, "sendAs": .send_as, "translations": .translations,
        "storiesStealthMode": .stories__stealth_mode, "storiesSaveToGallery": .stories__save_to_gallery, "noAds": .no_ads,
        "recommendedChannels": .recommended_channels, "lastSeen": .last_seen, "messagePrivacy": .message_privacy,
        "noforwards": .noforwards, "savedTags": .saved_tags, "messageEffects": .message_effects, "business": .business,
        "businessIntro": .business_intro, "businessStandalone": .business_standalone, "folderTags": .folder_tags,
        "uploadLimit": .upload_limit, "gracePeriod": .grace_period, "emojiStatus": .emoji_status, "todo": .todo,
        "aiCompose": .ai_compose, "richFormatting": .rich_formatting,
    ]

    public init(loomName: String) {
        if loomName.hasPrefix("doubleLimits:"), let subsource = Subsource(rawValue: String(loomName.dropFirst("doubleLimits:".count))) { self = .double_limits(subsource) }
        else if loomName.hasPrefix("channelBoost:"), let id = Int64(loomName.dropFirst("channelBoost:".count)) { self = .channel_boost(EnginePeer.Id(id)) }
        else { self = PremiumLogEventsSource.loomNames[loomName] ?? .settings }
    }
}
