import Foundation; import LoomCore; import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

public typealias EngineItem = TelegramEngine.EngineData.Item
public func loomCopyStoredFile(atPath path: String, toPath destination: String) throws { try EngineMediaBoxContent.copyItem(atPath: path, toPath: destination) }
public func loomReadStoredFileSize(_ path: String) -> Int64? { engineFileSize(path) }
func loomMessageCounterStartId(after cursorId: EngineMessage.Id.Id?) -> EngineMessage.Id.Id? {
    guard cursorId != .max else { return nil }
    return (cursorId ?? 0) + 1
}

extension TelegramEngine.EngineData {
    public func peerAndContact(_ id: EnginePeer.Id) -> Signal<(EnginePeer?, Bool), NoError> { get(Item.Peer.Peer(id: id), Item.Peer.IsContact(id: id)) }

    public func storedPeer(_ id: EnginePeer.Id) -> Signal<EnginePeer?, NoError> {
        get(Item.Peer.Peer(id: id))
    }

    package func loomReadStoredPeers(_ ids: [EnginePeer.Id]) -> Signal<[EnginePeer], NoError> {
        ids.isEmpty ? .single([]) : subscribe(EngineDataList(ids.map(Item.Peer.Peer.init))) |> map { $0.compactMap { $0 } } |> distinctUntilChanged
    }
    func loomReadRecentInlineBots(_ list: Signal<[EngineOrderedItemListEntry], NoError>) -> Signal<[(peer: EnginePeer, rating: Double)], NoError> {
        list |> mapToSignal { [self] entries -> Signal<[(peer: EnginePeer, rating: Double)], NoError> in
            guard !entries.isEmpty else { return .single([]) }
            let bots = entries.prefix(200), items = bots.map { Item.Peer.Peer(id: RecentPeerItemId($0.id).peerId) }
            let ratings = bots.map { $0.contents.get(RecentPeerItem.self)?.rating ?? 0 }
            return subscribe(EngineDataList(items)) |> distinctUntilChanged |> map { peers in zip(peers, ratings).compactMap { peer, rating in peer.map { ($0, rating) } } }
        }
    }
    func loomReadIsHiddenByCollapsedCommunity(_ peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
        subscribe(Item.Peer.Peer(id: peerId)) |> map { peer -> EnginePeer.Id? in
            guard case let .channel(channel)? = peer else { return nil }
            return channel.linkedCommunityId
        } |> distinctUntilChanged |> mapToSignal { [self] id -> Signal<Bool, NoError> in
            guard let id else { return .single(false) }
            return subscribe(Item.Peer.Peer(id: id)) |> map { peer in
                guard case let .community(community)? = peer else { return false }
                return community.collapsedInDialogs == true
            }
        } |> distinctUntilChanged
    }
}

public extension TelegramEngine.Peers {
    func resolvePeerByNameOnce(_ name: String) -> Signal<EnginePeer?, NoError> {
        resolvePeerByName(name: name, referrer: nil) |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            if case let .result(peer) = result { return .single(peer) }
            return .complete()
        } |> take(1)
    }

    func recentEnginePeers() -> Signal<[EnginePeer], NoError> {
        recentPeers() |> map { recent in
            if case let .peers(peers) = recent { return peers.map(EnginePeer.init) }
            return []
        }
    }
}

extension TelegramEngine {
    func loomReviewLogin(_ id: Int64, accept: Bool, in sessions: ActiveSessionsContext) -> Signal<Never, TerminateSessionError> {
        privacy.newSessionReviews() |> take(1) |> castError(TerminateSessionError.self) |> mapToSignal { [self] reviews in
            guard reviews.first?.id == id else { return .fail(.generic) }
            return accept ? privacy.confirmNewSessionReview(id: id) |> castError(TerminateSessionError.self) : sessions.remove(hash: id) |> `catch` { error -> Signal<Never, TerminateSessionError> in
                if error == .generic { sessions.loadMore() }
                return sessions.state |> filter { !$0.isLoadingMore } |> take(1) |> castError(TerminateSessionError.self)
                    |> mapToSignal { error == .freshReset || $0.sessions.contains { $0.hash == id } ? .fail(error) : .complete() }
            } |> then(privacy.removeNewSessionReviews(ids: [id]) |> castError(TerminateSessionError.self))
        }
    }
    public func setAutoremove(_ seconds: Int32, in id: EnginePeer.Id) -> Signal<Never, SetChatMessageAutoremoveTimeoutError> {
        peers.setChatMessageAutoremoveTimeoutInteractively(peerId: id, timeout: seconds == 0 ? nil : seconds) |> then(data.get(EngineData.Item.Peer.CachedData(id: id)) |> castError(SetChatMessageAutoremoveTimeoutError.self)
            |> mapToSignal { id.namespace == Namespaces.Peer.SecretChat || (LoomAppDataRecords.timer($0) ?? 0) == seconds ? .complete() : .fail(.generic) })
    }
    func loomReadHistoryView(_ location: EngineChatLocationInput, anchor: EngineMessageHistoryAnchorIndex, count: Int, tag: EngineHistoryViewInputTag? = nil) -> Signal<(EngineRawMessageHistoryView, EngineViewUpdateType, EngineInitialMessageHistoryData?), NoError> {
        messages.history(location: location, anchor: .index(anchor), count: max(2, count), tag: tag) |> map { ($0.view, $0.updateType, $0.initialData) }
    }
    public func loomReadFolderCounts(_ filters: [ChatListFilter], predicate: @escaping (ChatListFilter?) -> EngineChatListFilterPredicate?) -> Signal<[(ChatListFilter, Int)], NoError> {
        messages.chatListCounts(predicates: filters.map(predicate)) |> map { Array(zip(filters, $0)) }
    }
    public func mediaBecomesMessage(_ id: EngineMedia.Id, in peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
        messages.unsentMessageIds(peerId: peerId)
            |> mapToSignal { [data] in data.get(EngineDataList($0.map(EngineItem.Messages.Message.init(id:)))) }
            |> map { $0.contains { $0?.media.contains { $0.id == id } == true } }
            |> filter { $0 }
            |> take(1)
    }
    public func loomReadCommunityMessages(_ peerId: EnginePeer.Id) -> Signal<[EngineMessage], NoError> {
        data.subscribe(EngineItem.Messages.TopMessage(id: peerId)) |> mapToSignal { [data] message in
            guard let message else { return .single([]) }
            guard message.groupingKey != nil else { return .single([message]) }
            return data.subscribe(EngineItem.Messages.MessageGroup(id: message.id))
        }
    }
    public func loomReadLiveEdge(peerId: EnginePeer.Id, above newest: EngineMessage.Index) -> Signal<[EngineRawMessageHistoryEntry], NoError> {
        withStoredData { data in
            var entries: [EngineRawMessageHistoryEntry] = []
            for namespace in [Namespaces.Message.Cloud, Namespaces.Message.Local] {
                data.scanTopMessages(peerId: peerId, namespace: namespace, limit: 32) { message in
                    guard message.index > newest else { return false }
                    entries.append(EngineRawMessageHistoryEntry(message: message, isRead: false, location: nil, monthLocation: nil,
                        attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false)))
                    return true
                }
            }
            return entries.sorted { $0.index < $1.index }
        }
    }
    public func loomWriteRestoredEdits<Result>(_ key: EngineRawValueBoxKey, _ restore: @escaping (EnginePreferencesEntry?, (EngineMessage.Id) -> EngineRawMessage?, (EngineMessage.Id, Int64?) -> OpaqueChatInterfaceState?) -> (EnginePreferencesEntry?, Result)) -> Signal<Result, NoError> {
        preferences.updateWithMessages(id: key) { entry, message, composer in restore(entry, { message($0)?._asMessage() }, composer) }
    }

    public func loomWriteFailedAlbum(_ id: EngineMessage.Id, delete: Bool) -> Signal<[EngineMessage.Id], NoError> {
        messages.failedAlbumMessageIds(id: id, delete: delete)
    }
    public func loomReadItemCollectionItems(namespace: Int32, count: Int) -> Signal<[EngineRawItemCollectionItem], NoError> {
        itemCollections.view(orderedItemListCollectionIds: [], namespaces: [namespace], aroundIndex: nil, count: count) |> map { $0.entries.map(\.item) }
    }
    public func loomReadRecentMessages(_ peerId: EnginePeer.Id, count: Int) -> Signal<[EngineMessage], NoError> {
        loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, count: count) |> map { view, _, _ in view.entries.map { EngineMessage($0.message) } }
    }
    func loomReadInitialChatList(filterPredicate: EngineChatListFilterPredicate?, count: Int) -> Signal<(EngineRawChatListView, EngineViewUpdateType), NoError>? {
        account.viewTracker == nil ? nil : messages.tailChatListView(groupId: .root, filterPredicate: filterPredicate, count: count)
    }
    public func loomReadTailChatList(groupId: EnginePeerGroupId, filterPredicate: EngineChatListFilterPredicate? = nil, count: Int) -> Signal<(EngineRawChatListView, EngineViewUpdateType), NoError> {
        messages.tailChatListView(groupId: groupId, filterPredicate: filterPredicate, count: count)
    }
    func loomReadAroundChatList(groupId: EnginePeerGroupId, filterPredicate: EngineChatListFilterPredicate?, index: EngineChatListIndex,
                                count: Int) -> Signal<(EngineRawChatListView, EngineViewUpdateType), NoError> {
        messages.aroundChatListView(groupId: groupId, filterPredicate: filterPredicate, index: index, count: count)
    }
    public func loadAllChats() -> Signal<[EnginePeer]?, NoError> {
        let groups: [EnginePeerGroupId] = [.root, Namespaces.PeerGroup.archive]
        let pages = groups.map { group in
            loomReadTailChatList(groupId: group, count: 1) |> take(1) |> mapToSignal { [self] _ in
                messages.latestChatListHole(groupId: group)
            } |> mapToSignal { [self] gap -> Signal<Bool, NoError> in
                guard let gap else { return .single(true) }
                let index = EngineChatListIndex(pinningIndex: nil, messageIndex: gap.index).successor
                return .single(false) |> then(loomReadAroundChatList(groupId: group, filterPredicate: nil, index: index, count: 10) |> mapToSignal { _ in .never() })
            } |> take(until: { SignalTakeAction(passthrough: !$0, complete: $0) }) |> map { _ -> [EnginePeer]? in nil }
        }
        return pages[0] |> then(pages[1]) |> then(messages.completeChatListPeers(groupIds: groups))
    }
    public func loomReadPeerView(_ peerId: EnginePeer.Id) -> Signal<EngineRawPeerView, NoError> { peers.peerView(id: peerId) }
    func loomReadStoredMessageIndex(_ messageId: EngineMessage.Id) -> Signal<EngineMessage.Index?, NoError> { data.get(EngineData.Item.Messages.Message(id: messageId)) |> map { $0?.index } }
    func loomReadIsOrderedMediaSaved(_ id: EngineMedia.Id, listId: Int32) -> Signal<Bool, NoError> {
        orderedItems(listId) |> map { items in items.contains { RecentMediaItemId($0.id).mediaId == id } }
    }
    public func loomReadOrderedMedia(listId: Int32, limit: Int = 200) -> Signal<[RecentMediaItem], NoError> {
        orderedItems(listId) |> map { $0.prefix(limit).compactMap { $0.contents.get(RecentMediaItem.self) } }
    }
    func loomReadFeaturedStickerPacks() -> Signal<[FeaturedStickerPackItem], NoError> {
        orderedItems(Namespaces.OrderedItemList.CloudFeaturedStickerPacks) |> map { $0.prefix(200).compactMap { $0.contents.get(FeaturedStickerPackItem.self) } }
    }
    public func loomReadInstalledEmoji(exactly query: String) -> Signal<[StickerPackItem], NoError> {
        stickers.searchInstalledEmojiItems(query: query)
    }
    public func loomReadCanStopTypingDraft(peerId: EnginePeer.Id, threadId: Int64?) -> Signal<Bool, NoError> {
        messages.canStopIncomingTypingDraft(peerId: peerId, threadId: threadId)
    }
    func loomReadRecentInlineBots() -> Signal<[(peer: EnginePeer, rating: Double)], NoError> {
        data.loomReadRecentInlineBots(orderedItems(Namespaces.OrderedItemList.CloudRecentInlineBots))
    }
    private func orderedItems(_ listId: Int32) -> Signal<[EngineOrderedItemListEntry], NoError> {
        data.subscribe(EngineData.Item.OrderedLists.ListItems(collectionId: listId))
    }
    func loomReadPinnedTopics(_ peerId: EnginePeer.Id) -> Signal<[Int64], NoError> {
        let key: EngineRawPostboxViewKey = .messageHistoryThreadIndex(id: peerId, summaryComponents: EngineChatListEntrySummaryComponents())
        return combinedView(keys: [key]) |> mapToSignal { [self] _ in withStoredData { $0.pinnedThreads(peerId: peerId) } }
    }
    func loomReadPinnedChatIds(_ groupId: EnginePeerGroupId) -> Signal<[EnginePeer.Id], NoError> {
        loomReadTailChatList(groupId: groupId, count: 1) |> mapToSignal { [peers] _ in
            peers.getPinnedItemIds(location: .group(groupId)) |> map { $0.compactMap { if case let .peer(id) = $0 { return id }; return nil } }
        }
    }
    func loomReadHistoryTagCounts(peerId: EnginePeer.Id, tags: [EngineMessage.Tags]) -> Signal<[Int32?], NoError> {
        data.subscribe(EngineDataList(tags.map { EngineData.Item.Messages.MessageCount(peerId: peerId, threadId: nil, tag: $0) })) |> map { $0.map { $0.map { Int32(clamping: $0) } } }
    }
    func loomReadMessageCounterStats(_ keys: Set<EngineMessageCounterKey>) -> Signal<[EngineMessageCounterKey: EngineMessageCounterStats], NoError> {
        messages.messageCounterStats(keys: keys)
    }
    func loomReadMessageCounterPage(_ counterKey: EngineMessageCounterKey, cursorId: EngineMessage.Id.Id?, count: Int) -> Signal<([EngineRawMessage], Bool), NoError> {
        messages.unseenMessages(peerId: counterKey.peerId, threadId: counterKey.threadId, kind: counterKey.kind, after: cursorId, count: count)
        |> map { ($0.messages.map { $0._asMessage() }, $0.hasMore) }
    }
    func loomReadPeerMessageCounterCounts(_ id: EnginePeer.Id) -> Signal<(mentions: Int32, reactions: Int32, pollVotes: Int32), NoError> {
        let mention = EngineMessageCounterKey(peerId: id, threadId: nil, kind: .mention), reaction = EngineMessageCounterKey(peerId: id, threadId: nil, kind: .reaction), vote = EngineMessageCounterKey(peerId: id, threadId: nil, kind: .pollVote)
        return loomReadMessageCounterStats([mention, reaction, vote]) |> map { ($0[mention]?.count ?? 0, $0[reaction]?.count ?? 0, $0[vote]?.count ?? 0) }
    }
    func loomReadChats(folder: Int32, limit: Int, before: EngineChatListIndex?, paged: Bool, visibility: LoomTelegramReadVisibility, records: LoomAppDataRecords) -> AppDataSignal {
        let group: EnginePeerGroupId = folder == 1 ? Namespaces.PeerGroup.archive : .root, count = paged ? limit + 2 + min(visibility.hiddenPeerIds.count, 200) : limit
        func read(_ filter: EngineChatListFilterPredicate?) -> AppDataSignal {
            let predicate = visibleChatPredicate(filter, visibility: visibility)
            let views = before.map { loomReadAroundChatList(groupId: group, filterPredicate: predicate, index: $0, count: count) }
                ?? loomReadTailChatList(groupId: group, filterPredicate: predicate, count: count)
            return views |> map { view, _ in
                var items: [Value] = [], peers: [EngineRawPeer] = [], last: EngineChatListIndex?, more = view.earlierIndex != nil
                for entry in view.entries.reversed() {
                    guard case let .MessageEntry(data) = entry, let peer = data.renderedPeer.peer, visibility.isVisible(peer.id) else { continue }
                    if let before, data.index >= before { continue }
                    if items.count == limit { more = true; break }
                    items.append(records.chat(peer: EnginePeer(peer), pinned: data.index.pinningIndex != nil, counters: data.readState.map { EnginePeerReadCounters(state: $0) }, muted: data.isRemovedFromTotalUnreadCount, top: data.messages.first))
                    peers.append(peer)
                    last = data.index
                }
                guard paged else { return LoomAppDataUpdate(.list(items), native: peers) }
                return LoomAppDataUpdate(.record(["items": .list(items), "nextCursor": .optionalString(more ? last.map { LoomChatPosition.token($0, folder: folder) } : nil)]), native: peers)
            }
        }
        if folder <= 1 { return read(nil) }
        return loomFolderRead(peers.updatedChatListFilters(), folderId: folder, missing: LoomAppDataUpdate(paged ? .record(["items": .list([]), "nextCursor": .null]) : .list([]))) { read($0) }
    }
    func loomReadMigratedPeer(_ peerId: EnginePeer.Id) -> Signal<EnginePeer.Id?, NoError> {
        data.get(EngineData.Item.Peer.CachedData(id: peerId)) |> map { ($0 as? CachedChannelData)?.migrationReference?.maxMessageId.peerId }
    }
    func loomReadStoredGroupParticipants(_ peerId: EnginePeer.Id) -> Signal<[(EngineLegacyGroupParticipant, EnginePeer, EnginePeer.Presence?)]?, NoError> {
        data.get(EngineItem.Peer.LegacyGroupParticipants(id: peerId)) |> mapToSignal { [data] stored in
            guard case let .known(list) = stored else { return .single(nil) }
            let peers = EngineDataList(list.map { EngineItem.Peer.Peer(id: $0.peerId) }), presences = EngineDataList(list.map { EngineItem.Peer.Presence(id: $0.peerId) })
            return data.get(peers, presences) |> map { found, seen in list.indices.compactMap { i in found[i].map { (list[i], $0, seen[i]) } } }
        }
    }
    public func loomReadChannelStatsContext(_ peerId: EnginePeer.Id) -> ChannelStatsContext { peers.channelStatsContext(peerId: peerId) }
    public func loomReadGroupStatsContext(_ peerId: EnginePeer.Id) -> GroupStatsContext { peers.groupStatsContext(peerId: peerId) }
    func loomReadActiveStories(_ peerId: EnginePeer.Id, includeReadState: Bool = true) -> Signal<([EngineStoryItem], Int32), NoError> {
        let state: Signal<Stories.PeerState?, NoError> = includeReadState ? data.subscribe(EngineItem.Peer.StoryState(id: peerId)) : .single(nil)
        return combineLatest(data.subscribe(EngineItem.Peer.StoryItems(id: peerId)), state) |> mapToSignal { [data] entries, state in
            let maxReadId = state?.maxReadId ?? 0
            let stored = entries.prefix(200).compactMap { if case let .item(raw) = $0.value.get(Stories.StoredItem.self) { raw } else { nil } }
            let sources = stored.compactMap { item -> EnginePeer.Id? in if case let .known(id, _, _)? = item.forwardInfo { id } else { nil } }
            return data.get(EngineDataMap(Set(stored.compactMap(\.authorId) + sources).map(EngineItem.Peer.Peer.init))) |> map { found in
                let peers = found.compactMapValues { $0?._asPeer() }
                let items = stored.compactMap { raw -> EngineStoryItem? in
                    guard let media = raw.media else { return nil }
                    return EngineStoryItem(id: raw.id, timestamp: raw.timestamp, expirationTimestamp: raw.expirationTimestamp, media: EngineMedia(media), alternativeMediaList: raw.alternativeMediaList.map(EngineMedia.init), mediaAreas: raw.mediaAreas, text: raw.text, entities: raw.entities, views: nil, privacy: nil, isPinned: raw.isPinned, isExpired: raw.isExpired, isPublic: raw.isPublic, isPending: false, isCloseFriends: raw.isCloseFriends, isContacts: raw.isContacts, isSelectedContacts: raw.isSelectedContacts, isForwardingDisabled: raw.isForwardingDisabled, isEdited: raw.isEdited, isMy: raw.isMy, myReaction: raw.myReaction, forwardInfo: raw.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, peers: peers) }, music: raw.music.flatMap(EngineMedia.init), author: raw.authorId.flatMap { found[$0] ?? nil }, folderIds: raw.folderIds)
                }
                return (items, maxReadId)
            }
        }
    }
    func loomReadTypingActivities(peerId: EnginePeer.Id, isVisible: @escaping (EnginePeer.Id) -> Bool)
        -> Signal<[(id: EnginePeer.Id, peer: EnginePeer?, activity: PeerInputActivity)], NoError> {
        account.peerInputActivities(peerId: PeerActivitySpace(peerId: peerId, category: .global)) |> mapToSignal { [data] entries in
            let visible = entries.filter { $0.0.namespace != Namespaces.Peer.SecretChat && isVisible($0.0) }.prefix(50)
            guard !visible.isEmpty else { return .single([]) }
            return data.get(EngineDataList(visible.map { EngineData.Item.Peer.Peer(id: $0.0) })) |> map { peers in zip(visible, peers).map { ($0.0, $1, $0.1) } }
        }
    }
    public func searchMessagesWithCache(location: SearchMessagesLocation, query: String, state: SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState?), NoError> {
        let remote = messages.searchMessages(location: location, query: query, state: state) |> map { ($0, Optional($1)) }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state == nil, !text.isEmpty else { return remote }
        let cached: Signal<[EngineRawMessage], NoError>
        switch location {
        case let .peer(id, nil, nil, reactions, nil, nil, nil) where id.namespace != Namespaces.Peer.SecretChat && reactions?.isEmpty != false:
            cached = loomReadAnalyticsMessages(peerId: id, from: nil, to: nil, limit: 100)
        case let .general(.everywhere, group, nil, nil, nil, nil, nil):
            let predicate = chatListPredicate(for: "all", includeArchive: group == nil)
            cached = loomReadTailChatList(groupId: group ?? .root, filterPredicate: predicate, count: 100) |> take(1) |> map { view, _ in
                view.entries.flatMap { entry -> [EngineRawMessage] in
                    guard case let .MessageEntry(data) = entry else { return [] }
                    return data.messages
                }
            }
        default: return remote
        }
        let offline = account.network.connectionStatus |> filter { status in
            switch status { case .connecting, .waitingForNetwork: return true; default: return false }
        } |> take(1)
        let pending = offline |> mapToSignal { _ in cached } |> map { messages in
            let matches = messages.filter { $0.id.namespace == Namespaces.Message.Cloud && $0.text.localizedCaseInsensitiveContains(text) }.sorted { $0.index > $1.index }
            return SearchMessagesResult(messages: matches, readStates: [:], threadInfo: [:], totalCount: Int32(matches.count), completed: false)
        }
        return Signal<(SearchMessagesResult, SearchMessagesState?)?, NoError>.single(nil) |> then(remote |> map(Optional.init))
        |> mapToSignal { answer in
            if let answer { return .single(answer) }
            return pending |> filter { !$0.messages.isEmpty } |> map { ($0, nil) }
        }
    }
    func loomReadAnalyticsMessages(peerId: EnginePeer.Id, from: Int32?, to: Int32?, limit: Int) -> Signal<[EngineRawMessage], NoError> {
        let upper = to.map { EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max), timestamp: $0) }
            ?? EngineMessage.Index.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
        let lower = from.map { EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), timestamp: $0) }
            ?? EngineMessage.Index.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
        return withStoredData { $0.messages(peerId: peerId, namespace: Namespaces.Message.Cloud, from: upper, includeFrom: true, to: lower, limit: limit) }
    }
    func loomReadUnreadMessages(chats: [LoomUnreadChat], count: Int, upperBound: EngineMessage.Index?,
                                isVisible: @escaping (EngineRawMessage) -> Bool) -> Signal<([EngineRawMessage], [EnginePeer.Id]), NoError> {
        withStoredData { data in
            let limit = count + 1
            var collected: [EngineRawMessage] = [], missing: [EnginePeer.Id] = []
            for chat in chats {
                var top = chat.topIndex
                if let upperBound, upperBound < top { top = upperBound }
                if collected.count >= limit && top < collected[limit - 1].index { continue }
                let scan = scanUnreadIncoming(data, chat: chat, upperBound: upperBound, limit: limit, isVisible: isVisible)
                let expected = min(limit, Int(chat.unreadCount))
                if upperBound == nil && !scan.reachedReadMarker && scan.messages.count < expected && missing.count < 5 { missing.append(chat.peerId) }
                mergeUnreadMessages(scan.messages, into: &collected, limit: limit)
            }
            return (collected, missing)
        }
    }
}
@inline(__always)
func mergeUnreadMessages(_ messages: [EngineRawMessage], into collected: inout [EngineRawMessage], limit: Int) {
    guard !messages.isEmpty else { return }
    guard !collected.isEmpty else {
        collected = messages.count <= limit ? messages : Array(messages.prefix(limit))
        return
    }
    let oldest = collected[collected.count - 1].index
    if messages[0].index <= oldest {
        if collected.count < limit { collected.append(contentsOf: messages.prefix(limit - collected.count)) }
        return
    }
    if collected.count == limit && messages[messages.count / 2].index <= oldest {
        for message in messages {
            if message.index <= oldest { break }
            collected.append(message)
        }
    } else { collected.append(contentsOf: messages) }
    collected.sort { $0.index > $1.index }
    if collected.count > limit { collected.removeLast(collected.count - limit) }
}

private struct LoomUnreadScan { let messages: [EngineRawMessage], reachedReadMarker: Bool }
private func scanUnreadIncoming(_ data: borrowing EngineStoredData, chat: LoomUnreadChat, upperBound: EngineMessage.Index?, limit: Int, isVisible: (EngineRawMessage) -> Bool) -> LoomUnreadScan {
    let cloud = Namespaces.Message.Cloud, peerId = chat.peerId, peerState = data.readState(peerId)
    let lower = EngineMessage.Index.lowerBound(peerId: peerId, namespace: cloud)
    var from: EngineMessage.Index
    if let upperBound {
        from = EngineMessage.Index.upperBound(peerId: peerId, timestamp: upperBound.timestamp, namespace: cloud)
    } else { from = EngineMessage.Index.upperBound(peerId: peerId, namespace: cloud) }
    var threadReadIds: [Int64: Int32] = [:], found: [EngineRawMessage] = [], scanned = 0
    let scanLimit = chat.isForum ? 400 : 1000, batchSize = 64
    var reachedReadMarker = false
    scan: while scanned < scanLimit {
        let batch = data.messages(peerId: peerId, namespace: cloud, from: from, includeFrom: false, to: lower, limit: batchSize)
        if batch.isEmpty { break }
        for message in batch {
            scanned += 1
            if let upperBound, !(message.index < upperBound) { continue }
            let isRead: Bool
            if chat.isForum {
                let threadId = message.threadId ?? 1
                let maxReadId: Int32?
                if let cached = threadReadIds[threadId] { maxReadId = cached } else {
                    let info = data.threadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self)
                    maxReadId = info?.maxIncomingReadId
                    if let maxReadId { threadReadIds[threadId] = maxReadId }
                }
                if let maxReadId { isRead = message.id.id <= maxReadId } else { isRead = peerState?.isIncomingMessageIndexRead(message.index) ?? true }
            } else {
                isRead = peerState?.isIncomingMessageIndexRead(message.index) ?? true
                if isRead {
                    reachedReadMarker = true
                    break scan
                }
            }
            guard !isRead, message.flags.contains(.Incoming), isVisible(message) else { continue }
            found.append(message)
            if found.count >= limit { break scan }
        }
        from = batch[batch.count - 1].index
        if batch.count < batchSize { break }
    }
    return LoomUnreadScan(messages: found, reachedReadMarker: reachedReadMarker)
}

extension TelegramEngine {
    public func resolveStory(_ id: EngineStoryId) -> Signal<EngineStoryId?, NoError> {
        let stored = data.get(EngineItem.Peer.StoredStory(id: id)) |> map { $0 == nil ? nil : id }
        return stored |> mapToSignal { [messages] existing in
            existing.map(Signal.single) ?? (messages.refreshStories(peerId: id.peerId, ids: [id.id]) |> map { _ -> EngineStoryId? in } |> then(stored))
        }
    }
    package func loomCachePickerPeers(_ peers: [EngineRawPeer]) -> Signal<Void, NoError> { self.peers.cachePeers(peers) }
    public func loomReadNotificationSettings<T>(_ read: @escaping (GlobalNotificationSettingsSet, (EnginePeer.Id) -> TelegramPeerNotificationSettings?, (EnginePeer.Id) -> Bool, (EnginePeer.Id) -> EngineRawPeer?, (EnginePeer.Id, Int64) -> MessageHistoryThreadData?) -> T) -> Signal<T, NoError> {
        withStoredData { data in
            let global = data.preference(PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
            return read(global, { data.notificationSettings($0) as? TelegramPeerNotificationSettings }, { data.isContact($0) }, { data.peer($0) }) {
                data.threadInfo(peerId: $0, threadId: $1)?.data.get(MessageHistoryThreadData.self)
            }
        }
    }
    public func loomReadNotificationStatus<T>(_ isRead: @escaping (EngineRawMessage?, Bool, (Int64) -> Int32?, (EngineMessage.Index) -> Bool) -> Bool, _ read: @escaping ((EngineMessage.Id, Bool) -> Bool) -> T) -> Signal<T, NoError> {
        withStoredData { data in
            read { id, reaction in
                isRead(data.message(id), reaction, { data.threadInfo(peerId: id.peerId, threadId: $0)?.data.get(MessageHistoryThreadData.self)?.maxIncomingReadId },
                       { data.readState(id.peerId)?.isIncomingMessageIndexRead($0) ?? false })
            }
        }
    }
    public func loomReadNotificationMessage(_ id: EngineMessage.Id) -> Signal<(EngineMessage, Bool)?, NoError> {
        withStoredData { data in
            guard let message = data.message(id) else { return nil }
            let newest = message.threadId.flatMap { data.topThreadMessage(peerId: id.peerId, threadId: $0, namespaces: [id.namespace]) }
            return (EngineMessage(message), newest == message.index)
        }
    }
    public func loomReadNotificationCounts() -> Signal<Void, NoError> { unreadCounts(items: [.total(nil), .totalInGroup(Namespaces.PeerGroup.archive)]) |> map { _ in () } }
    public func storedPeerNotificationSettings(_ ids: Set<EnginePeer.Id>) -> Signal<[EnginePeer.Id: TelegramPeerNotificationSettings], NoError> {
        data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.StoredNotificationSettings.init))) |> map { $0.compactMapValues { $0?._asNotificationSettings() } }
    }
    public func loomProfileView(peerId: EnginePeer.Id) -> Signal<EngineRawPeerView, NoError> { peers.storedPeerView(id: peerId) }
    public func loomReadStickerPackItems<T>(_ read: @escaping ((EngineItemCollectionId) -> [StickerPackItem]) -> T) -> Signal<T, NoError> {
        withStoredData { data in read { data.collectionItems($0).compactMap { $0 as? StickerPackItem } } }
    }
    public func loomReadEmojiPackContents(_ id: EngineItemCollectionId, minimum: Int) -> Signal<[StickerPackItem], NoError> {
        withStoredData { data in
            let top = data.orderedItem(collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks, itemId: FeaturedStickerPackItemId(id.id).rawValue)?.contents.get(FeaturedStickerPackItem.self)?.topItems ?? []
            return !top.isEmpty && top.count >= minimum ? top : data.collectionItems(id).compactMap { $0 as? StickerPackItem }
        }
    }
    public func loomReadInstalledEmoji(matching tokens: [String]) -> Signal<[StickerPackItem], NoError> { stickers.searchInstalledEmojiItems(tokens: tokens) }
    public func loomReadReactionCollections(_ lists: [Int32], count: Int) -> Signal<(items: () -> [EngineItemCollectionId: [StickerPackItem]], packs: [StickerPackCollectionInfo], lists: [(Int32, [EngineCodableEntry])]), NoError> {
        itemCollections.view(orderedItemListCollectionIds: lists, namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: count) |> map { view in
            let items = { view.entries.reduce(into: [EngineItemCollectionId: [StickerPackItem]]()) { result, entry in
                if let item = entry.item as? StickerPackItem { result[entry.index.collectionId, default: []].append(item) }
            } }
            return (items, view.collectionInfos.compactMap { $0.1 as? StickerPackCollectionInfo }, view.orderedItemListsViews.map { ($0.collectionId, $0.items.map(\.contents)) })
        }
    }
    public func loomReadEmojiPacks(listIds: [Int32]) -> Signal<([LoomEmojiPack], [(Int32, [EngineCodableEntry])]), NoError> {
        let lists = combineLatest(listIds.map { data.subscribe(EngineItem.OrderedLists.ListItems(collectionId: $0)) })
        return combineLatest(data.subscribe(EngineItem.ItemCollections.InstalledPackInfos(namespace: Namespaces.ItemCollection.CloudEmojiPacks)), lists) |> map { entries, items in
            let packs = entries.compactMap { entry in (entry.info as? StickerPackCollectionInfo).map { ($0, entry.firstItem as? StickerPackItem, Int(entry.count), [StickerPackItem]()) } }
            return (packs, zip(listIds, items).map { ($0, $1.map(\.contents)) })
        }
    }
    public func loomReadStickerPage(collectionIndex: Int32, collectionId: EngineItemCollectionId, around item: StickerPackItem, ids: Set<Int64>, count: Int) -> Signal<[Int64: TelegramMediaFile], NoError> {
        let center = EngineItemCollectionViewEntryIndex(collectionIndex: collectionIndex, collectionId: collectionId, itemIndex: item.index)
        return itemCollections.view(orderedItemListCollectionIds: [], namespaces: [collectionId.namespace], aroundIndex: center, count: count + 2)
            |> take(1) |> mapToSignal { view -> Signal<[Int64: TelegramMediaFile], NoError> in
                var files: [Int64: TelegramMediaFile] = [:]
                for entry in view.entries where entry.index.collectionId == collectionId {
                    if let item = entry.item as? StickerPackItem, ids.contains(item.file.fileId.id) { files[item.file.fileId.id] = item.file._parse() }
                }
                if files.count == ids.count { return .single(files) }
                return self.loomReadStickerPackItems { stored in
                    stored(collectionId).reduce(into: files) { result, item in if ids.contains(item.file.fileId.id), result[item.file.fileId.id] == nil { result[item.file.fileId.id] = item.file._parse() } }
                }
            }
    }
}
public typealias LoomEmojiPack = (info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])
