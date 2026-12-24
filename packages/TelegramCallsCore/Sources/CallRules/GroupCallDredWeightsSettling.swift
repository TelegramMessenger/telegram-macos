import Foundation
import SwiftSignalKit

package enum GroupCallDredWeightsSettling {
    package enum Event: Equatable {
        case readFromDisk
        case downloading
        case downloadedInTime
        case startsWithout
    }

    package static func weights(loader: OpusDredWeightsLoader, deadline: Signal<Void, NoError>, fetch: @escaping () -> Signal<Data?, NoError>, event: @escaping (Event) -> Void) -> Signal<Data?, NoError> {
        return deferred { () -> Signal<Data?, NoError> in
            if let weights = loader.cachedWeights() {
                event(.readFromDisk)
                return .single(weights)
            }
            event(.downloading)
            return loader.weightsForCallStart(deadline: deadline, fetch: fetch)
            |> afterNext { weights in
                event(weights != nil ? .downloadedInTime : .startsWithout)
            }
        }
    }
}
