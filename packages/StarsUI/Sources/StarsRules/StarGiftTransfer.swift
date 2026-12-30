import SwiftSignalKit
import TelegramCore

package enum StarGiftTransferOutcome: Equatable {
    case transferred
    case failed(TransferStarGiftError)
}

package func starGiftOutcome<Outcome, Failure>(_ request: Signal<Never, Failure>, _ success: Outcome, _ failure: @escaping (Failure) -> Outcome) -> Signal<Outcome, NoError> {
    return request
    |> map { _ -> Outcome in }
    |> then(.single(success))
    |> `catch` { .single(failure($0)) }
}

package func starGiftTransferOutcome(_ transfer: Signal<Never, TransferStarGiftError>) -> Signal<StarGiftTransferOutcome, NoError> {
    return starGiftOutcome(transfer, .transferred) { .failed($0) } |> deliverOnMainQueue
}

package func starGiftTransferIsPrepaid(_ transferStars: Int64?) -> Bool {
    return (transferStars ?? 0) == 0
}

package func starGiftOriginalDetailsRemovalOutcome(_ removal: Signal<Never, DropStarGiftOriginalDetailsError>) -> Signal<Bool, NoError> {
    return starGiftOutcome(removal, true) { _ in false } |> deliverOnMainQueue
}

package func starGiftBlockchainTransferIsOpen(exportDate: Int32, now: Int32) -> Bool {
    return now >= exportDate
}
