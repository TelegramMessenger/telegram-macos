import ModalAlerts
import CurrencyFormat
import DateUtils
import InputDataUI
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum Star_TransactionType: Equatable {
    public enum Source: String, Equatable {
        case peer
        case appstore
        case fragment
        case playmarket
        case premiumbot
        case unknown
        case ads
        case apiLimitExtension
    }
    case incoming(Source)
    case outgoing(Source)

    public var source: Source {
        switch self {
        case .incoming(let source):
            return source
        case .outgoing(let source):
            return source
        }
    }
}

public struct Star_Transaction: Equatable {
    public let id: String
    public let currency: CurrencyAmount.Currency
    public let amount: StarsAmount
    public let date: Int32
    public let name: String
    public let peer: EnginePeer?
    public let type: Star_TransactionType
    public let native: StarsContext.State.Transaction

    public init(id: String, currency: CurrencyAmount.Currency, amount: StarsAmount, date: Int32, name: String, peer: EnginePeer?, type: Star_TransactionType, native: StarsContext.State.Transaction) {
        self.id = id
        self.currency = currency
        self.amount = amount
        self.date = date
        self.name = name
        self.peer = peer
        self.type = type
        self.native = native
    }
}

public struct Star_Subscription: Equatable {
    public enum State: Equatable {
        case active(refulfil: Bool)
        case cancelled(refulfil: Bool)
        case expired
    }
    public let id: String
    public let peer: EnginePeer
    public let amount: StarsAmount
    public let date: Int32
    public let renewDate: Int32
    public let state: State
    public let native: StarsContext.State.Subscription

    public init(id: String, peer: EnginePeer, amount: StarsAmount, date: Int32, renewDate: Int32, state: State, native: StarsContext.State.Subscription) {
        self.id = id
        self.peer = peer
        self.amount = amount
        self.date = date
        self.renewDate = renewDate
        self.state = state
        self.native = native
    }
}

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

public func tonWalletWithdrawalPasswordError(_ error: WithdrawTonRevenueToWalletError) -> InputPasswordValueError {
    switch error {
    case .invalidPassword:
        return .wrong
    case .twoStepAuthMissing:
        return .custom(L.star.listScreenTwoStepVerificationRequired)
    case let .twoStepAuthTooFresh(seconds):
        return .custom(L.star.listScreenPasswordChangedRecently(timeIntervalString(Int(seconds))))
    case let .authSessionTooFresh(seconds):
        return .custom(L.star.listScreenSignedInRecently(timeIntervalString(Int(seconds))))
    case .temporaryPasswordRejected:
        return .custom(L.star.listScreenAuthorizationExpired)
    case .walletCreating:
        return .custom(L.star.listScreenWalletCreating)
    case .walletUnavailable:
        return .custom(L.account.viewControllerWalletUnavailable)
    case .amountTooSmall:
        return .custom(L.star.listScreenBelowWithdrawalMinimum)
    case .amountTooLarge:
        return .custom(L.star.listScreenAboveWithdrawalLimit)
    case .limitExceeded:
        return .custom(L.login.floodWait)
    case .unavailable, .outcomeUnknown, .generic:
        return .generic
    }
}

public func starsSpendTopupInvoiceDisabled(context: any AccountContextProtocol, source: Star_ListScreenSource) -> Bool {
    return source.spendPurposePeerId != nil && context.appConfiguration.getBoolValue("stars_spend_topup_invoice_disabled", orElse: false)
}

public func showStarsTopup(context: any AccountContextProtocol, currency: CurrencyAmount.Currency = .stars, source: Star_ListScreenSource, for window: Window) {
    #if !APP_STORE
    if starsSpendTopupInvoiceDisabled(context: context, source: source) {
        alert(for: window, info: L.star.listSpendTopupUnavailable)
        return
    }
    #endif
    if let controller = Star_ListScreen(context: context, currency: currency, source: source) {
        showModal(with: controller, for: window)
    }
}
