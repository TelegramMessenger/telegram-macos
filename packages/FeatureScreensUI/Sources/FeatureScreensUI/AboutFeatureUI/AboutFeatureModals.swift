import AppAnalytics
import InputDataUI
import LoomAppKit
import Postbox
import TelegramContext

public extension AppAction where Input == (String, AnalyticsContext), Output == Bool { static var aboutFeatureOpenLink: Self { .init("aboutFeature.openLink") } }

private func presentFeature(_ kind: String, context: any AccountContextProtocol, window: Window, analytics: AnalyticsContext? = nil, toggle: ((Bool) -> Void)? = nil) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    let origin = TranslateAnalytics.capture(context, inherited: analytics)
    origin.withPresentation {
        guard let modal = LoomScreens.make(.bundled(id: "about.feature", bundle: .module), environment: environment, account: context,
            state: ["kind": .string(kind), "premium": .bool(context.isPremium)],
            modal: origin.makeFeatureModal) as? LoomScreenModal else { return }
        modal.screen.onPublish = { [weak screen = modal.screen] value in
            if kind == "sharing", value == .bool(true), context.isPremium { toggle?(true) }
            if kind == "cocoon", let url = value.asString, AppActions.perform(.aboutFeatureOpenLink, context, (url, origin)) == true { _ = screen?.handle("linked") }
        }
        LoomScreens.present(modal, for: window)
    }
}

public func showAboutCocoonModal(context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil) {
    presentFeature("cocoon", context: context, window: context.window, analytics: analyticsContext)
}

public func showDisableSharingModal(context: any AccountContextProtocol, peerId _: PeerId, toggle: @escaping (Bool) -> Void) {
    presentFeature("sharing", context: context, window: context.window, toggle: toggle)
}

public func showFirstGramsModal(context: any AccountContextProtocol, window: Window) { presentFeature("grams", context: context, window: window) }
