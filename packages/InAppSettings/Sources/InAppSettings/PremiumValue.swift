
public enum PremiumValue : String {
    case double_limits
    case more_upload
    case faster_download
    case voice_to_text
    case no_ads
    case infinite_reactions
    case emoji_status
    case premium_stickers
    case animated_emoji
    case advanced_chat_management
    case profile_badge
    case animated_userpics
    case translations
    case stories
    case wallpapers
    case peer_colors
    case saved_tags
    case last_seen
    case message_privacy
    case pm_noforwards
    case todo
    case ai_compose
    case rich_formatting

    case business
    
    case business_location
    case business_hours
    case quick_replies
    case greeting_message
    case away_message
    case business_bots
    case business_intro
    case business_links
    case folder_tags

    public var isBusiness: Bool {
        switch self {
        case .business_location, .business_hours, .quick_replies, .greeting_message,
             .away_message, .business_bots, .business_intro, .business_links: return true
        default: return false
        }
    }
}
