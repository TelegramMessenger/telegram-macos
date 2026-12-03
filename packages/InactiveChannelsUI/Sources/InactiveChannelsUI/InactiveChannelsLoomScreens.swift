import AppAnalytics
import InputDataUI

public enum InactiveChannelsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("channel.inactive", bundle: .module) { context, arguments in
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            return InactiveChannelsLoomLibrary.make(context: context, analyticsContext: analyticsContext)
        }
    }
}
