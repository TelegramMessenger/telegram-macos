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
import ChatModeTypes
import AppAnalytics

public struct PremiumEmojiStatusInfo : Equatable {
    public let status: PeerEmojiStatus
    public let file: TelegramMediaFile
    public let info: StickerPackCollectionInfo?
    public let items: [StickerPackItem]
    public init(status: PeerEmojiStatus, file: TelegramMediaFile, info: StickerPackCollectionInfo?, items: [StickerPackItem]) {
        self.status = status
        self.file = file
        self.info = info
        self.items = items
    }
}

public enum PremiumLogEventsSource : Equatable {
    
    public enum Subsource : String {
        case channels
        case channels_public
        case saved_gifs
        case stickers_faved
        case dialog_filters
        case dialog_filters_chats
        case dialog_filters_pinned
        case dialog_pinned
        case caption_length
        case upload_max_fileparts
        case dialogs_folder_pinned
        case accounts
        case about
        case community_invites
        case communities_joined
    }
    
    case deeplink(String?)
    case settings
    case double_limits(Subsource)
    case more_upload
    case infinite_reactions
    case premium_stickers
    case premium_emoji
    case profile(PeerId)
    case gift(from: PeerId, to: PeerId, months: Int32, slug: String?, unclaimed: Bool)
    case story_viewers
    case stories_quality
    case send_as
    case translations
    case stories__stealth_mode
    case stories__save_to_gallery
    case channel_boost(PeerId)
    case no_ads
    case recommended_channels
    case last_seen
    case message_privacy
    case noforwards
    case saved_tags
    case message_effects
    case business
    case business_intro
    case business_standalone
    case folder_tags
    case upload_limit
    case grace_period
    case emoji_status
    case todo
    case ai_compose
    case rich_formatting
    case limitedGift(StarGift.Gift)
    public var value: String {
        switch self {
        case let .deeplink(ref):
            if let ref = ref {
                return "deeplink_" + ref
            } else {
                return "deeplink"
            }
        case .settings:
            return "settings"
        case let .double_limits(sub):
            return "double_limits__\(sub.rawValue)"
        case .more_upload:
            return "more_upload"
        case .infinite_reactions:
            return "infinite_reactions"
        case .premium_stickers:
            return "premium_stickers"
        case .premium_emoji:
            return "premium_emoji"
        case let .profile(peerId):
            return "profile__\(peerId.id._internalGetInt64Value())"
        case .gift:
            return "gift"
        case .send_as:
            return "send_as"
        case .translations:
            return "translations"
        case .stories__stealth_mode:
            return "stories__stealth_mode"
        case .story_viewers:
            return "stories__viewers"
        case .stories_quality:
            return "stories__quality"
        case .stories__save_to_gallery:
            return "stories__save_to_gallery"
        case let .channel_boost(peerId):
            return "channel_boost__\(peerId.id._internalGetInt64Value())"
        case .no_ads:
            return "no_ads"
        case .recommended_channels:
            return "recommended_channels"
        case .last_seen:
            return "last_seen"
        case .message_privacy:
            return "message_privacy"
        case .noforwards:
            return "noforwards"
        case .saved_tags:
            return "saved_tags"
        case .message_effects:
            return "message_effects"
        case .business:
            return "business"
        case .business_standalone:
            return "business_standalone"
        case .folder_tags:
            return "folder_tags"
        case .upload_limit:
            return "upload_limit"
        case .business_intro:
            return "business_intro"
        case .grace_period:
            return "grace_period"
        case .emoji_status:
            return "emoji_status"
        case .todo:
            return "todo"
        case .ai_compose:
            return "ai_compose"
        case .rich_formatting:
            return "rich_formatting"
        case .limitedGift:
            return "limited_gift"
        }
    }
    
    public var features: PremiumValue? {
        switch self {
        case .deeplink:
            return nil
        case .settings:
            return nil
        case .double_limits:
            return .double_limits
        case .more_upload:
            return .more_upload
        case .infinite_reactions:
            return .infinite_reactions
        case .premium_stickers:
            return .premium_stickers
        case .premium_emoji:
            return .animated_emoji
        case .profile:
            return nil
        case .gift:
            return nil
        case .send_as:
            return nil
        case .translations:
            return .translations
        case .stories__stealth_mode:
            return .stories
        case .story_viewers:
            return .stories
        case .stories_quality:
            return .stories
        case .stories__save_to_gallery:
            return .stories
        case .channel_boost:
            return nil
        case .no_ads:
            return .no_ads
        case .recommended_channels:
            return nil
        case .saved_tags:
            return .saved_tags
        case .message_effects:
            return nil
        case .last_seen:
            return .last_seen
        case .message_privacy:
            return .message_privacy
        case .noforwards:
            return .pm_noforwards
        case .business:
            return nil
        case .business_intro:
            return .business_intro
        case .business_standalone:
            return nil
        case .folder_tags:
            return .folder_tags
        case .upload_limit:
            return nil
        case .grace_period:
            return nil
        case .emoji_status:
            return .emoji_status
        case .todo:
            return .todo
        case .ai_compose:
            return .ai_compose
        case .rich_formatting:
            return .rich_formatting
        case .limitedGift:
            return nil
        }
    }
    
}

public enum PremiumLogEvents  {
    case promo_screen_show(PremiumLogEventsSource)
    case promo_screen_tap(PremiumValue)
    case promo_screen_accept
    case promo_screen_fail
    
    public var value: String {
        switch self {
        case .promo_screen_show:
            return "promo_screen_show"
        case .promo_screen_tap:
            return "promo_screen_tap"
        case .promo_screen_accept:
            return "promo_screen_accept"
        case .promo_screen_fail:
            return "promo_screen_fail"
        }
    }
    
    
    public func send(context: (any AccountContextProtocol)) {

        let type = "premium.\(self.value)"
        switch self {
        case let .promo_screen_show(source):
            context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: type, peerId: context.peerId, data: [
                "premium_promo_order": context.premiumOrder.premiumValues.map { $0.rawValue },
                "source":source.value
            ])
        case let .promo_screen_tap(value):
            context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: type, peerId: context.peerId, data: [
                "item":value.rawValue
            ])
        case .promo_screen_fail, .promo_screen_accept:
            context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: type, peerId: context.peerId, data: [:])
        }

    }
}

extension PremiumValue {
    
    public var isBusiness: Bool {
        switch self {
        case .business_location, .business_hours, .quick_replies, .greeting_message, .away_message, .business_bots, .business_intro, .business_links:
            return true
        default:
            return false
        }
    }
    
    public func gradient(_ index: Int) -> [NSColor] {
        let colors:[NSColor] = [ NSColor(rgb: 0xef6922),
                                 NSColor(rgb: 0xD6593E),
                                 NSColor(rgb: 0xe95a2c),
                                 NSColor(rgb: 0xe74e33),
                                 NSColor(rgb: 0xe54837),
                                 NSColor(rgb: 0xe3433c),
                                 NSColor(rgb: 0xdb374b),
                                 NSColor(rgb: 0xcb3e6d),
                                 NSColor(rgb: 0xbc4395),
                                 NSColor(rgb: 0xab4ac4),
                                 NSColor(rgb: 0x9b4fed),
                                 NSColor(rgb: 0x7861ff),
                                 NSColor(rgb: 0x8958ff),
                                 NSColor(rgb: 0x676bff),
                                 NSColor(rgb: 0x4e8aea),
                                 NSColor(rgb: 0x5b79ff),
                                 NSColor(rgb: 0x4492ff),
                                 NSColor(rgb: 0x4397ea),
                                 NSColor(rgb: 0x429bd5),
                                 NSColor(rgb: 0x41a6a5),
                                 NSColor(rgb: 0x3eb26d),
                                 NSColor(rgb: 0x3dbd4a),
                                 NSColor(rgb: 0x51c736),
                                 NSColor(rgb: 0x5ed429)]
        return [colors[min(index, colors.count - 1)]]
    }
    
    public func businessGradient(_ index: Int) -> [NSColor] {
        let colors = [
            NSColor(red: 0, green: 0.478, blue: 1, alpha: 1),
            NSColor(red: 0.675, green: 0.392, blue: 0.953, alpha: 1),
            NSColor(red: 0.937, green: 0.412, blue: 0.133, alpha: 1),
            NSColor(red: 0.914, green: 0.365, blue: 0.267, alpha: 1),
            NSColor(red: 0.949, green: 0.51, blue: 0.165, alpha: 1),
            NSColor(red: 0.906, green: 0.584, blue: 0.098, alpha: 1),
            NSColor(red: 0.404, green: 0.42, blue: 1, alpha: 1),
            NSColor(rgb: 0x5a78ff)
        ]
        return [colors[index]]
    }
    
    public func icon(_ index: Int, business: Bool, presentation: TelegramPresentationTheme) -> CGImage {
        let image = self.image(presentation)
        let size = image.backingSize
        let img = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.clip(to: size.bounds, mask: image)
            
            let gradient: [NSColor] = self == .message_privacy ? [NSColor(rgb: 0x8958ff)] : (business ? businessGradient(index) : gradient(index))
            
            let colors = gradient.compactMap { $0.cgColor }

            if gradient.count == 1 {
                ctx.setFillColor(gradient[0].cgColor)
                ctx.fill(size.bounds)
            } else {
                let gradient = CGGradient.evenlySpaced(colors, colorSpace: deviceColorSpace)!
                
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: size.height), options: CGGradientDrawingOptions())
            }
            ctx.setBlendMode(.plusLighter)
            ctx.draw(TelegramThemeHooks.shared.image(.iconSettingsTileGradient).precomposed(flipVertical: true), in: size.bounds)
            ctx.setBlendMode(.overlay)
            ctx.draw(TelegramThemeHooks.shared.image(.iconSettingsTileBackdrop).precomposed(flipVertical: true), in: size.bounds)
            ctx.setBlendMode(.normal)
        })!
        
        let result = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.addPath(continuousRoundedRectPath(size.bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5.9))
            ctx.fillPath()
            
            ctx.draw(img, in: size.bounds)
        })!
        return business && presentation.colors.parent.isMonochrome ? monochromeIcon(result) : result
    }
    
    public func image(_ presentation: TelegramPresentationTheme) -> CGImage {
        switch self {
        case .double_limits:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingX2).precomposed(presentation.colors.accent)
        case .more_upload:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingFiles).precomposed(presentation.colors.accent)
        case .faster_download:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingSpeed).precomposed(presentation.colors.accent)
        case .voice_to_text:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingVoice).precomposed(presentation.colors.accent)
        case .no_ads:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingAds).precomposed(presentation.colors.accent)
        case .infinite_reactions:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingReactions).precomposed(presentation.colors.accent)
        case .emoji_status:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingStatus).precomposed(presentation.colors.accent)
        case .premium_stickers:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingStickers).precomposed(presentation.colors.accent)
        case .animated_emoji:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingEmoji).precomposed(presentation.colors.accent)
        case .advanced_chat_management:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingChats).precomposed(presentation.colors.accent)
        case .profile_badge:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingBadge).precomposed(presentation.colors.accent)
        case .animated_userpics:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingProfile).precomposed(presentation.colors.accent)
        case .translations:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingTranslations).precomposed(presentation.colors.accent)
        case .stories:
            return TelegramThemeHooks.shared.image(.iconPremiumStories).precomposed(presentation.colors.accent)
        case .wallpapers:
            return TelegramThemeHooks.shared.image(.iconPremiumWallpapers).precomposed(presentation.colors.accent)
        case .peer_colors:
            return TelegramThemeHooks.shared.image(.iconPremiumPeerColors).precomposed(presentation.colors.accent)
        case .saved_tags:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingTag).precomposed(presentation.colors.accent)
        case .last_seen:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingLastSeen).precomposed(presentation.colors.accent)
        case .message_privacy:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingMessagePrivacy).precomposed(presentation.colors.accent)
        case .pm_noforwards:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingNoforward).precomposed(presentation.colors.accent)
        case .business:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingBusiness).precomposed(presentation.colors.accent)
        case .business_location:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessLocation).precomposed(presentation.colors.accent)
        case .business_hours:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessHours).precomposed(presentation.colors.accent)
        case .quick_replies:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessQuickReply).precomposed(presentation.colors.accent)
        case .greeting_message:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessGreeting).precomposed(presentation.colors.accent)
        case .away_message:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessAway).precomposed(presentation.colors.accent)
        case .business_bots:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessBot).precomposed(presentation.colors.accent)
        case .business_intro:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessIntro).precomposed(presentation.colors.accent)
        case .business_links:
            return TelegramThemeHooks.shared.image(.iconPremiumBusinessLinks).precomposed(presentation.colors.accent)
        case .folder_tags:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingTag).precomposed(presentation.colors.accent)
        case .todo:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingTodo).precomposed(presentation.colors.accent)
        case .ai_compose:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingAI).precomposed(presentation.colors.accent)
        case .rich_formatting:
            return TelegramThemeHooks.shared.image(.iconPremiumBoardingArticle).precomposed(presentation.colors.accent)
        }
    }

    public func title(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .double_limits:
            return L.premium.boardingDoubleTitle
        case .more_upload:
            return L.premium.boardingFileSizeTitle
        case .faster_download:
            return L.premium.boardingDownloadTitle
        case .voice_to_text:
            return L.premium.boardingVoiceTitle
        case .no_ads:
            return L.premium.boardingNoAdsTitle
        case .infinite_reactions:
            return L.premium.boardingReactionsNewTitle
        case .premium_stickers:
            return L.premium.boardingStickersTitle
        case .emoji_status:
            return L.premium.boardingStatusTitle
        case .animated_emoji:
            return L.premium.boardingEmojiTitle
        case .advanced_chat_management:
            return L.premium.boardingChatsTitle
        case .profile_badge:
            return L.premium.boardingBadgeTitle
        case .animated_userpics:
            return L.premium.boardingAvatarTitle
        case .translations:
            return L.premium.boardingTranslateTitle
        case .stories:
            return L.premium.boardingStoriesTitle
        case .wallpapers:
            return L.premium.boardingWallpapersTitle
        case .peer_colors:
            return L.premium.boardingColorsTitle
        case .saved_tags:
            return L.premium.boardingSavedTagsTitle
        case .last_seen:
            return L.premium.boardingLastSeenTitle
        case .message_privacy:
            return L.premium.boardingMessagePrivacyTitle
        case .pm_noforwards:
            return L.premiumBoarding.disableSharing
        case .business:
            return L.premiumBoarding.businessTelegramBusiness
        case .business_location:
            return L.premiumBoarding.businessLocation
        case .business_hours:
            return L.premiumBoarding.businessOpeningHours
        case .quick_replies:
            return L.premiumBoarding.businessQuickReplies
        case .greeting_message:
            return L.premiumBoarding.businessGreetingMessages
        case .away_message:
            return L.premiumBoarding.businessAwayMessages
        case .business_bots:
            return L.premiumBoarding.businessChatBots
        case .business_intro:
            return L.premiumBoarding.businessIntro
        case .business_links:
            return L.premiumBoarding.businessLinks
        case .folder_tags:
            return L.premiumBoarding.tagFolders
        case .todo:
            return L.premiumBoarding.todo
        case .ai_compose:
            return L.premiumBoarding.aiToolsTitle
        case .rich_formatting:
            return L.premiumBoarding.richFormattingTitle
        }
    }
    public func info(_ limits: PremiumLimitConfig) -> String {
        switch self {
        case .double_limits:
            return L.premium.boardingDoubleInfo("\(limits.channels_limit_premium)", "\(limits.dialog_filters_limit_premium)", "\(limits.dialog_pinned_limit_premium)", "\(limits.channels_public_limit_premium)")
        case .more_upload:
            return L.premium.boardingFileSizeInfo(String.prettySized(with: limits.upload_max_fileparts_default, afterDot: 0, round: true))
        case .faster_download:
            return L.premium.boardingDownloadInfo
        case .voice_to_text:
            return L.premium.boardingVoiceInfo
        case .no_ads:
            return L.premium.boardingNoAdsInfo
        case .infinite_reactions:
            return L.premium.boardingReactionsNewInfo
        case .premium_stickers:
            return L.premium.boardingStickersInfo
        case .emoji_status:
            return L.premium.boardingStatusInfo
        case .animated_emoji:
            return L.premium.boardingEmojiInfo
        case .advanced_chat_management:
            return L.premium.boardingChatsInfo
        case .profile_badge:
            return L.premium.boardingBadgeInfo
        case .animated_userpics:
            return L.premium.boardingAvatarInfo
        case .translations:
            return L.premium.boardingTranslateInfo
        case .stories:
            return L.premium.boardingStoriesInfo
        case .wallpapers:
            return L.premium.boardingWallpapersInfo
        case .peer_colors:
            return L.premium.boardingColorsInfo
        case .saved_tags:
            return L.premium.boardingSavedTagsInfo
        case .last_seen:
            return L.premium.boardingLastSeenInfo
        case .message_privacy:
            return L.premium.boardingMessagePrivacyInfo
        case .pm_noforwards:
            return L.premiumBoarding.disableSharingInfo
        case .business:
            return L.premiumBoarding.businessTelegramBusinessInfo
        case .business_location:
            return L.premiumBoarding.businessLocationInfo
        case .business_hours:
            return L.premiumBoarding.businessOpeningHoursInfo
        case .quick_replies:
            return L.premiumBoarding.businessQuickRepliesInfo
        case .greeting_message:
            return L.premiumBoarding.businessGreetingMessagesInfo
        case .away_message:
            return L.premiumBoarding.businessAwayMessagesInfo
        case .business_bots:
            return L.premiumBoarding.businessChatBotsInfo
        case .business_intro:
            return L.premiumBoarding.businessIntroInfo
        case .business_links:
            return L.premiumBoarding.businessLinksInfo
        case .folder_tags:
            return L.premiumBoarding.tagFoldersInfo
        case .todo:
            return L.premiumBoarding.todoInfo
        case .ai_compose:
            return L.premiumBoarding.aiToolsInfo
        case .rich_formatting:
            return L.premiumBoarding.richFormattingInfo
        }
    }
}

public enum PremiumBoardingEntryTag {
    case toggleAds
}

public func findPremiumBoarding(in window: Window?, isAboveTo modal: ModalViewController? = nil) -> LoomModalController? {
    let windows = window.map { [$0] } ?? NSApp.windows.compactMap { $0 as? Window }
    for window in windows {
        let controllers = activeModalControllers(for: window)
        let start = modal.flatMap { modal in controllers.firstIndex(where: { $0 === modal }).map { $0 + 1 } } ?? 0
        if let found = controllers.dropFirst(start).compactMap({ $0 as? LoomModalController }).first(where: { $0.screen.screenId == "premium.boarding" }) {
            return found
        }
    }
    return nil
}

public func prem(with controller: ViewController?, for window: Window, morphSource: (() -> NSView?)? = nil) {
    guard let controller = controller as? ModalViewController else { return }
    let context = (controller as? LoomModalController)?.screen.account as? any AccountContextProtocol
    if context?.premiumIsBlocked == true {
        showModalText(for: window, text: L.premium.boardingPaymentNotAvailalbe)
    } else {
        showModal(with: controller, for: window, morphSource: morphSource)
    }
}
