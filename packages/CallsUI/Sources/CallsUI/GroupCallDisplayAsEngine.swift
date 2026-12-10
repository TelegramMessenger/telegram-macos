import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func loadDisplayAsPeer(_ id: PeerId) -> Signal<Peer, NoError> {
        account.postbox.loadedPeerWithId(id)
    }
}
