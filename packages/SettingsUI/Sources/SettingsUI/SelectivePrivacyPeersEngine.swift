import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

extension TelegramEngine {
    func mergePrivacyExceptionPeers(_ current: [SelectivePrivacyPeer], picked peerIds: [PeerId]) -> Signal<[SelectivePrivacyPeer], NoError> {
        account.postbox.transaction { transaction in
            let selectedPeerIds = Set(peerIds)
            var updatedPeers = current.filter { selectedPeerIds.contains($0.peer.id) }
            var existingIds = Set(updatedPeers.map { $0.peer.id })
            for peerId in peerIds {
                guard existingIds.insert(peerId).inserted else {
                    continue
                }
                if let peer = transaction.getPeer(peerId) {
                    var participantCount: Int32?
                    if let channel = peer as? TelegramChannel, case .group = channel.info, let cachedData = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData {
                        participantCount = cachedData.participantsSummary.memberCount
                    }
                    updatedPeers.append(SelectivePrivacyPeer(peer: peer, participantCount: participantCount))
                } else if peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace {
                    updatedPeers.insert(SelectivePrivacyPeer(peer: TelegramFilterCategory(category: .init(rawValue: Int32(peerId.id._internalGetInt64Value()))), participantCount: nil), at: 0)
                }
            }
            return updatedPeers
        }
    }
}
