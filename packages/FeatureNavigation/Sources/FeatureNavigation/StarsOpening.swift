import AppAnalytics
import InputDataUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore

public enum StarsListSource: Equatable {
    case account
    case buy(suffix: String? = nil, amount: Int64? = nil)
    case purchase(EnginePeer, Int64)
    case purchaseSubscribe(EnginePeer, Int64)
    case prolongSubscription(EnginePeer, Int64)
    case gift(EnginePeer)
    case reactions(EnginePeer, Int64)

    public func isUnavailable(_ context: any AccountContextProtocol) -> Bool {
        switch self {
        case .purchase, .purchaseSubscribe, .prolongSubscription, .reactions: return context.appConfiguration.getBoolValue("stars_spend_topup_invoice_disabled", orElse: false)
        default: return false
        }
    }
}

public extension AccountContextProtocol {
    func showStars(_ source: StarsListSource = .account, currency: CurrencyAmount.Currency = .stars, in window: PlatformWindow? = nil, from origin: LoomModalSource = .automatic, analyticsContext: AnalyticsContext? = nil, closed: ((_ purchased: Bool) -> Void)? = nil) {
        let window = window ?? hostWindow
        #if !APP_STORE
        guard !source.isUnavailable(self) else {
            LoomAppUI.info(L.star.listSpendTopupUnavailable, for: window)
            closed?(false)
            return
        }
        #endif
        var purchased = false
        let onPurchased = {
            if !purchased { purchased = true; closed?(true) }
        }
        let presentation = analyticsContext?.beginPresentation()
        guard let controller = LoomScreens.modal("stars.list", context: self, native: ["currency": currency, "source": source, "analyticsContext": analyticsContext as Any, "onPurchased": closed.map { _ in onPurchased } as Any]) else {
            closed?(false)
            presentation?.end()
            return
        }
        if let analyticsContext {
            controller.analyticsContext = analyticsContext
            controller.screen.analyticsContext = analyticsContext
        }
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            if !purchased { closed?(false) }
            presentation?.end()
        }
        LoomScreens.present(controller, for: window, source: origin)
    }
}
