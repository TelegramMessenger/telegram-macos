import PlatformServices
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils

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
