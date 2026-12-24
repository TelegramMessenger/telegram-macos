import Postbox
import SwiftSignalKit
import TelegramCore

extension CachedCommunityData {
    public func peerIdsShowingMemberCount(_ peers: [PeerId: EnginePeer]) -> [PeerId] {
        linkedPeers.compactMap { link in
            guard !link.canViewHistory, let peer = peers[link.peerId], peer.addressName == nil else { return nil }
            switch peer {
            case let .channel(channel): return channel.participationStatus == .member ? nil : link.peerId
            case .legacyGroup: return link.peerId
            case .user, .secretChat, .community: return nil
            }
        }
    }
}

public final class CommunityMemberCountRequests {
    private let requested = Atomic<Set<PeerId>>(value: [])

    public init() {}

    public func next(_ community: CachedCommunityData?, peers: [PeerId: EnginePeer]) -> [PeerId] {
        guard let shown = community?.peerIdsShowingMemberCount(peers), !shown.isEmpty else { return [] }
        var added: [PeerId] = []
        _ = requested.modify { requested in
            added = shown.filter { !requested.contains($0) }
            return requested.union(added)
        }
        return added
    }
}
