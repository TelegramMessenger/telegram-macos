import InAppSettings
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

extension TelegramEngine {
    func searchLoadedPeer(_ id: EnginePeer.Id) -> Signal<EngineRawPeer, NoError> { data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<EngineRawPeer, NoError> in peer.map { .single($0._asPeer()) } ?? .complete() } |> take(1) }

    func searchPeerViews(_ ids: [EnginePeer.Id]) -> Signal<[EngineRawPeerView], NoError> { combineLatest(ids.map(loomProfileView(peerId:))) }

    func searchPeersInGroup(_ peers: [EngineRenderedPeer], group: EnginePeerGroupId) -> Signal<[EngineRenderedPeer], NoError> {
        let target = EngineChatList.Group(group)
        return data.get(EngineDataMap(peers.map { TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: $0.peerId) })) |> map { groups in
            peers.filter { (groups[$0.peerId] ?? nil) == target }
        }
    }

    func searchChatListItems(_ location: ChatListControllerLocation, loaded: Bool) -> Signal<[EngineChatList.Item], NoError> {
        let view = chatListViewForLocation(chatListLocation: location, location: .Initial(0, nil), filter: nil, account: account)
        return (loaded ? view |> filter { !$0.list.isLoading } : view) |> take(1) |> map { $0.list.items }
    }

    func searchUnreadBadges(_ peers: [(EnginePeer.Id, EngineRawPeer?)], requiresMembership: Bool) -> Signal<[EnginePeer.Id: UnreadSearchBadge], NoError> {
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
            var badges: [EnginePeer.Id: UnreadSearchBadge] = [:]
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

    func searchUnreadBadges(_ peerViews: [EngineRawPeerView]) -> Signal<[EnginePeer.Id: UnreadSearchBadge], NoError> {
        let countItems = peerViews.map {
            TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: $0.peerId, handleThreads: peerViewMainPeer($0).map(peerIsChannelForum) == true)
        }
        let difference = account.network.globalTimeDifference
        return data.subscribe(EngineDataMap(countItems), TelegramEngine.EngineData.Item.NotificationSettings.Global()) |> map { counts, global in
            let defaults = PeerMuteRules.Defaults(global), serverNow = PeerMuteRules.serverNow(timeDifference: difference)
            var unread: [EnginePeer.Id: UnreadSearchBadge] = [:]
            for peerView in peerViews {
                if let count = counts[peerView.peerId], count > 0 {
                    unread[peerView.peerId] = searchUnreadBadge(count: Int32(count), settings: peerView.notificationSettings as? TelegramPeerNotificationSettings, peer: peerViewMainPeer(peerView), defaults: defaults, serverNow: serverNow)
                }
            }
            return unread
        }
    }

    func storeSearchPeer(_ peer: EngineRawPeer) -> Signal<EnginePeer.Id, NoError> {
        peers.ensurePeerIsLocallyAvailable(peer: EnginePeer(peer)) |> map { stored -> EnginePeer.Id in
            if case let .legacyGroup(group) = stored, let migrationReference = group.migrationReference {
                return migrationReference.peerId
            }
            return stored.id
        }
    }

    func searchCombinedReadStateIsUnread(_ peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
        data.get(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId, handleThreads: false)) |> map(\.isUnread)
    }

    func searchPeerFolderState(_ peerId: EnginePeer.Id, fallbackPeer: EnginePeer?, readCounters: EnginePeerReadCounters, communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<(EnginePeer, SearchPeerFolderState)?, NoError> {
        searchPeerFolderFacts(peerId, fallbackPeer: fallbackPeer, readCounters: readCounters, communityCategories: communityCategories, timestamp: timestamp) |> map { $0.map { ($0.peer, $0.folders) } }
    }

    func searchPeerMenuSnapshot(_ peer: EnginePeer, canPin: Bool, readCounters: EnginePeerReadCounters, communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<SearchPeerContextMenuSnapshot, NoError> {
        let peerId = peer.id, isSelf = peerId == account.peerId
        return searchPeerFolderFacts(peerId, fallbackPeer: peer, readCounters: readCounters, communityCategories: communityCategories, timestamp: timestamp) |> mapToSignal { [peers] facts in
            guard let facts else { return .complete() }
            return peers.getPinnedItemIds(location: .group(facts.folders.pinGroupId)) |> map { pinned in
                let state = SearchPeerMenuState(canOpenProfile: !isSelf, canManageChat: !isSelf && facts.hasChatIndex, canPin: canPin, isMuted: facts.isMuted, isPinned: pinned.contains(.peer(peerId)))
                return SearchPeerContextMenuSnapshot(peer: facts.peer, state: state, notificationPeerId: facts.notificationPeerId, folders: facts.folders)
            }
        }
    }

    func searchSavedThreadIsPinned(_ peerId: EnginePeer.Id, threadId: Int64) -> Signal<Bool, NoError> {
        peers.getForumChannelPinnedTopics(id: peerId) |> map { $0.contains(threadId) }
    }

    private func searchPeerFolderFacts(_ peerId: EnginePeer.Id, fallbackPeer: EnginePeer?, readCounters: EnginePeerReadCounters, communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories], timestamp: Int32) -> Signal<(peer: EnginePeer, notificationPeerId: EnginePeer.Id, isMuted: Bool, hasChatIndex: Bool, folders: SearchPeerFolderState)?, NoError> {
        let item = TelegramEngine.EngineData.Item.self
        return data.get(item.Peer.Peer(id: peerId), item.Messages.ChatListIndex(id: peerId), item.Messages.ChatListGroup(id: peerId), item.NotificationSettings.Global()) |> mapToSignal { [self] storedPeer, chatIndex, chatGroup, global in
            guard let peer = storedPeer ?? fallbackPeer else { return .single(nil) }
            let notificationPeerId = searchPeerNotificationPeerId(peer)
            return combineLatest(
                data.get(item.Peer.StoredNotificationSettings(id: notificationPeerId), item.Peer.IsContact(id: notificationPeerId)),
                account.viewTracker.unseenPersonalMessagesAndReactionCount(peerId: peerId, threadId: nil) |> take(1)
            ) |> map { peerData, counters in
                let raw = peer._asPeer()
                let isMuted = PeerMuteRules.isMuted(peerData.0?._asNotificationSettings(), byDefault: raw is TelegramCommunity ? true : PeerMuteRules.Defaults(global).isMuted(raw), serverNow: timestamp)
                let folders = SearchPeerFolderState(groupId: chatGroup?._asGroup(), isMuted: isMuted, isUnread: readCounters.isUnread, isContact: peerData.1, hasUnreadMention: counters.mentionCount > 0, communityCategories: communityCategories)
                return (peer, notificationPeerId, isMuted, chatIndex != nil, folders)
            }
        }
    }
}

func searchUnreadBadge(count: Int32, settings: TelegramPeerNotificationSettings?, peer: EngineRawPeer?, defaults: PeerMuteRules.Defaults, serverNow: Int32) -> UnreadSearchBadge {
    PeerMuteRules.isMuted(settings, peer: peer, defaults: defaults, serverNow: serverNow) ? .muted(count) : .unmuted(count)
}
