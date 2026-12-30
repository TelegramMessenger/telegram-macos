import FeatureNavigation
import InputDataUI
import TelegramContext

public extension PremiumAppActions {
    static func installLimit() {
        AppActions.register(.featureShowPremiumLimit) { context, input in
            let (kind, analyticsContext) = input
            guard let analyticsContext else { return showPremiumLimit(context: context, type: kind) }
            if context.isPremium {
                analyticsContext.withPresentation { showPremiumLimit(context: context, type: kind) }
            } else if let controller = LoomScreens.modal("premium.limit", context: context, state: ["limit": premiumLimitState(kind, context: context)]) {
                controller.adoptAnalyticsPresentation(analyticsContext)
                LoomScreens.present(controller, for: context.hostWindow)
            }
        }
    }
}
