import SwiftSignalKit

package func saveNotice(after path: Signal<String?, NoError>, success: @escaping () -> Void, failure: @escaping () -> Void) {
    _ = (path |> deliverOnMainQueue |> take(1)).start(next: { $0 == nil ? failure() : success() })
}
