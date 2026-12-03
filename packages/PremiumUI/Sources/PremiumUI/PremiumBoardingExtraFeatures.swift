import Cocoa
import Foundation
import TGUIKit
import TelegramMedia
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AvatarUI
import AlertsUI
import LocalAnimations
import CurrencyFormat
import SceneEffects
import InAppPurchaseManager
import InlineStickers
import ObjcUtils

public enum PremiumBoardingExtraFeatureItem {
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
    
    public static var stories: [PremiumBoardingExtraFeatureItem] {
        return [.priority,
                .stealth,
                .highQuality,
                .permanentViews,
                .expiratationDuration,
                .saveToGallery,
                .longerCaption,
                .linksAndFormating]
    }
    
    public static var all: [PremiumBoardingExtraFeatureItem] {
        return stories + business
    }

    public var key: String {
        return "\(self)"
    }

    public static var business: [PremiumBoardingExtraFeatureItem] {
        return [.business_location,
                .business_hours,
                .business_quick_replies,
                .business_greeting_messages,
                .business_away_messages,
                .business_intro,
                .business_links]
    }
    
    
    
    public var title: String {
        switch self {
        case .priority:
            return L.premiumBoarding.storiesPriorityOrderTitle
        case .stealth:
            return L.premiumBoarding.storiesStealthModeTitle
        case .permanentViews:
            return L.premiumBoarding.storiesPermanentHistoryViewTitle
        case .expiratationDuration:
            return L.premiumBoarding.storiesExpirationDurationTitle
        case .saveToGallery:
            return L.premiumBoarding.storiesSaveToGalleryTitle
        case .longerCaption:
            return L.premiumBoarding.storiesLongerCaptionTitle
        case .linksAndFormating:
            return L.premiumBoarding.storiesLinkFormattingTitle
        case .highQuality:
            return L.premiumBoarding.storiesHighQualityTitle
        case .business_location:
            return L.premiumBoarding.businessLocation
        case .business_hours:
            return L.premiumBoarding.businessOpeningHours
        case .business_quick_replies:
            return L.premiumBoarding.businessQuickReplies
        case .business_greeting_messages:
            return L.premiumBoarding.businessGreetingMessages
        case .business_away_messages:
            return L.premiumBoarding.businessAwayMessages
        case .business_intro:
            return L.premiumBoarding.businessIntro
        case .business_links:
            return L.premiumBoarding.businessLinks
        }
    }
    public var info: String {
        switch self {
        case .priority:
            return L.premiumBoarding.storiesPriorityOrderInfo
        case .stealth:
            return L.premiumBoarding.storiesStealthModeInfo
        case .permanentViews:
            return L.premiumBoarding.storiesPermanentHistoryViewInfo
        case .expiratationDuration:
            return L.premiumBoarding.storiesExpirationDurationInfo
        case .saveToGallery:
            return L.premiumBoarding.storiesSaveToGalleryInfo
        case .longerCaption:
            return L.premiumBoarding.storiesLongerCaptionInfo
        case .linksAndFormating:
            return L.premiumBoarding.storiesLinkFormattingInfo
        case .highQuality:
            return L.premiumBoarding.storiesHighQualityInfo
        case .business_location:
            return L.premiumBoarding.businessLocationInfo
        case .business_hours:
            return L.premiumBoarding.businessOpeningHoursInfo
        case .business_quick_replies:
            return L.premiumBoarding.businessQuickRepliesInfo
        case .business_greeting_messages:
            return L.premiumBoarding.businessGreetingMessagesInfo
        case .business_away_messages:
            return L.premiumBoarding.businessAwayMessagesInfo
        case .business_intro:
            return L.premiumBoarding.businessIntroInfo
        case .business_links:
            return L.premiumBoarding.businessLinksInfo
        }
    }
    
    public var color: NSColor {
        return .random
    }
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

