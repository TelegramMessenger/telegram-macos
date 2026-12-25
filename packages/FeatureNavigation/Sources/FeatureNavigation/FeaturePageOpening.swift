import AppAnalytics
import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import Postbox
import TelegramContext

public extension AppAction where Input == (String, AnalyticsContext), Output == Bool { static var aboutFeatureOpenLink: Self { .init("aboutFeature.openLink") } }

public func aboutFeature(_ kind: String, environment: LoomUIEnvironment?, context: any AccountContextProtocol, analytics origin: AnalyticsContext, onResult: @escaping (Value) -> Void) -> LoomScreenModal? {
    guard let environment else { return nil }
    let modal = LoomScreens.modal("about.feature", environment: environment, account: context, state: ["kind": .string(kind), "premium": .bool(context.isPremium)], native: ["analyticsContext": origin], onResult: onResult)
    modal?.screen.onPublish = { [weak screen = modal?.screen] in if let url = $0.asString, AppActions.perform(.aboutFeatureOpenLink, context, (url, origin)) == true { _ = screen?.handle("linked") } }
    return modal
}

public extension AccountContextProtocol {
    func openFeaturePage(_ kind: String, analytics: AnalyticsContext? = nil, confirmed: @escaping () -> Void = {}) {
        let origin = Analytics.shared.captureContext(engine: engine, peerId: peerId, inherited: analytics ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        aboutFeature(kind, environment: (self as? LoomUIContextProviding)?.loomUI, context: self, analytics: origin) { if $0 == .bool(true) { confirmed() } }.map { LoomScreens.present($0, for: hostWindow) }
    }
}
