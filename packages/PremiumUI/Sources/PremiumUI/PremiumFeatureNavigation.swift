import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramTheme

public extension PremiumAppActions {
    static func installLimit() {
        AppActions.register(.featureShowPremiumLimit) { context, input in
            let (kind, analyticsContext) = input
            guard let analyticsContext else { return showPremiumLimit(context: context, type: kind) }
            let presentation = analyticsContext.beginPresentation()
            if context.isPremium {
                withExtendedLifetime(presentation) { showPremiumLimit(context: context, type: kind) }
            } else if let controller = LoomScreens.modal("premium.limit", context: context, state: ["limit": premiumLimitState(kind, context: context)]) {
                controller.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = { onDeinit?(); presentation.end() }
                LoomScreens.present(controller, for: context.hostWindow)
            } else {
                presentation.end()
            }
        }
    }
}
