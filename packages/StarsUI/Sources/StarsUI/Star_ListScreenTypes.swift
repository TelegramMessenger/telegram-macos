import PlatformServices
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils

public enum Star_ListScreenSource: Equatable {
    case buy(suffix: String?, amount: Int64?)
    case purchase(EnginePeer, Int64)
    case purchaseSubscribe(EnginePeer, Int64)
    case account
    case prolongSubscription(EnginePeer, Int64)
    case gift(EnginePeer)
    case reactions(EnginePeer, Int64)

    public var spendPurposePeerId: PeerId? {
        switch self {
        case let .purchase(peer, _), let .purchaseSubscribe(peer, _), let .prolongSubscription(peer, _), let .reactions(peer, _):
            return peer.id
        default:
            return nil
        }
    }
}

public func tonWalletWithdrawalPasswordError(_ error: WithdrawTonRevenueToWalletError) -> String {
    switch error {
    case .invalidPassword: return "wrong"
    case .twoStepAuthMissing: return L.star.listScreenTwoStepVerificationRequired
    case let .twoStepAuthTooFresh(seconds): return L.star.listScreenPasswordChangedRecently(timeIntervalString(Int(seconds)))
    case let .authSessionTooFresh(seconds): return L.star.listScreenSignedInRecently(timeIntervalString(Int(seconds)))
    case .temporaryPasswordRejected: return L.star.listScreenAuthorizationExpired
    case .walletCreating: return L.star.listScreenWalletCreating
    case .walletUnavailable: return L.account.viewControllerWalletUnavailable
    case .amountTooSmall: return L.star.listScreenBelowWithdrawalMinimum
    case .amountTooLarge: return L.star.listScreenAboveWithdrawalLimit
    case .limitExceeded: return L.login.floodWait
    case .unavailable, .outcomeUnknown, .generic: return ""
    }
}

func starsSpendTopupInvoiceDisabled(context: any AccountContextProtocol, source: Star_ListScreenSource) -> Bool {
    return source.spendPurposePeerId != nil && context.appConfiguration.getBoolValue("stars_spend_topup_invoice_disabled", orElse: false)
}

public func showStarsTopup(context: any AccountContextProtocol, currency: CurrencyAmount.Currency = .stars, source: Star_ListScreenSource, for window: PlatformWindow) {
    #if !APP_STORE
    if starsSpendTopupInvoiceDisabled(context: context, source: source) {
        LoomAppUI.info(L.star.listSpendTopupUnavailable, for: window)
        return
    }
    #endif
    if let controller = LoomScreens.modal("stars.list", context: context, native: ["currency": currency, "source": source]) {
        LoomScreens.present(controller, for: window)
    }
}
