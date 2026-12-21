import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    struct MemberList { let rows: AppDataSignal, loadMore: () -> Void, refresh: ([PeerId]) -> Void, remove: (PeerId, @escaping () -> Void) -> Void }
    public func memberList(peerId: PeerId,
        rows: (Signal<PeerView, NoError>, @escaping (Set<PeerId>) -> Signal<[PeerId: PeerStoryStats], NoError>, Signal<[PeerId: PeerInputActivity], NoError>) -> AppValueSignal,
        loadMore: @escaping () -> Void, refresh: @escaping ([PeerId], ([PeerId]) -> Void) -> Void,
        remove: @escaping (PeerId, Signal<EnginePeer?, NoError>, Signal<Void, NoError>, @escaping () -> Void) -> Void, ban: @escaping (PeerId) -> Signal<Void, NoError>
    ) -> (key: String, close: () -> Void) {
        let engine = self.engine, activities = engine.account.peerInputActivities(peerId: .init(peerId: peerId, category: .global))
            |> map { Dictionary($0.map { ($0.0, $0.1) }, uniquingKeysWith: { _, latest in latest }) }
        let list = rows(engine.loomProfileView(peerId: peerId), { ids in
            let stats = PostboxViewKey.peerStoryStats(peerIds: ids)
            return engine.loomProfileViews(keys: [stats]) |> map { ($0.views[stats] as? PeerStoryStatsView)?.storyStats ?? [:] }
        }, activities)
        return register(\.memberLists, MemberList(rows: list |> map { LoomAppDataUpdate($0) }, loadMore: loadMore, refresh: { ids in
            refresh(ids) { engine.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: $0) }
        }, remove: { id, failed in
            let peer = engine.data.get(EngineItem.Peer.Peer(id: id)), request = peerId.namespace == Namespaces.Peer.CloudChannel ? ban(id)
                : engine.peers.removePeerMember(peerId: peerId, memberId: id) |> deliverOnMainQueue |> `catch` { _ -> Signal<Void, NoError> in
                        failed()
                        return .complete()
                    }
            remove(id, peer, request, failed)
        }))
    }
}
