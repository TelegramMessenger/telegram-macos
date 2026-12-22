import AppAnalytics
import InputDataUI
import LoomAppKit
import Postbox
import TelegramContext

public extension AppAction where Input == (String, AnalyticsContext), Output == Bool { static var aboutFeatureOpenLink: Self { .init("aboutFeature.openLink") } }

extension FeatureLoomScreens {
    static func aboutFeature(_: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let origin: AnalyticsContext = args.native("analyticsContext") else { return nil }
        return LoomScreenConfiguration(state: ["premium": .bool(context.isPremium)], modal: origin.makeFeatureModal, configure: {
            guard let screen = ($0 as? LoomScreenModal)?.screen else { return }
            screen.onPublish = { [weak screen] in if let url = $0.asString, AppActions.perform(.aboutFeatureOpenLink, context, (url, origin)) == true { _ = screen?.handle("linked") } }
        })
    }
}

private func presentFeature(_ kind: String, context: any AccountContextProtocol, window: Window, analytics: AnalyticsContext? = nil, confirmed: @escaping () -> Void = {}) {
    let origin = TranslateAnalytics.capture(context, inherited: analytics)
    origin.withPresentation {
        LoomScreens.present("about.feature", context: context, state: ["kind": .string(kind)], native: ["analyticsContext": origin], window: window, onResult: { if $0 == .bool(true) { confirmed() } })
    }
}

public func showAboutCocoonModal(context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil) { presentFeature("cocoon", context: context, window: context.window, analytics: analyticsContext) }

public func showDisableSharingModal(context: any AccountContextProtocol, peerId _: PeerId, toggle: @escaping (Bool) -> Void) { presentFeature("sharing", context: context, window: context.window) { toggle(true) } }

public func showFirstGramsModal(context: any AccountContextProtocol, window: Window) { presentFeature("grams", context: context, window: window) }
