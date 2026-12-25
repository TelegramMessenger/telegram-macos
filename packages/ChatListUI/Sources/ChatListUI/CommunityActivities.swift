import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func communityActivities(_ id: PeerId) -> Signal<PeerListState.InputActivities, NoError> {
        let linked = data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
            |> map { Set(($0 as? CachedCommunityData)?.linkedPeers.map(\.peerId) ?? []) }
        return activitiesInChats(linked, chatListActivities())
    }
}

func activitiesInChats(_ chats: Signal<Set<PeerId>, NoError>, _ activities: Signal<PeerListState.InputActivities, NoError>) -> Signal<PeerListState.InputActivities, NoError> {
    combineLatest(chats |> distinctUntilChanged, activities) |> map { $1.inChats($0) } |> distinctUntilChanged
}
