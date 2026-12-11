import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func storyViewerMenuViews(keys: [PostboxViewKey]) -> Signal<CombinedView, NoError> {
        account.postbox.combinedView(keys: keys)
    }

    func storyViewerMenuView(peerId: PeerId) -> Signal<PeerView, NoError> {
        account.postbox.peerView(id: peerId)
    }
}
