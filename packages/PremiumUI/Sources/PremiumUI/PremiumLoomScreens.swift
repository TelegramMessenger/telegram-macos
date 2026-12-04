import AppAnalytics
import InputDataUI

public enum PremiumLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("premium.lock", bundle: .module)
        LoomScreenRegistry.register("premium.limit", bundle: .module) { context, arguments in
            let type = arguments.native("type", as: PremiumLimitController.LimitType.self) ?? .channels
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            return PremiumLimitLoomLibrary.make(context: context, type: type, analyticsContext: analyticsContext)
        }
    }
}
