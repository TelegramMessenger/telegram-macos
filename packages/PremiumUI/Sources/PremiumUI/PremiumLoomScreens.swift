import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import TelegramContext
import TelegramTheme

public enum PremiumLoomScreens {
    public static func register() {
        AppActions.register(.featureFileSizeLimitExceed) { fileSizeLimitExceed(context: $0, fileSize: $1) }
        AppActions.register(.featureShowFileLimit) { showFileLimit(context: $0, fileSize: $1) }
    }

    public static func install(_ libraries: LoomLibraries, window: @escaping (LoomCall) -> PlatformWindow?, account: @escaping (LoomCall) -> (any AccountContextProtocol)?) {
        libraries.implementAction("navigate.premium") { args, call in
            guard let context = account(call), let window = window(call) else { return }
            let anchor: LoomModalSource? = args.count > 3 ? (call.origin as? LoomView).map { .element(args[3].text, in: $0) } : nil
            context.showPremium(PremiumLogEventsSource(loomName: args.first?.text ?? ""), features: args.count > 1 && args[1].isTruthy, in: window,
                                theme: args.count > 2 && args[2].text == "dark" ? TelegramThemeHooks.shared.darkAppearance() : theme, analyticsContext: call.ownerScreen?.analyticsContext, from: anchor ?? .automatic)
        }
    }
}
