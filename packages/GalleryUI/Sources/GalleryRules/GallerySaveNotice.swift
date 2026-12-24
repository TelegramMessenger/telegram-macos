import SwiftSignalKit

package func saveNotice(after path: Signal<String?, NoError>, success: Signal<Void, NoError>, failure: @escaping () -> Void) -> Signal<Void, NoError> {
    path |> deliverOnMainQueue |> take(1) |> mapToSignal { path in
        guard path != nil else {
            failure()
            return .complete()
        }
        return success
    }
}
