import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramTheme

public extension PremiumAppActions {
    static func installBoarding() {
        AppActions.register(.featureShowPremiumBoarding) { context, input in
            let (window, source, openFeatures, presentation, analyticsContext) = input
            prem(with: PremiumBoardingController(context: context, source: (source ?? .settings).logSource, openFeatures: openFeatures, presentation: presentation ?? theme, analyticsContext: analyticsContext), for: window)
        }
        AppActions.register(.featureShowProfilePremiumBoarding) { context, peerId in
            if let controller = PremiumBoardingController(context: context, source: .profile(peerId)) as? ModalPresentable {
                LoomScreens.present(controller, for: context.window)
            }
        }
        AppActions.register(.featureShowSavedTagsPremiumBoarding) { context, input in
            prem(with: PremiumBoardingController(context: context, source: .saved_tags, openFeatures: true, analyticsContext: input.0), for: context.window, morphSource: input.1)
        }
    }

    static func installLimit() {
        AppActions.register(.featureShowPremiumLimit) { context, input in
            let (kind, analyticsContext) = input
            guard let analyticsContext else { return showPremiumLimit(context: context, type: kind) }
            let presentation = analyticsContext.beginPresentation()
            if context.isPremium {
                withExtendedLifetime(presentation) { showPremiumLimit(context: context, type: kind) }
            } else if let controller = LoomScreens.modal("premium.limit", context: context, native: ["type": kind, "analyticsContext": analyticsContext]) {
                controller.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = { onDeinit?(); presentation.end() }
                LoomScreens.present(controller, for: context.window)
            } else {
                presentation.end()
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
