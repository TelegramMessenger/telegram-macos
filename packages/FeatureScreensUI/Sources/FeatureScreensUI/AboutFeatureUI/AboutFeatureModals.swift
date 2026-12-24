import AppAnalytics
import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import Postbox
import TelegramContext

public extension AppAction where Input == (String, AnalyticsContext), Output == Bool { static var aboutFeatureOpenLink: Self { .init("aboutFeature.openLink") } }

func aboutFeature(_ kind: String, environment: LoomUIEnvironment?, context: any AccountContextProtocol, analytics origin: AnalyticsContext, onResult: @escaping (Value) -> Void) -> LoomScreenModal? {
    guard let environment else { return nil }
    let modal = LoomScreens.modal("about.feature", environment: environment, account: context, state: ["kind": .string(kind), "premium": .bool(context.isPremium)], native: ["analyticsContext": origin], onResult: onResult)
    modal?.screen.onPublish = { [weak screen = modal?.screen] in if let url = $0.asString, AppActions.perform(.aboutFeatureOpenLink, context, (url, origin)) == true { _ = screen?.handle("linked") } }
    return modal
}

private func presentFeature(_ kind: String, context: any AccountContextProtocol, window: PlatformWindow, analytics: AnalyticsContext? = nil, confirmed: @escaping () -> Void = {}) {
    let origin = TranslateAnalytics.capture(context, inherited: analytics)
    origin.withPresentation {
        aboutFeature(kind, environment: (context as? LoomUIContextProviding)?.loomUI, context: context, analytics: origin) { if $0 == .bool(true) { confirmed() } }.map { LoomScreens.present($0, for: window) }
    }
}

public func showAboutCocoonModal(context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil) { presentFeature("cocoon", context: context, window: context.window, analytics: analyticsContext) }

public func showDisableSharingModal(context: any AccountContextProtocol, peerId _: PeerId, toggle: @escaping (Bool) -> Void) { presentFeature("sharing", context: context, window: context.window) { toggle(true) } }

public func showFirstGramsModal(context: any AccountContextProtocol, window: PlatformWindow) { presentFeature("grams", context: context, window: window) }
