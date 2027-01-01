import SwiftSignalKit
import TelegramCore

extension ChatListFilter {
    public var data: ChatListFilterData? {
        if case let .filter(_, _, _, data) = self { return data }
        return nil
    }

    public var emoticon: String? {
        if case let .filter(_, _, emoticon, _) = self { return emoticon }
        return nil
    }
}

private func communityFilterCategories(cachedData: CachedCommunityData?, peers: [EnginePeer.Id: EnginePeer?]) -> ChatListFilterPeerCategories {
    let fallback: ChatListFilterPeerCategories = [.groups, .channels]
    guard let cachedData, cachedData.about != nil else { return fallback }
    var result: ChatListFilterPeerCategories = []
    for linkedPeer in cachedData.linkedPeers {
        switch peers[linkedPeer.peerId] ?? nil {
        case .legacyGroup: result.insert(.groups)
        case let .channel(channel):
            if case .broadcast = channel.info { result.insert(.channels) } else { result.insert(.groups) }
        default: return fallback
        }
    }
    return result
}

public func communityFilterCategories(account: Account) -> Signal<[EnginePeer.Id: ChatListFilterPeerCategories], NoError> {
    let engine = TelegramEngine(account: account)
    return engine.peers.updatedCommunitiesState()
        |> mapToSignal { state in
            guard let communityIds = state.communityIds, !communityIds.isEmpty else { return .single([:]) }
            let cachedData = EngineDataMap(communityIds.map(TelegramEngine.EngineData.Item.Peer.CachedData.init))
            return engine.data.get(cachedData)
                |> mapToSignal { cachedMap in
                    for communityId in communityIds where ((cachedMap[communityId] ?? nil) as? CachedCommunityData)?.about == nil {
                        account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
                    }
                    return engine.data.subscribe(cachedData)
                }
                |> mapToSignal { cachedMap -> Signal<[EnginePeer.Id: ChatListFilterPeerCategories], NoError> in
                    let communities = cachedMap.compactMapValues { $0 as? CachedCommunityData }
                    let linkedIds = Array(Set(communities.values.flatMap { $0.linkedPeers.map(\.peerId) }))
                    let peers = linkedIds.isEmpty ? Signal<[EnginePeer.Id: EnginePeer?], NoError>.single([:]) : engine.data.subscribe(EngineDataMap(linkedIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
                    return peers |> map { peers in
                        Dictionary(communityIds.map { ($0, communityFilterCategories(cachedData: communities[$0], peers: peers)) }, uniquingKeysWith: { _, last in last })
                    }
                }
                |> distinctUntilChanged
        }
}

public func chatListFilterPredicate(for filter: ChatListFilter?, communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories]) -> EngineChatListFilterPredicate? {
    guard let filter = filter?.data else { return nil }
    let categories = filter.categories
    let hasOnlyNamedChats = categories.isEmpty && !filter.includePeers.peers.isEmpty
    return EngineChatListFilterPredicate(
        includePeerIds: Set(filter.includePeers.peers),
        excludePeerIds: Set(filter.excludePeers),
        pinnedPeerIds: filter.includePeers.pinnedPeers,
        messageCounterKind: filter.excludeRead || filter.excludeMuted ? .mention : nil,
        includeAdditionalPeerGroupIds: filter.excludeArchived && !hasOnlyNamedChats ? [] : [Namespaces.PeerGroup.archive],
        include: { peer, isMuted, isUnread, isContact, messageCounterResult in
            if messageCounterResult != true && ((filter.excludeRead && !isUnread) || (filter.excludeMuted && isMuted)) {
                return false
            }
            switch peer {
            case let user as TelegramUser:
                return categories.contains(user.botInfo != nil ? .bots : (isContact ? .contacts : .nonContacts))
            case is TelegramSecretChat:
                return categories.contains(isContact ? .contacts : .nonContacts)
            case is TelegramGroup:
                return categories.contains(.groups)
            case let channel as TelegramChannel:
                if case .group = channel.info { return categories.contains(.groups) }
                return categories.contains(.channels)
            case is TelegramCommunity:
                return !(communityCategories[peer.id] ?? [.groups, .channels]).isDisjoint(with: categories)
            default:
                return true
            }
        }
    )
}
