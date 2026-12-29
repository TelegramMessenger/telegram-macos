import TelegramEngineBackend
import SwiftSignalKit
import TelegramCore
import TelegramUtils

extension TelegramEngine {
    func mergePrivacyExceptionPeers(_ current: [SelectivePrivacyPeer], picked peerIds: [EnginePeer.Id]) -> Signal<[SelectivePrivacyPeer], NoError> {
        let selected = Set(peerIds)
        let kept = current.filter { selected.contains($0.peer.id) }
        var seen = Set(kept.map { $0.peer.id })
        let added = peerIds.filter { seen.insert($0).inserted }
        guard !added.isEmpty else { return .single(kept) }
        return privacyExceptionPeers(added) |> map { peers, counts in
            kept + added.compactMap { id in
                if let peer = peers[id] ?? nil {
                    var count: Int32?
                    if case let .channel(channel) = peer, case .group = channel.info {
                        count = (counts[id] ?? nil).map(Int32.init)
                    }
                    return SelectivePrivacyPeer(peer: peer, participantCount: count)
                }
                guard id.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace else { return nil }
                return SelectivePrivacyPeer(peer: TelegramFilterCategory(category: .init(rawValue: Int32(id.id._internalGetInt64Value()))), participantCount: nil)
            }
        }
    }
}
