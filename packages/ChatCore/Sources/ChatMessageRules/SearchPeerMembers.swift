import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

package func searchPeerMembers(context: any AccountContextProtocol, peerId: EnginePeer.Id, chatLocation: ChatLocation, query: String) -> Signal<[EngineRawPeer], NoError> {
    guard peerId.namespace == Namespaces.Peer.CloudChannel else {
        return context.engine.peers.searchGroupMembers(peerId: peerId, query: query) |> map { $0.map { $0._asPeer() } }
    }

    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
        |> mapToSignal { cachedData -> Signal<[EngineRawPeer], NoError> in
            let searchesLocally: Bool
            if case .peer = chatLocation, let count = (cachedData as? CachedChannelData)?.participantsSummary.memberCount, count <= 64 {
                searchesLocally = true
            } else {
                searchesLocally = false
            }

            return Signal<[EngineRawPeer], NoError> { subscriber in
                let manager = context.peerChannelMemberCategoriesContextsManager
                let searchQuery = query.isEmpty ? nil : query
                let updated: (ChannelMemberListState) -> Void = { state in
                    guard case .ready = state.loadingState else { return }
                    let localQuery = searchesLocally ? query.lowercased() : ""
                    subscriber.putNext(state.list.compactMap { participant in
                        let peer = participant.peer
                        guard !peer.isDeleted,
                              localQuery.isEmpty || peer.indexName.matchesByTokens(localQuery) || peer.addressName?.lowercased().hasPrefix(localQuery) == true else { return nil }
                        return peer._asPeer()
                    })
                }

                let disposable: Disposable
                switch chatLocation {
                case .peer where searchesLocally:
                    (disposable, _) = manager.recent(peerId: peerId, searchQuery: nil, requestUpdate: false, updated: updated)
                case let .peer(locationPeerId):
                    (disposable, _) = manager.recent(peerId: locationPeerId, searchQuery: searchQuery, updated: updated)
                case let .thread(thread):
                    (disposable, _) = manager.mentions(peerId: peerId, threadMessageId: thread.effectiveTopId, searchQuery: searchQuery, updated: updated)
                }
                return ActionDisposable { disposable.dispose() }
            } |> runOn(Queue.mainQueue())
        }
}
