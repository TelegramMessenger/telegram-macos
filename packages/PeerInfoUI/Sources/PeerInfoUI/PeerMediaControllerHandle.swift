import Foundation

final class PeerMediaControllerHandle {
    let controller: any PeerMediaProfileBlock

    init(_ controller: any PeerMediaProfileBlock) {
        self.controller = controller
    }

    deinit {
        if !Thread.isMainThread {
            let controller = self.controller
            DispatchQueue.main.async {
                _ = controller
            }
        }
    }
}
