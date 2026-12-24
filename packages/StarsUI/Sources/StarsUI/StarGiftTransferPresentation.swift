import AppAnalytics
import InputDataUI
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import TelegramUtils

func presentStarGiftTransferFailure(_ error: TransferStarGiftError, window: Window) {
    switch error {
    case .disallowedStarGift:
        LoomAppUI.info(L.gift.sendDisallowError, for: window)
    case .generic:
        LoomAppUI.info(L.unscoped.unknownError, for: window)
    }
}

func startStarGiftTransfer(_ transfer: Signal<Never, TransferStarGiftError>, analytics: AnalyticsContext? = nil, window: @escaping () -> Window) {
    let outcome = starGiftTransferOutcome(transfer)
    _ = (analytics?.preservingPresentation(outcome) ?? outcome).startStandalone(next: { outcome in
        switch outcome {
        case .transferred:
            let presentation = analytics?.beginPresentation()
            LoomAppUI.success(for: window(), seconds: 1.5)
            delay(1.5) { presentation?.end() }
        case let .failed(error):
            presentStarGiftTransferFailure(error, window: window())
        }
    })
}
