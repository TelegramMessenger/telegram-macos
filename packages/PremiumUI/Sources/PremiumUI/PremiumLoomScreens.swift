import AppAnalytics
import Cocoa
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public enum PremiumLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("premium.lock", bundle: .module)
        LoomScreenRegistry.register("premium.limit", bundle: .module) { context, arguments in
            let type = arguments.native("type", as: PremiumLimitController.LimitType.self) ?? .channels
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            return PremiumLimitLoomLibrary.make(context: context, type: type, analyticsContext: analyticsContext)
        }
        AppActions.register(.featureShowPremiumBoardingPrompt) { context, input in
            let source: PremiumLogEventsSource
            switch input.1 {
            case .settings: source = .settings
            case .todo: source = .todo
            case .uploadLimit: source = .upload_limit
            case .businessIntro: source = .business_intro
            case .sendAs: source = .send_as
            case .richFormatting: source = .rich_formatting
            }
            prem(
                with: PremiumBoardingController(
                    context: context,
                    source: source,
                    openFeatures: input.2,
                    analyticsContext: input.3
                ),
                for: input.0,
                morphSource: input.4
            )
        }
        AppActions.register(.featureMakePremiumShowReadStatusModal) { context, peer in
            PremiumShowStatusController(context: context, peer: peer, source: .read)
        }
        AppActions.register(.featureFileSizeLimitExceed) { context, fileSize in
            fileSizeLimitExceed(context: context, fileSize: fileSize)
        }
        AppActions.register(.featureShowFileLimit) { context, fileSize in
            showFileLimit(context: context, fileSize: fileSize)
        }
    }
}
