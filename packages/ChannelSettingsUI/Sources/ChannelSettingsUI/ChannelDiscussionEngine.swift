import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func discussionLinkPeers(peerId: PeerId) -> Signal<(TelegramChannel?, Peer?), NoError> {
        account.postbox.peerView(id: peerId)
        |> map { view in
            let linkedId = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId
            return (peerViewMainPeer(view) as? TelegramChannel, linkedId.flatMap { view.peers[$0] })
        }
    }
}
