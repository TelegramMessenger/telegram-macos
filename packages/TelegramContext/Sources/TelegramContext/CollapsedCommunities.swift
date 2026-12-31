import SwiftSignalKit
import TelegramCore

public extension TelegramEngine.EngineData {
    func isHiddenByCollapsedCommunity(_ peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
        subscribe(Item.Peer.Peer(id: peerId)) |> map { peer -> EnginePeer.Id? in
            guard case let .channel(channel)? = peer else { return nil }
            return channel.linkedCommunityId
        } |> distinctUntilChanged |> mapToSignal { [self] id -> Signal<Bool, NoError> in
            guard let id else { return .single(false) }
            return subscribe(Item.Peer.Peer(id: id)) |> map { peer in
                guard case let .community(community)? = peer else { return false }
                return community.collapsedInDialogs == true
            }
        } |> distinctUntilChanged
    }
}
