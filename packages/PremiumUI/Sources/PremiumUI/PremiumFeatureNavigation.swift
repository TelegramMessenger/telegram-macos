import AppAnalytics
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramTheme
import TGUIKit

public extension PremiumAppActions {
    static func installBoarding() {
        AppActions.register(.featureShowPremiumBoarding) { context, input in
            let (window, source, openFeatures, presentation, analyticsContext) = input
            if let analyticsContext {
                prem(with: PremiumBoardingController(context: context, source: (source ?? .settings).logSource, openFeatures: openFeatures, presentation: presentation ?? theme, analyticsContext: analyticsContext), for: window)
            } else {
                prem(with: PremiumBoardingController(context: context, source: (source ?? .settings).logSource, openFeatures: openFeatures, presentation: presentation ?? theme), for: window)
            }
        }
        AppActions.register(.featureShowProfilePremiumBoarding) { context, peerId in
            if let controller = PremiumBoardingController(context: context, source: .profile(peerId)) as? ModalViewController {
                showModal(with: controller, for: context.window)
            }
        }
        AppActions.register(.featureShowSavedTagsPremiumBoarding) { context, input in
            prem(with: PremiumBoardingController(context: context, source: .saved_tags, openFeatures: true, analyticsContext: input.0), for: context.window, morphSource: input.1)
        }
    }

    static func installLimit() {
        AppActions.register(.featureShowPremiumLimit) { context, input in
            let (kind, analyticsContext) = input
            if let analyticsContext {
                let presentation = analyticsContext.beginPresentation()
                if context.isPremium {
                    withExtendedLifetime(presentation) {
                        showPremiumLimit(context: context, type: kind.limitType)
                    }
                } else if let controller = LoomScreens.modal("premium.limit", context: context, native: ["type": kind.limitType, "analyticsContext": analyticsContext]) {
                    controller.analyticsContext = analyticsContext
                    let onDeinit = controller.onDeinit
                    controller.onDeinit = {
                        onDeinit?()
                        presentation.end()
                    }
                    showModal(with: controller, for: context.window)
                } else {
                    presentation.end()
                }
            } else {
                showPremiumLimit(context: context, type: kind.limitType)
            }
        }
    }
}

extension PremiumBoardingSource {
    var logSource: PremiumLogEventsSource {
        switch self {
        case .settings: return .settings
        case .noAds: return .no_ads
        case .gracePeriod: return .grace_period
        case .storyViewers: return .story_viewers
        case .storiesStealthMode: return .stories__stealth_mode
        case .storiesSaveToGallery: return .stories__save_to_gallery
        case .premiumStickers: return .premium_stickers
        case .premiumEmoji: return .premium_emoji
        case .storiesQuality: return .stories_quality
        case .savedTags: return .saved_tags
        case .messageEffects: return .message_effects
        case .aiCompose: return .ai_compose
        case .translations: return .translations
        case .noforwards: return .noforwards
        case let .channelBoost(peerId): return .channel_boost(peerId)
        }
    }
}

extension PremiumLimitKind {
    var limitType: PremiumLimitController.LimitType {
        switch self {
        case .pin: return .pin
        case .pinInArchive: return .pinInArchive
        case .savedGifs: return .savedGifs
        case .folders: return .folders
        case .chatInFolders: return .chatInFolders
        case let .pinInFolders(groupId): return .pinInFolders(groupId)
        case .faveStickers: return .faveStickers
        case .publicLink: return .publicLink
        case .channels: return .channels
        case let .uploadFile(size): return .uploadFile(size)
        case let .caption(length): return .caption(length)
        case let .about(length): return .about(length)
        case let .accounts(count): return .accounts(count)
        case .sharedFolders: return .sharedFolders
        case .sharedInvites: return .sharedInvites
        }
    }
}
