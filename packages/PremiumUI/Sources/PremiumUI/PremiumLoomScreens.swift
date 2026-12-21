import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramTheme

public enum PremiumLoomScreens {
    private static func source(_ prompt: FeaturePremiumBoardingPrompt) -> PremiumLogEventsSource {
        switch prompt {
        case .settings: return .settings
        case .todo: return .todo
        case .uploadLimit: return .upload_limit
        case .businessIntro: return .business_intro
        case .sendAs: return .send_as
        case .richFormatting: return .rich_formatting
        }
    }

    public static func register() {
        LoomScreenRegistry.registerScreen("premium.boarding", bundle: .module, requiresAccount: true) { environment, arguments in
            guard let context = arguments.context, let source: PremiumLogEventsSource = arguments.native("source") else { return nil }
            return PremiumBoardingSession.configuration(context: context, environment: environment, source: source,
                openFeatures: arguments.native("openFeatures") ?? false, presentation: arguments.native("theme") ?? theme,
                focus: arguments.native("focus"), analyticsContext: arguments.native("analytics"))
        }
        LoomScreenRegistry.register("premium.lock", bundle: .module)
        LoomScreenRegistry.registerScreen("premium.privacy_upsell", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(libraries: premiumPrivacyLibraries(context))
        }
        LoomScreenRegistry.registerScreen("premium.limit", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(state: ["limit": premiumLimitState(arguments.native("type", as: PremiumLimitController.LimitType.self) ?? .channels, context: context)])
        }
        AppActions.register(.featureShowPremiumBoardingPrompt) { context, input in
            let controller = PremiumBoardingController(context: context, source: source(input.1), openFeatures: input.2, analyticsContext: input.3)
            prem(with: controller, for: input.0, morphSource: input.4)
        }
        AppActions.register(.featureShowPremiumBoardingPromptFromRegion) { context, input in
            let controller = PremiumBoardingController(context: context, source: source(input.1), openFeatures: input.2, analyticsContext: input.3)
            prem(with: controller, for: input.0, morphRegion: input.4)
        }
        AppActions.register(.featureFileSizeLimitExceed) { fileSizeLimitExceed(context: $0, fileSize: $1) }
        AppActions.register(.featureShowFileLimit) { showFileLimit(context: $0, fileSize: $1) }
    }
}
