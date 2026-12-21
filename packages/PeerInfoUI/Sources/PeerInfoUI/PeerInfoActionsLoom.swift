import SwiftSignalKit

enum PeerInfoHeaderActionError {
    case failed
}

struct PeerInfoHeaderPendingAction {
    let confirm: (@escaping (Bool) -> Void) -> Void
    let run: () -> Signal<Never, PeerInfoHeaderActionError>
}
