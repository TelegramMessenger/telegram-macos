import AppAnalytics
import FeatureNavigation
import InputDataUI
import TelegramContext

public enum InactiveChannelsAppActions {
    public static func install() {
        AppActions.register(.featureShowInactiveChannels) { context, input in
            let source: InactiveSource
            switch input.0 {
            case .join: source = .join
            case .create: source = .create
            case .upgrade: source = .upgrade
            }
            if let analyticsContext = input.1 {
                showInactiveChannels(context: context, source: source, analyticsContext: analyticsContext)
            } else {
                showInactiveChannels(context: context, source: source)
            }
        }
    }
}
