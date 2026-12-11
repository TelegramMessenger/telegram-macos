import Foundation
import SwiftSignalKit
import TelegramCore
import TGUIKit
import ModalAlerts
import Localization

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

func presentStarGiftTransferFailure(_ error: TransferStarGiftError, window: Window) {
    switch error {
    case .disallowedStarGift:
        alert(for: window, info: L.gift.sendDisallowError)
    case .generic:
        alert(for: window, info: L.unscoped.unknownError)
    }
}
