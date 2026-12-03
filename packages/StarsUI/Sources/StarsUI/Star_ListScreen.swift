import AppAnalytics
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore

public func Star_ListScreen(context: any AccountContextProtocol, currency: CurrencyAmount.Currency = .stars, source: Star_ListScreenSource) -> LoomModalController? {
    return Star_ListScreen(context: context, currency: currency, source: source, analyticsContext: nil)
}

public func Star_ListScreen(context: any AccountContextProtocol, currency: CurrencyAmount.Currency = .stars, source: Star_ListScreenSource, analyticsContext: AnalyticsContext?, onPurchased: (() -> Void)? = nil) -> LoomModalController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = Star_ListScreenLoomLibrary.make(context: context, currency: currency, source: source, analyticsContext: analyticsContext, onPurchased: onPurchased)
    return LoomScreens.make(
        .bundled(id: "stars.list", bundle: .module),
        environment: environment,
        account: context,
        libraries: config.libraries,
        media: config.media,
        layers: config.layers,
        images: config.images,
        modal: config.modal,
        aboveNativesInScrolls: true,
        meta: ["analytics": .string(config.analyticsScreen)]
    ) as? LoomModalController
}
