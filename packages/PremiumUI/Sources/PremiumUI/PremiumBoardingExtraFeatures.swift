import Cocoa
import TelegramTheme
import TGUIKit

public enum PremiumBoardingExtraFeatureItem: String {
    case priority
    case stealth
    case permanentViews
    case expiratationDuration
    case saveToGallery
    case longerCaption
    case linksAndFormating
    case highQuality
    
    case business_location
    case business_hours
    case business_quick_replies
    case business_greeting_messages
    case business_away_messages
    case business_intro
    case business_links
    
    public var image: CGImage {
        switch self {
        case .priority:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingPriorityOrder).precomposed()
        case .stealth:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingStealthMode).precomposed()
        case .permanentViews:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingPermanentViewsHistory).precomposed()
        case .expiratationDuration:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingExpirationDurations).precomposed()
        case .saveToGallery:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingSaveStoriesToGallery).precomposed()
        case .longerCaption:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingLongerCaptions).precomposed()
        case .linksAndFormating:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingLinksAndFormatting).precomposed()
        case .highQuality:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingHighQuality).precomposed(NSColor(0x9A64EE))
        case .business_location:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureLocation).precomposed()
        case .business_hours:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureHours).precomposed()
        case .business_quick_replies:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureReply).precomposed()
        case .business_greeting_messages:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureGreeting).precomposed()
        case .business_away_messages:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureAway).precomposed()
        case .business_intro:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureIntro).precomposed(NSColor(red: 0.404, green: 0.42, blue: 1, alpha: 1))
        case .business_links:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessFeatureLinks).precomposed()
        }
    }
}

