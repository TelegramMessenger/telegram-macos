import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

extension TelegramEngine {
    func searchLoadedPeer(_ id: PeerId) -> Signal<Peer, NoError> { data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<Peer, NoError> in peer.map { .single($0._asPeer()) } ?? .complete() } |> take(1) }

    func searchPeerViews(_ ids: [PeerId]) -> Signal<[PeerView], NoError> { combineLatest(ids.map { account.postbox.peerView(id: $0) }) }

    func searchPeersInGroup(_ peers: [EngineRenderedPeer], group: PeerGroupId) -> Signal<[EngineRenderedPeer], NoError> {
        return account.postbox.transaction { tx in peers.filter { tx.getPeerChatListInclusion($0.peerId).groupId == group } }
    }

    func searchChatListItems(_ location: ChatListControllerLocation, loaded: Bool) -> Signal<[EngineChatList.Item], NoError> {
        let view = chatListViewForLocation(chatListLocation: location, location: .Initial(0, nil), filter: nil, account: account)
        return (loaded ? view |> filter { !$0.list.isLoading } : view) |> take(1) |> map { $0.list.items }
    }

    func searchUnreadBadges(_ peers: [(PeerId, Peer?)], requiresMembership: Bool) -> Signal<[PeerId: UnreadSearchBadge], NoError> {
        guard !peers.isEmpty else { return .single([:]) }
        let ids = peers.map(\.0)
        let handleThreads = peers.map { $0.1.map(peerIsChannelForum) == true }
        let countItems = zip(ids, handleThreads).map { TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: $0, handleThreads: $1) }
        let difference = account.network.globalTimeDifference
        let facts = data.get(
            EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))),
            EngineDataMap(countItems),
            TelegramEngine.EngineData.Item.NotificationSettings.Global()
        )
        return combineLatest(storedPeerNotificationSettings(Set(ids)) |> take(1), facts) |> map { settings, facts in
            let (stored, counts, global) = facts
            let defaults = PeerMuteRules.Defaults(global)
            let serverNow = PeerMuteRules.serverNow(timeDifference: difference)
            var badges: [PeerId: UnreadSearchBadge] = [:]
            for (id, handleThreads) in zip(ids, handleThreads) {
                let peer = (stored[id] ?? nil)?._asPeer()
                guard handleThreads == (peer.map(peerIsChannelForum) == true), let count = counts[id], count > 0 else { continue }
                if requiresMembership {
                    if let channel = peer as? TelegramChannel, channel.participationStatus != .member { continue }
                    if let group = peer as? TelegramGroup, group.membership != .Member { continue }
                }
                badges[id] = searchUnreadBadge(count: Int32(count), settings: settings[id], peer: peer, defaults: defaults, serverNow: serverNow)
            }
            return badges
        }
    }

    func searchUnreadBadges(_ peerViews: [PeerView]) -> Signal<[PeerId: UnreadSearchBadge], NoError> {
        let countItems = peerViews.map {
            TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: $0.peerId, handleThreads: peerViewMainPeer($0).map(peerIsChannelForum) == true)
        }
        let difference = account.network.globalTimeDifference
        return data.subscribe(EngineDataMap(countItems), TelegramEngine.EngineData.Item.NotificationSettings.Global()) |> map { counts, global in
            let defaults = PeerMuteRules.Defaults(global), serverNow = PeerMuteRules.serverNow(timeDifference: difference)
            var unread: [PeerId: UnreadSearchBadge] = [:]
            for peerView in peerViews {
                if let count = counts[peerView.peerId], count > 0 {
                    unread[peerView.peerId] = searchUnreadBadge(count: Int32(count), settings: peerView.notificationSettings as? TelegramPeerNotificationSettings, peer: peerViewMainPeer(peerView), defaults: defaults, serverNow: serverNow)
                }
            }
            return unread
        }
    }

    func storeSearchPeer(_ peer: Peer) -> Signal<PeerId, NoError> {
        peers.ensurePeerIsLocallyAvailable(peer: EnginePeer(peer)) |> map { stored -> PeerId in
            if case let .legacyGroup(group) = stored, let migrationReference = group.migrationReference {
                return migrationReference.peerId
            }
            return stored.id
        }
    }

    func searchCombinedReadStateIsUnread(_ peerId: PeerId) -> Signal<Bool, NoError> {
        account.postbox.transaction { $0.getCombinedPeerReadState(peerId)?.isUnread ?? false }
    }

    func searchPeerFolderState(_ peerId: PeerId, fallbackPeer: EnginePeer?, readCounters: EnginePeerReadCounters, communityCategories: [PeerId: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<(EnginePeer, SearchPeerFolderState)?, NoError> {
        account.postbox.transaction { transaction -> (EnginePeer, SearchPeerFolderState)? in
            guard let peer = transaction.getPeer(peerId) ?? fallbackPeer?._asPeer() else { return nil }
            return (EnginePeer(peer), searchPeerFolderFacts(transaction, peer: peer, peerId: peerId, readCounters: readCounters, communityCategories: communityCategories, timestamp: timestamp).folders)
        }
    }

    func searchPeerMenuSnapshot(_ peer: EnginePeer, canPin: Bool, readCounters: EnginePeerReadCounters, communityCategories: [PeerId: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<SearchPeerContextMenuSnapshot, NoError> {
        let accountPeerId = account.peerId
        return account.postbox.transaction { transaction -> SearchPeerContextMenuSnapshot in
            let peerId = peer.id
            let currentPeer = transaction.getPeer(peerId) ?? peer._asPeer()
            let facts = searchPeerFolderFacts(transaction, peer: currentPeer, peerId: peerId, readCounters: readCounters, communityCategories: communityCategories, timestamp: timestamp)
            let isSelf = peerId == accountPeerId
            let state = SearchPeerMenuState(
                canOpenProfile: !isSelf,
                canManageChat: !isSelf && facts.chatIndex != nil,
                canPin: canPin,
                isMuted: facts.isMuted,
                isPinned: transaction.getPinnedItemIds(groupId: facts.folders.pinGroupId).contains(.peer(peerId))
            )
            return SearchPeerContextMenuSnapshot(peer: EnginePeer(currentPeer), state: state, notificationPeerId: facts.notificationPeerId, folders: facts.folders)
        }
    }

    func searchSavedThreadIsPinned(_ peerId: PeerId, threadId: Int64) -> Signal<Bool, NoError> {
        peers.getForumChannelPinnedTopics(id: peerId) |> map { $0.contains(threadId) }
    }
}

private func searchPeerFolderFacts(_ transaction: Transaction, peer: Peer, peerId: PeerId, readCounters: EnginePeerReadCounters, communityCategories: [PeerId: ChatListFilterPeerCategories], timestamp: Int32) -> (notificationPeerId: PeerId, isMuted: Bool, chatIndex: (PeerGroupId, ChatListIndex)?, folders: SearchPeerFolderState) {
    let chatIndex = transaction.getPeerChatListIndex(peerId)
    let notificationPeerId = searchPeerNotificationPeerId(EnginePeer(peer))
    let settings = transaction.getPeerNotificationSettings(id: notificationPeerId) as? TelegramPeerNotificationSettings
    let isMuted = PeerMuteRules.isMuted(settings, byDefault: !transaction.getGlobalNotificationSettings().defaultIncludePeer(peer), serverNow: timestamp)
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

func searchUnreadBadge(count: Int32, settings: TelegramPeerNotificationSettings?, peer: Peer?, defaults: PeerMuteRules.Defaults, serverNow: Int32) -> UnreadSearchBadge {
    PeerMuteRules.isMuted(settings, peer: peer, defaults: defaults, serverNow: serverNow) ? .muted(count) : .unmuted(count)
}
