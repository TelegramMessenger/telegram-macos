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
        AppActions.register(.featureShowPremiumBoardingPrompt) { context, input in
            let controller = LoomScreens.controller("premium.boarding", context: context, state: ["openFeatures": .bool(input.2)], native: ["source": source(input.1), "analytics": input.3 as Any])
            prem(with: controller, for: input.0, morphSource: input.4)
        }
        AppActions.register(.featureShowPremiumBoardingPromptFromRegion) { context, input in
            let controller = LoomScreens.controller("premium.boarding", context: context, state: ["openFeatures": .bool(input.2)], native: ["source": source(input.1), "analytics": input.3 as Any])
            prem(with: controller, for: input.0, morphRegion: input.4)
        }
        AppActions.register(.featureFileSizeLimitExceed) { fileSizeLimitExceed(context: $0, fileSize: $1) }
        AppActions.register(.featureShowFileLimit) { showFileLimit(context: $0, fileSize: $1) }
    }
}
