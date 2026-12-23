import Postbox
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

private func communityFilterCategories(view: PeerView?) -> ChatListFilterPeerCategories {
    let fallback: ChatListFilterPeerCategories = [.groups, .channels]
    guard let view, let cachedData = view.cachedData as? CachedCommunityData, cachedData.about != nil else { return fallback }
    var result: ChatListFilterPeerCategories = []
    for linkedPeer in cachedData.linkedPeers {
        guard let peer = view.peers[linkedPeer.peerId] else { return fallback }
        if peer is TelegramGroup {
            result.insert(.groups)
        } else if let channel = peer as? TelegramChannel {
            if case .broadcast = channel.info { result.insert(.channels) } else { result.insert(.groups) }
        } else {
            return fallback
        }
    }
    return result
}

public func communityFilterCategories(account: Account) -> Signal<[PeerId: ChatListFilterPeerCategories], NoError> {
    TelegramEngine(account: account).peers.updatedCommunitiesState()
        |> mapToSignal { state in
            guard let communityIds = state.communityIds, !communityIds.isEmpty else { return .single([:]) }
            let keys = communityIds.map { PostboxViewKey.peer(peerId: $0, components: [.cachedData]) }
            return account.postbox.combinedView(keys: keys)
                |> take(1)
                |> mapToSignal { views in
                    for (communityId, key) in zip(communityIds, keys) {
                        if ((views.views[key] as? PeerView)?.cachedData as? CachedCommunityData)?.about == nil {
                            account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
                        }
                    }
                    return account.postbox.combinedView(keys: keys)
                }
                |> map { views in
                    Dictionary(zip(communityIds, keys).map { communityId, key in
                        (communityId, communityFilterCategories(view: views.views[key] as? PeerView))
                    }, uniquingKeysWith: { _, last in last })
                }
                |> distinctUntilChanged
        }
}

public func chatListFilterPredicate(for filter: ChatListFilter?, communityCategories: [PeerId: ChatListFilterPeerCategories]) -> ChatListFilterPredicate? {
    guard let filter = filter?.data else { return nil }
    let categories = filter.categories
    return ChatListFilterPredicate(
        includePeerIds: Set(filter.includePeers.peers),
        excludePeerIds: Set(filter.excludePeers),
        pinnedPeerIds: filter.includePeers.pinnedPeers,
        messageCounterKind: filter.excludeRead || filter.excludeMuted ? .mention : nil,
        includeAdditionalPeerGroupIds: filter.excludeArchived ? [] : [Namespaces.PeerGroup.archive],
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
