import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func showCommunityView(_ context: any AccountContextProtocol, communityId: PeerId) {
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)) |> deliverOnMainQueue).start(next: { peer in
        let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
        LoomScreens.present("community.view", context: context, native: ["communityId": communityId, "community": community as Any])
    })
}

public enum CommunityLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("community.intro", bundle: .module, requiresAccount: true) { _, args in
            guard let id = peerId(from: args, key: "peerId") else { return nil }
            return LoomScreenConfiguration(state: ["peerId": id.loomValue])
        }
        LoomScreenRegistry.registerScreen("community.view", bundle: .module, requiresAccount: true) { _, args in
            guard let id = peerId(from: args, key: "communityId") else { return nil }
            let community = args.native("community", as: TelegramCommunity.self)
            let canAdd = community.map { $0.hasPermission(.manageLinkedPeers) || $0.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true } ?? false
            return LoomScreenConfiguration(title: community?.title, state: ["communityId": id.loomValue, "canAddChats": .bool(canAdd)],
                                           meta: canAdd ? [:] : ["button": .null])
        }
        LoomScreenRegistry.register("community.add", bundle: .module)
        LoomScreenRegistry.register("community.admins", bundle: .module)
        LoomScreenRegistry.register("community.admins.rights", bundle: .module)
        LoomScreenRegistry.register("community.create", bundle: .module)
        LoomScreenRegistry.registerScreen("community.edit", bundle: .module, requiresAccount: true) { _, args in
            guard let id = peerId(from: args, key: "communityId") else { return nil }
            return LoomScreenConfiguration(state: ["communityId": id.loomValue])
        }
        LoomScreenRegistry.registerScreen("community.requests", bundle: .module, requiresAccount: true) { _, args in
            guard let id = peerId(from: args, key: "communityId") else { return nil }
            return LoomScreenConfiguration(state: ["communityId": id.loomValue])
        }
        LoomScreenRegistry.register("community.private_chat", bundle: .module)
        AppActions.register(.featureShowCommunityView) { showCommunityView($0, communityId: $1) }
        AppActions.register(.featureCommunityViewSnapshot) { communityViewSnapshot(context: $0, communityId: $1.0, refresh: $1.1) }
    }
    private static func peerId(from arguments: LoomScreenArguments, key: String) -> PeerId? { arguments.native(key, as: PeerId.self) ?? arguments.state[key]?.peerId }
}

extension Value {
    var peerId: PeerId? {
        switch self {
        case let .int(value): return PeerId(Int64(value))
        case let .string(value): return Int64(value).map(PeerId.init)
        default: return nil
        }
    }
}

extension PeerId { var loomValue: Value { .string(String(toInt64())) } }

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
        if refresh { ids.forEach { context.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) } }
        let peers = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        let data = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.CachedData.init)))
        let previews = combineLatest(ids.map { id in
            combineLatest(context.engine.communityMessages(id), context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: id)), context.account.viewTracker.unseenPersonalMessagesAndReactionCount(peerId: id, threadId: nil))
                |> map { CommunityViewPreview(messages: $0, readCounters: $1, unseenMentions: $2.mentionCount, unseenReactions: $2.reactionCount) }
        }) |> map { Dictionary(zip(ids, $0), uniquingKeysWith: { first, _ in first }) }
        return combineLatest(peers, data, previews) |> map { ($0.compactMapValues { $0 }, $1.compactMapValues { communityMemberCount($0) }, $2) }
    }
    return combineLatest(peer, cached, linked) |> map { peer, data, linked in
        let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
        return CommunityViewSnapshot(community: community, cachedData: data, peers: linked.0, memberCounts: linked.1, previews: linked.2)
    }
}
