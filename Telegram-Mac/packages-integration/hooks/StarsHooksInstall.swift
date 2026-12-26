import AppWiring
import LoomUI
import PlatformServices
import TelegramCore
import SwiftSignalKit
import StarsUI
import InputDataUI
import AppAnalytics
import WalletUI
import WalletContext
import TelegramContext
import TelegramTheme
import TelegramCoreBackend

func installStarsUIHooks() {
    StarsHooks.onchainGiftTransferAddress = { address in
        guard #available(macOS 10.15, *) else { return nil }
        return WalletContext.transferAddress(from: address)
    }
    #if APP_STORE
    StarGift.UniqueGift.resaleOnlyForStars = true
    #endif
}

@available(macOS 10.15, *)
func giftWalletAddress(_ context: any AccountContextProtocol) -> String? {
    guard let wallet = (context as? AccountContext)?.walletContext, case let .wallet(info) = wallet.stateValue.phase else { return nil }
    return info.address
}

@available(macOS 10.15, *)
private func confirmMoveGiftToWallet(context: AccountContext, window: PlatformWindow, reference: StarGiftReference, giftsContext: ProfileGiftsContext, address: String, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    guard giftWalletAddress(context) == address else {
        LoomAppUI.info(L.wallet.settingsControllerWalletChangedInfo, title: L.wallet.settingsControllerWalletChanged, for: window) { _ in presentation.end() }
        return
    }
    let withdraw: (String?) -> Signal<Never, WithdrawStarGiftError> = { password in
        return context.engine.wallet.getState()
        |> mapError { _ -> WithdrawStarGiftError in .generic }
        |> deliverOnMainQueue
        |> mapToSignal { state -> Signal<Never, WithdrawStarGiftError> in
            guard case let .ready(_, _, _, currentAddress, _, _) = state,
                  currentAddress == address,
                  giftWalletAddress(context) == address else { return .fail(.serverProvided(text: L.wallet.settingsControllerWalletChangedInfo)) }
            return giftsContext.withdrawStarGift(reference: reference, keepOnProfile: false, password: password)
        }
        |> deliverOnMainQueue
    }
    let errorValue: (WithdrawStarGiftError) -> String = { error in
        switch error {
        case .invalidPassword: return "wrong"
        case .limitExceeded: return L.twoStepAuth.floodError
        case let .serverProvided(text): return text
        default: return L.unscoped.unknownError
        }
    }
    let moved = {
        let feedbackPresentation = analyticsContext.beginPresentation()
        LoomModals.closeAll(in: window)
        LoomAppUI.toast(L.gift.moveToWalletSuccess, button: L.alert.view, for: window, callback: { _ in
            withExtendedLifetime(feedbackPresentation) {
                WalletUI.showWallet(context: context, walletContext: context.walletContext, for: window, analyticsContext: analyticsContext, opensCollectibles: true)
            }
        })
    }
    let requestPassword = {
        requestGiftPassword(context: context, window: window, title: L.monetization.withdrawEnterPasswordTitle, analyticsContext: analyticsContext) { value in
            withdraw(value) |> mapError(errorValue) |> afterCompleted(moved)
        }
    }
    guard LoomScreens.present("wallet.moveGiftToWallet", context: context, state: ["address": .string(address)], style: .alert, window: window, onResult: { result in
        guard result.isTruthy else { return }
        _ = analyticsContext.preservingPresentation(withdraw(nil)).start(error: { error in
            let mapped: RequestStarGiftWithdrawalError
            switch error {
            case .generic: mapped = .generic
            case .twoStepAuthMissing: mapped = .twoStepAuthMissing
            case let .twoStepAuthTooFresh(value): mapped = .twoStepAuthTooFresh(value)
            case let .authSessionTooFresh(value): mapped = .authSessionTooFresh(value)
            case .limitExceeded: mapped = .limitExceeded
            case .requestPassword: mapped = .requestPassword
            case .invalidPassword: mapped = .invalidPassword
            case let .serverProvided(text): mapped = .serverProvided(text: text)
            }
            guard case .requestPassword = mapped else {
                presentGiftWithdrawalError(context: context, window: window, error: mapped, requestPassword: requestPassword, analyticsContext: analyticsContext)
                return
            }
            _ = analyticsContext.preservingPresentation(context.engine.payments.checkStarGiftWithdrawalAvailability(reference: reference)
            |> deliverOnMainQueue).start(error: { error in
                presentGiftWithdrawalError(context: context, window: window, error: error, requestPassword: requestPassword, analyticsContext: analyticsContext)
            })
        }, completed: moved)
    }, onClose: { presentation.end() }) != nil else {
        LoomAppUI.info(L.gift.moveToWalletText + "\n" + address, title: L.gift.moveToWalletTitle, for: window) { _ in presentation.end() }
        return
    }
}

func makeGiftTransferBlockchainOption(context: AccountContext, window: PlatformWindow, reference: StarGiftReference, profileGiftsContext: ProfileGiftsContext, analyticsContext: AnalyticsContext) -> (title: String, icon: String, action: () -> Void)? {
    guard #available(macOS 10.15, *), let walletAddress = giftWalletAddress(context) else { return nil }
    return (title: L.gift.transferMoveToWallet, icon: "wallet", action: {
        confirmMoveGiftToWallet(context: context, window: window, reference: reference, giftsContext: profileGiftsContext, address: walletAddress, analyticsContext: analyticsContext)
    })
}
