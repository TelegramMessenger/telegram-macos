import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

extension TelegramEngine {
    func searchLoadedPeer(_ id: PeerId) -> Signal<Peer, NoError> { data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<Peer, NoError> in peer.map { .single($0._asPeer()) } ?? .complete() } |> take(1) }

    func searchPeerViews(_ ids: [PeerId]) -> Signal<[PeerView], NoError> { combineLatest(ids.map { account.postbox.peerView(id: $0) }) }

    func searchPeersInGroup(_ peers: [RenderedPeer], group: PeerGroupId) -> Signal<[RenderedPeer], NoError> {
        return account.postbox.transaction { tx in peers.filter { tx.getPeerChatListInclusion($0.peerId).groupId == group } }
    }

    func searchChatListItems(_ location: ChatListControllerLocation, loaded: Bool) -> Signal<[EngineChatList.Item], NoError> {
        let view = chatListViewForLocation(chatListLocation: location, location: .Initial(0, nil), filter: nil, account: account)
        return (loaded ? view |> filter { !$0.list.isLoading } : view) |> take(1) |> map { $0.list.items }
    }

    func searchUnreadBadges(_ peers: [(PeerId, Peer?)], requiresMembership: Bool) -> Signal<[PeerId: UnreadSearchBadge], NoError> {
        guard !peers.isEmpty else { return .single([:]) }
        let keys = peers.map { PostboxViewKey.peer(peerId: $0.0, components: []) }
        let items = peers.map { id, peer in
            UnreadMessageCountsItem.peer(id: id, handleThreads: peer.map(peerIsChannelForum) == true)
        }
        let unreadKey = PostboxViewKey.unreadCounts(items: items)
        let globalKey = PostboxViewKey.preferences(keys: Set([PreferencesKeys.globalNotifications]))
        let difference = account.network.globalTimeDifference
        return account.postbox.combinedView(keys: keys + [unreadKey, globalKey]) |> take(1) |> map { view in
            guard let counts = view.views[unreadKey] as? UnreadMessageCountsView else { return [:] }
            let defaults = searchMuteDefaults(view.views[globalKey]), serverNow = PeerMuteRules.serverNow(timeDifference: difference)
            var badges: [PeerId: UnreadSearchBadge] = [:]
            for (key, item) in zip(keys, items) {
                guard let peerView = view.views[key] as? PeerView else { continue }
                let peer = peerViewMainPeer(peerView)
                let unreadItem = UnreadMessageCountsItem.peer(id: peerView.peerId, handleThreads: peer.map(peerIsChannelForum) == true)
                guard item == unreadItem, let count = counts.count(for: unreadItem), count > 0 else { continue }
                if requiresMembership {
                    if let channel = peer as? TelegramChannel, channel.participationStatus != .member { continue }
                    if let group = peer as? TelegramGroup, group.membership != .Member { continue }
                }
                badges[peerView.peerId] = searchUnreadBadge(count: count, settings: peerView.notificationSettings, peer: peer, defaults: defaults, serverNow: serverNow)
            }
            return badges
        }
    }

    func searchUnreadBadges(_ peerViews: [PeerView]) -> Signal<[PeerId: UnreadSearchBadge], NoError> {
        let items: [UnreadMessageCountsItem] = peerViews.map {
            .peer(id: $0.peerId, handleThreads: peerViewMainPeer($0).map(peerIsChannelForum) == true)
        }
        let globalKey = PostboxViewKey.preferences(keys: Set([PreferencesKeys.globalNotifications]))
        let difference = account.network.globalTimeDifference
        return combineLatest(account.postbox.unreadMessageCountsView(items: items), account.postbox.combinedView(keys: [globalKey])) |> map { values, global in
            let defaults = searchMuteDefaults(global.views[globalKey]), serverNow = PeerMuteRules.serverNow(timeDifference: difference)
            var unread: [PeerId: UnreadSearchBadge] = [:]
            for (peerView, item) in zip(peerViews, items) {
                if let count = values.count(for: item), count > 0 {
                    unread[peerView.peerId] = searchUnreadBadge(count: count, settings: peerView.notificationSettings, peer: peerViewMainPeer(peerView), defaults: defaults, serverNow: serverNow)
                }
            }
            return unread
        }
    }

    func storeSearchPeer(_ peer: Peer) -> Signal<PeerId, NoError> {
        account.postbox.transaction { transaction -> PeerId in
            if transaction.getPeer(peer.id) == nil {
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            }
            if let group = transaction.getPeer(peer.id) as? TelegramGroup, let migrationReference = group.migrationReference {
                return migrationReference.peerId
            }
            return peer.id
        }
    }

    func searchCombinedReadStateIsUnread(_ peerId: PeerId) -> Signal<Bool, NoError> {
        account.postbox.transaction { $0.getCombinedPeerReadState(peerId)?.isUnread ?? false }
    }

    func searchPeerFolderState(_ peerId: PeerId, fallbackPeer: Peer?, readCounters: EnginePeerReadCounters, communityCategories: [PeerId: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<(Peer, SearchPeerFolderState)?, NoError> {
        account.postbox.transaction { transaction -> (Peer, SearchPeerFolderState)? in
            guard let peer = transaction.getPeer(peerId) ?? fallbackPeer else { return nil }
            return (peer, searchPeerFolderFacts(transaction, peer: peer, peerId: peerId, readCounters: readCounters, communityCategories: communityCategories, timestamp: timestamp).folders)
        }
    }

    func searchPeerMenuSnapshot(_ peer: Peer, canPin: Bool, readCounters: EnginePeerReadCounters, communityCategories: [PeerId: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<SearchPeerContextMenuSnapshot, NoError> {
        let accountPeerId = account.peerId
        return account.postbox.transaction { transaction -> SearchPeerContextMenuSnapshot in
            let peerId = peer.id
            let currentPeer = transaction.getPeer(peerId) ?? peer
            let facts = searchPeerFolderFacts(transaction, peer: currentPeer, peerId: peerId, readCounters: readCounters, communityCategories: communityCategories, timestamp: timestamp)
            let isSelf = peerId == accountPeerId
            let state = SearchPeerMenuState(
                canOpenProfile: !isSelf,
                canManageChat: !isSelf && facts.chatIndex != nil,
                canPin: canPin,
                isMuted: facts.isMuted,
                isPinned: transaction.getPinnedItemIds(groupId: facts.folders.pinGroupId).contains(.peer(peerId))
            )
            return SearchPeerContextMenuSnapshot(peer: currentPeer, state: state, notificationPeerId: facts.notificationPeerId, folders: facts.folders)
        }
    }

    func searchSavedThreadIsPinned(_ peerId: PeerId, threadId: Int64) -> Signal<Bool, NoError> {
        account.postbox.transaction { $0.getPeerPinnedThreads(peerId: peerId).contains(threadId) }
    }
}

private func searchPeerFolderFacts(_ transaction: Transaction, peer: Peer, peerId: PeerId, readCounters: EnginePeerReadCounters, communityCategories: [PeerId: ChatListFilterPeerCategories], timestamp: Int32) -> (notificationPeerId: PeerId, isMuted: Bool, chatIndex: (PeerGroupId, ChatListIndex)?, folders: SearchPeerFolderState) {
    let chatIndex = transaction.getPeerChatListIndex(peerId)
    let notificationPeerId = searchPeerNotificationPeerId(peer)
    let settings = transaction.getPeerNotificationSettings(id: notificationPeerId)
    let isMuted = PeerMuteRules.isMuted(settings, peer: peer, global: transaction.getGlobalNotificationSettings(), serverNow: timestamp)
    let mentionCount = transaction.getMessageCounterStats(MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention))?.count ?? 0
    let folders = SearchPeerFolderState(
        groupId: chatIndex?.0 ?? transaction.getPeerChatListInclusion(peerId).groupId,
        isMuted: isMuted,
        isUnread: readCounters.isUnread,
        isContact: transaction.isPeerContact(peerId: notificationPeerId),
        hasUnreadMention: mentionCount > 0,
        communityCategories: communityCategories
    )
    return (notificationPeerId, isMuted, chatIndex, folders)
}

private func searchMuteDefaults(_ view: PostboxView?) -> PeerMuteRules.Defaults {
    PeerMuteRules.Defaults(((view as? PreferencesView)?.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) ?? .defaultSettings).effective)
}

func searchUnreadBadge(count: Int32, settings: PeerNotificationSettings?, peer: Peer?, defaults: PeerMuteRules.Defaults, serverNow: Int32) -> UnreadSearchBadge {
    PeerMuteRules.isMuted(settings, peer: peer, defaults: defaults, serverNow: serverNow) ? .muted(count) : .unmuted(count)
}
