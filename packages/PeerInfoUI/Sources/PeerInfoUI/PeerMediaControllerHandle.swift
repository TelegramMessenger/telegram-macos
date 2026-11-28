import Foundation
import TelegramContext

final class PeerMediaControllerHandle<Context: AccountContextProtocol> {
    let controller: PeerMediaController<Context>

    init(_ controller: PeerMediaController<Context>) {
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
