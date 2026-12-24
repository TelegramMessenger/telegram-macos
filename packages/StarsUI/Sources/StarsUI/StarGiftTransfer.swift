import LoomUI
import PlatformServices
import InputDataUI
import AppAnalytics
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUtils

enum StarGiftTransferOutcome: Equatable {
    case transferred
    case failed(TransferStarGiftError)
}

func starGiftTransferOutcome(_ transfer: Signal<Never, TransferStarGiftError>) -> Signal<StarGiftTransferOutcome, NoError> {
    return (transfer
    |> map { _ -> StarGiftTransferOutcome in }
    |> then(.single(.transferred)))
    |> `catch` { error -> Signal<StarGiftTransferOutcome, NoError> in
        return .single(.failed(error))
    }
    |> deliverOnMainQueue
}

func starGiftTransferIsPrepaid(_ transferStars: Int64?) -> Bool {
    return (transferStars ?? 0) == 0
}

func presentStarGiftTransferFailure(_ error: TransferStarGiftError, window: PlatformWindow) {
    switch error {
    case .disallowedStarGift:
        LoomAppUI.info(L.gift.sendDisallowError, for: window)
    case .generic:
        LoomAppUI.info(L.unscoped.unknownError, for: window)
    }
}

func startStarGiftTransfer(_ transfer: Signal<Never, TransferStarGiftError>, analytics: AnalyticsContext? = nil, window: @escaping () -> PlatformWindow) {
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
