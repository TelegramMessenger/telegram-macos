import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public func showCommunityView(_ context: any AccountContextProtocol, communityId: PeerId) {
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)) |> deliverOnMainQueue).start(next: { peer in
        let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
        let canAddChats = community.map { $0.hasPermission(.manageLinkedPeers) || $0.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true } ?? false
        LoomScreens.present("community.view", context: context, native: ["communityId": communityId, "title": community?.title as Any, "canAddChats": canAddChats])
    })
}

public enum CommunityLoomScreens {
    public static func register() {
        AppActions.register(.featureShowCommunityView) { showCommunityView($0, communityId: $1) }
        AppActions.register(.featureCommunityViewSnapshot) { communityViewSnapshot(context: $0, communityId: $1.0, refresh: $1.1) }
    }
}

private func communityMemberCount(_ cachedData: CachedPeerData?) -> Int32? {
    if let channel = cachedData as? CachedChannelData { return channel.participantsSummary.memberCount }
    if let group = cachedData as? CachedGroupData, let participants = group.participants { return Int32(participants.participants.count) }
    return nil
}

private func communityViewSnapshot(context: any AccountContextProtocol, communityId: PeerId, refresh: Bool) -> Signal<CommunityViewSnapshot, NoError> {
    if refresh { context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId) }
    let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
    let cached = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId)) |> map { $0 as? CachedCommunityData }
    let linked = cached |> map { $0?.linkedPeers.map(\.peerId) ?? [] } |> distinctUntilChanged |> mapToSignal { ids -> Signal<([PeerId: EnginePeer], [PeerId: Int32], [PeerId: CommunityViewPreview]), NoError> in
        guard !ids.isEmpty else { return .single(([:], [:], [:])) }
        let peers = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        let data = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.CachedData.init)))
        let previews = combineLatest(ids.map { id in
            combineLatest(context.engine.communityMessages(id), context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: id)), context.account.viewTracker.unseenPersonalMessagesAndReactionCount(peerId: id, threadId: nil))
                |> map { CommunityViewPreview(messages: $0, readCounters: $1, unseen: $2) }
        }) |> map { Dictionary(zip(ids, $0), uniquingKeysWith: { first, _ in first }) }
        return combineLatest(peers, data, previews) |> map { ($0.compactMapValues { $0 }, $1.compactMapValues { communityMemberCount($0) }, $2) }
    }
    let requests = CommunityMemberCountRequests()
    return combineLatest(peer, cached, linked) |> beforeNext { _, data, linked in
        guard refresh else { return }
        requests.next(data, peers: linked.0).forEach { context.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
    } |> map { peer, data, linked in
        let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
        return CommunityViewSnapshot(community: community, cachedData: data, peers: linked.0, memberCounts: linked.1, previews: linked.2)
    }
}
