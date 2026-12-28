import SwiftSignalKit
import TelegramCore

extension CachedCommunityData {
    public func peerIdsShowingMemberCount(_ peers: [EnginePeer.Id: EnginePeer]) -> [EnginePeer.Id] {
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
    private let requested = Atomic<Set<EnginePeer.Id>>(value: [])

    public init() {}

    public func next(_ community: CachedCommunityData?, peers: [EnginePeer.Id: EnginePeer]) -> [EnginePeer.Id] {
        guard let shown = community?.peerIdsShowingMemberCount(peers), !shown.isEmpty else { return [] }
        var added: [EnginePeer.Id] = []
        _ = requested.modify { requested in
            added = shown.filter { !requested.contains($0) }
            return requested.union(added)
        }
        return added
    }
}
