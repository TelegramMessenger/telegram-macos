import SwiftSignalKit
import TelegramCore

package enum StarGiftTransferOutcome: Equatable {
    case transferred
    case failed(TransferStarGiftError)
}

package func starGiftTransferOutcome(_ transfer: Signal<Never, TransferStarGiftError>) -> Signal<StarGiftTransferOutcome, NoError> {
    return (transfer
    |> map { _ -> StarGiftTransferOutcome in }
    |> then(.single(.transferred)))
    |> `catch` { error -> Signal<StarGiftTransferOutcome, NoError> in
        return .single(.failed(error))
    }
    |> deliverOnMainQueue
}

package func starGiftTransferIsPrepaid(_ transferStars: Int64?) -> Bool {
    return (transferStars ?? 0) == 0
}

package func starGiftOriginalDetailsRemovalOutcome(_ removal: Signal<Never, DropStarGiftOriginalDetailsError>) -> Signal<Bool, NoError> {
    return (removal
    |> map { _ -> Bool in }
    |> then(.single(true))
    |> `catch` { _ -> Signal<Bool, NoError> in
        return .single(false)
    }
    |> deliverOnMainQueue)
}

package func starGiftBlockchainTransferIsOpen(exportDate: Int32, now: Int32) -> Bool {
    return now >= exportDate
}
