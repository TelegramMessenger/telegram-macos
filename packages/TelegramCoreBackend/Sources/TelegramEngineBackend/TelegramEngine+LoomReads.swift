import Postbox
import SwiftSignalKit
import TelegramCore

public typealias EngineItem = TelegramEngine.EngineData.Item
func loomMessageCounterStartId(after cursorId: MessageId.Id?) -> MessageId.Id? {
    guard cursorId != .max else { return nil }
    return (cursorId ?? 0) + 1
}

extension TelegramEngine.EngineData {
    public func peerAndContact(_ id: EnginePeer.Id) -> Signal<(EnginePeer?, Bool), NoError> { get(Item.Peer.Peer(id: id), Item.Peer.IsContact(id: id)) }

    public func storedPeer(_ id: EnginePeer.Id) -> Signal<EnginePeer?, NoError> {
        get(Item.Peer.Peer(id: id))
    }

    package func loomReadStoredPeers(_ ids: [PeerId]) -> Signal<[EnginePeer], NoError> {
        guard !ids.isEmpty else { return .single([]) }
        let items = ids.map { Item.Peer.Peer(id: $0) }
        return subscribe(EngineDataList(items)) |> map { $0.compactMap { $0 } } |> distinctUntilChanged
    }
    func loomReadRecentInlineBots(_ list: Signal<[OrderedItemListEntry], NoError>) -> Signal<[(peer: EnginePeer, rating: Double)], NoError> {
        list |> mapToSignal { [self] entries -> Signal<[(peer: EnginePeer, rating: Double)], NoError> in
            guard !entries.isEmpty else { return .single([]) }
            let bots = entries.prefix(200), items = bots.map { Item.Peer.Peer(id: RecentPeerItemId($0.id).peerId) }
            let ratings = bots.map { $0.contents.get(RecentPeerItem.self)?.rating ?? 0 }
            return subscribe(EngineDataList(items)) |> distinctUntilChanged |> map { peers in zip(peers, ratings).compactMap { peer, rating in peer.map { ($0, rating) } } }
        }
    }
    func loomReadIsHiddenByCollapsedCommunity(_ peerId: PeerId) -> Signal<Bool, NoError> {
        subscribe(Item.Peer.Peer(id: peerId)) |> map { peer -> PeerId? in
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

extension TelegramEngine {
    func loomReviewLogin(_ id: Int64, accept: Bool, in sessions: ActiveSessionsContext) -> Signal<Never, TerminateSessionError> {
        newSessionReviews(postbox: account.postbox) |> take(1) |> castError(TerminateSessionError.self) |> mapToSignal { [self] reviews in
            guard reviews.first?.id == id else { return .fail(.generic) }
            return accept ? privacy.confirmNewSessionReview(id: id) |> castError(TerminateSessionError.self) : sessions.remove(hash: id) |> `catch` { error -> Signal<Never, TerminateSessionError> in
                if error == .generic { sessions.loadMore() }
                return sessions.state |> filter { !$0.isLoadingMore } |> take(1) |> castError(TerminateSessionError.self)
                    |> mapToSignal { error == .freshReset || $0.sessions.contains { $0.hash == id } ? .fail(error) : .complete() }
            } |> then(removeNewSessionReviews(postbox: account.postbox, ids: [id]) |> castError(TerminateSessionError.self))
        }
    }
    public func setAutoremove(_ seconds: Int32, in id: PeerId) -> Signal<Never, SetChatMessageAutoremoveTimeoutError> {
        peers.setChatMessageAutoremoveTimeoutInteractively(peerId: id, timeout: seconds == 0 ? nil : seconds) |> then(data.get(EngineData.Item.Peer.CachedData(id: id)) |> castError(SetChatMessageAutoremoveTimeoutError.self)
            |> mapToSignal { id.namespace == Namespaces.Peer.SecretChat || (LoomAppDataRecords.timer($0) ?? 0) == seconds ? .complete() : .fail(.generic) })
    }
    func loomReadHistoryView(_ location: ChatLocationInput, anchor: MessageHistoryAnchorIndex, count: Int,
                             tag: HistoryViewInputTag? = nil) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        account.viewTracker.aroundMessageHistoryViewForLocation(location, index: anchor, anchorIndex: anchor, count: max(2, count),
                                                               fixedCombinedReadStates: nil, tag: tag, appendMessagesFromTheSameGroup: false, orderStatistics: [])
    }
    public func loomReadRecentMessages(_ peerId: EnginePeer.Id, count: Int) -> Signal<[EngineMessage], NoError> {
        loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, count: count) |> map { view, _, _ in view.entries.map { EngineMessage($0.message) } }
    }
    func loomReadInitialChatList(filterPredicate: ChatListFilterPredicate?, count: Int) -> Signal<(ChatListView, ViewUpdateType), NoError>? {
        account.viewTracker?.tailChatListView(groupId: .root, filterPredicate: filterPredicate, count: count)
    }
    public func loomReadTailChatList(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate? = nil, count: Int) -> Signal<(ChatListView, ViewUpdateType), NoError> {
        account.viewTracker.tailChatListView(groupId: groupId, filterPredicate: filterPredicate, count: count)
    }
    func loomReadAroundChatList(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate?, index: ChatListIndex,
                                count: Int) -> Signal<(ChatListView, ViewUpdateType), NoError> {
        account.viewTracker.aroundChatListView(groupId: groupId, filterPredicate: filterPredicate, index: index, count: count)
    }
    public func loadAllChats() -> Signal<[EnginePeer]?, NoError> {
        let groups = [PeerGroupId.root, Namespaces.PeerGroup.archive]
        let pages = groups.map { group in
            loomReadTailChatList(groupId: group, count: 1) |> take(1) |> mapToSignal { [self] _ in
                storedView(.allChatListHoles(group), \AllChatListHolesView.latestHole, default: nil)
            } |> distinctUntilChanged |> mapToSignal { [self] gap -> Signal<Bool, NoError> in
                guard let gap else { return .single(true) }
                let index = ChatListIndex(pinningIndex: nil, messageIndex: gap.index).successor
                return .single(false) |> then(loomReadAroundChatList(groupId: group, filterPredicate: nil, index: index, count: 10) |> mapToSignal { _ in .never() })
            } |> take(until: { SignalTakeAction(passthrough: !$0, complete: $0) }) |> map { _ -> [EnginePeer]? in nil }
        }
        return pages[0] |> then(pages[1]) |> then(account.postbox.transaction { transaction -> [EnginePeer]? in
            guard groups.allSatisfy({ transaction.allChatListHoles(groupId: $0).isEmpty }) else { return nil }
            var seen = Set<EnginePeer.Id>()
            return groups.flatMap { transaction.chatListGetAllPeerIds(groupId: $0) }.compactMap { seen.insert($0).inserted ? transaction.getPeer($0).map(EnginePeer.init) : nil }
        })
    }
    public func loomReadPeerView(_ peerId: PeerId) -> Signal<PeerView, NoError> { account.viewTracker.peerView(peerId) }
    func loomReadStoredMessageIndex(_ messageId: MessageId) -> Signal<MessageIndex?, NoError> { data.get(EngineData.Item.Messages.Message(id: messageId)) |> map { $0?.index } }
    func loomReadIsOrderedMediaSaved(_ id: MediaId, listId: Int32) -> Signal<Bool, NoError> {
        orderedItems(listId) |> map { items in items.contains { RecentMediaItemId($0.id).mediaId == id } }
    }
    public func loomReadOrderedMedia(listId: Int32, limit: Int = 200) -> Signal<[RecentMediaItem], NoError> {
        orderedItems(listId) |> map { $0.prefix(limit).compactMap { $0.contents.get(RecentMediaItem.self) } }
    }
    func loomReadFeaturedStickerPacks() -> Signal<[FeaturedStickerPackItem], NoError> {
        orderedItems(Namespaces.OrderedItemList.CloudFeaturedStickerPacks) |> map { $0.prefix(200).compactMap { $0.contents.get(FeaturedStickerPackItem.self) } }
    }
    func loomReadRecentInlineBots() -> Signal<[(peer: EnginePeer, rating: Double)], NoError> {
        data.loomReadRecentInlineBots(orderedItems(Namespaces.OrderedItemList.CloudRecentInlineBots))
    }
    private func orderedItems(_ listId: Int32) -> Signal<[OrderedItemListEntry], NoError> {
        data.subscribe(EngineData.Item.OrderedLists.ListItems(collectionId: listId))
    }
    func loomReadPinnedTopics(_ peerId: PeerId) -> Signal<[Int64], NoError> {
        let key: PostboxViewKey = .messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents()), postbox = account.postbox
        return postbox.combinedView(keys: [key]) |> mapToSignal { _ in postbox.transaction { $0.getPeerPinnedThreads(peerId: peerId) } }
    }
    func loomReadPinnedChatIds(_ groupId: PeerGroupId) -> Signal<[PeerId], NoError> {
        loomReadTailChatList(groupId: groupId, count: 1) |> mapToSignal { [peers] _ in
            peers.getPinnedItemIds(location: .group(groupId)) |> map { items in
                items.compactMap { item in
                    if case let .peer(peerId) = item { return peerId }
                    return nil
                }
            }
        }
    }
    func loomReadHistoryTagCounts(peerId: PeerId, tags: [MessageTags]) -> Signal<[Int32?], NoError> {
        data.subscribe(EngineDataList(tags.map { EngineData.Item.Messages.MessageCount(peerId: peerId, threadId: nil, tag: $0) })) |> map { $0.map { $0.map { Int32(clamping: $0) } } }
    }
    func loomReadMessageCounterStats(_ keys: Set<MessageCounterKey>) -> Signal<[MessageCounterKey: MessageCounterStats], NoError> {
        storedView(.messageCounterStats(keys: keys), \MessageCounterStatsView.stats, default: [:])
    }
    func loomReadMessageCounterPage(_ counterKey: MessageCounterKey, cursorId: MessageId.Id?, count: Int) -> Signal<([Message], Bool), NoError> {
        guard let startId = loomMessageCounterStartId(after: cursorId) else { return .single(([], false)) }
        let viewKey: PostboxViewKey = .messageCounterStats(keys: [counterKey]), postbox = account.postbox
        return postbox.combinedView(keys: [viewKey]) |> mapToSignal { _ in
            postbox.transaction { transaction in
                let ids = transaction.getMessageCounterMembers(counterKey, from: startId, limit: count + 1)
                let messages = ids.prefix(count).compactMap { id in transaction.getMessage(MessageId(peerId: counterKey.peerId, namespace: Namespaces.Message.Cloud, id: id)) }
                return (messages, ids.count > count)
            }
        }
    }
    func loomReadMigratedPeer(_ peerId: PeerId) -> Signal<PeerId?, NoError> {
        data.get(EngineData.Item.Peer.CachedData(id: peerId)) |> map { ($0 as? CachedChannelData)?.migrationReference?.maxMessageId.peerId }
    }
    func loomReadStoredGroupParticipants(_ peerId: PeerId) -> Signal<[(GroupParticipant, Peer, PeerPresence?)]?, NoError> {
        account.postbox.transaction { transaction in
            guard let cached = transaction.getPeerCachedData(peerId: peerId) as? CachedGroupData, let participants = cached.participants?.participants else { return nil }
            return participants.compactMap { participant in
                guard let peer = transaction.getPeer(participant.peerId) else { return nil }
                return (participant, peer, transaction.getPeerPresence(peerId: participant.peerId))
            }
        }
    }
    public func loomReadChannelStatsContext(_ peerId: PeerId) -> ChannelStatsContext { ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: peerId) }
    public func loomReadGroupStatsContext(_ peerId: PeerId) -> GroupStatsContext {
        GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peerId)
    }
    func loomReadActiveStories(_ peerId: PeerId, includeReadState: Bool = true) -> Signal<([EngineStoryItem], Int32), NoError> {
        let itemsKey: PostboxViewKey = .storyItems(peerId: peerId), stateKey: PostboxViewKey = .storiesState(key: .peer(peerId)), postbox = account.postbox
        return postbox.combinedView(keys: includeReadState ? [itemsKey, stateKey] : [itemsKey]) |> mapToSignal { views in
            let entries = (views.views[itemsKey] as? StoryItemsView)?.items ?? []
            let maxReadId = (views.views[stateKey] as? StoryStatesView)?.value?.get(Stories.PeerState.self)?.maxReadId ?? 0
            return postbox.transaction { transaction in
                let items = entries.prefix(200).compactMap { entry -> EngineStoryItem? in
                    guard case let .item(raw) = entry.value.get(Stories.StoredItem.self), let media = raw.media else { return nil }
                    return EngineStoryItem(id: raw.id, timestamp: raw.timestamp, expirationTimestamp: raw.expirationTimestamp, media: EngineMedia(media),
                        alternativeMediaList: raw.alternativeMediaList.map(EngineMedia.init), mediaAreas: raw.mediaAreas,
                        text: raw.text, entities: raw.entities, views: nil, privacy: nil, isPinned: raw.isPinned,
                        isExpired: raw.isExpired, isPublic: raw.isPublic, isPending: false, isCloseFriends: raw.isCloseFriends,
                        isContacts: raw.isContacts, isSelectedContacts: raw.isSelectedContacts,
                        isForwardingDisabled: raw.isForwardingDisabled, isEdited: raw.isEdited, isMy: raw.isMy, myReaction: raw.myReaction,
                        forwardInfo: raw.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, transaction: transaction) }, music: raw.music.flatMap(EngineMedia.init),
                        author: raw.authorId.flatMap { transaction.getPeer($0).flatMap(EnginePeer.init) }, folderIds: raw.folderIds)
                }
                return (items, maxReadId)
            }
        }
    }
    func loomReadTypingActivities(peerId: PeerId, isVisible: @escaping (PeerId) -> Bool)
        -> Signal<[(id: PeerId, peer: EnginePeer?, activity: PeerInputActivity)], NoError> {
        account.peerInputActivities(peerId: PeerActivitySpace(peerId: peerId, category: .global)) |> mapToSignal { [data] entries in
            let visible = entries.filter { $0.0.namespace != Namespaces.Peer.SecretChat && isVisible($0.0) }.prefix(50)
            guard !visible.isEmpty else { return .single([]) }
            return data.get(EngineDataList(visible.map { EngineData.Item.Peer.Peer(id: $0.0) })) |> map { peers in zip(visible, peers).map { ($0.0, $1, $0.1) } }
        }
    }
    func loomReadAnalyticsMessages(peerId: PeerId, from: Int32?, to: Int32?, limit: Int) -> Signal<[Message], NoError> {
        let upper = to.map { MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max), timestamp: $0) }
            ?? MessageIndex.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
        let lower = from.map { MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), timestamp: $0) }
            ?? MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
        return account.postbox.transaction { transaction in
            transaction.getMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, from: upper, includeFrom: true, to: lower, limit: limit)
        }
    }
    func loomReadUnreadMessages(chats: [LoomUnreadChat], count: Int, upperBound: MessageIndex?,
                                isVisible: @escaping (Message) -> Bool) -> Signal<([Message], [PeerId]), NoError> {
        account.postbox.transaction { transaction in
            let limit = count + 1
            var collected: [Message] = [], missing: [PeerId] = []
            for chat in chats {
                var top = chat.topIndex
                if let upperBound, upperBound < top { top = upperBound }
                if collected.count >= limit && top < collected[limit - 1].index { continue }
                let scan = scanUnreadIncoming(transaction, chat: chat, upperBound: upperBound, limit: limit, isVisible: isVisible)
                let expected = min(limit, Int(chat.unreadCount))
                if upperBound == nil && !scan.reachedReadMarker && scan.messages.count < expected && missing.count < 5 { missing.append(chat.peerId) }
                mergeUnreadMessages(scan.messages, into: &collected, limit: limit)
            }
            return (collected, missing)
        }
    }
}
@inline(__always)
func mergeUnreadMessages(_ messages: [Message], into collected: inout [Message], limit: Int) {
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

private struct LoomUnreadScan { let messages: [Message], reachedReadMarker: Bool }
private func scanUnreadIncoming(_ transaction: Transaction, chat: LoomUnreadChat, upperBound: MessageIndex?, limit: Int, isVisible: (Message) -> Bool) -> LoomUnreadScan {
    let cloud = Namespaces.Message.Cloud, peerId = chat.peerId, peerState = transaction.getCombinedPeerReadState(peerId)
    let lower = MessageIndex.lowerBound(peerId: peerId, namespace: cloud)
    var from: MessageIndex
    if let upperBound {
        from = MessageIndex.upperBound(peerId: peerId, timestamp: upperBound.timestamp, namespace: cloud)
    } else { from = MessageIndex.upperBound(peerId: peerId, namespace: cloud) }
    var threadReadIds: [Int64: Int32] = [:], found: [Message] = [], scanned = 0
    let scanLimit = chat.isForum ? 400 : 1000, batchSize = 64
    var reachedReadMarker = false
    scan: while scanned < scanLimit {
        let batch = transaction.getMessages(peerId: peerId, namespace: cloud, from: from, includeFrom: false, to: lower, limit: batchSize)
        if batch.isEmpty { break }
        for message in batch {
            scanned += 1
            if let upperBound, !(message.index < upperBound) { continue }
            let isRead: Bool
            if chat.isForum {
                let threadId = message.threadId ?? 1
                let maxReadId: Int32?
                if let cached = threadReadIds[threadId] { maxReadId = cached } else {
                    let data = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self)
                    maxReadId = data?.maxIncomingReadId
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
    func storedStoryId(_ id: StoryId) -> Signal<StoryId?, NoError> { account.postbox.transaction { $0.getStory(id: id)?.get(Stories.StoredItem.self) == nil ? nil : id } }
    func storedView<View: PostboxView, T>(_ key: PostboxViewKey, _ field: KeyPath<View, T>, default fallback: T) -> Signal<T, NoError> {
        account.postbox.combinedView(keys: [key]) |> map { ($0.views[key] as? View)?[keyPath: field] ?? fallback }
    }
    public func storedPeerNotificationSettings(_ ids: Set<EnginePeer.Id>) -> Signal<[EnginePeer.Id: TelegramPeerNotificationSettings], NoError> {
        storedView(.peerNotificationSettings(peerIds: ids), \PeerNotificationSettingsView.notificationSettings, default: [:]) |> map { $0.compactMapValues { $0 as? TelegramPeerNotificationSettings } }
    }
    public func loomProfileView(peerId: PeerId) -> Signal<PeerView, NoError> { account.postbox.peerView(id: peerId) }
}

public typealias LoomOrderedLists = (media: [Int32: [RecentMediaItem]], reactions: [Int32: [RecentReactionItem]], gifts: [RecentStarGiftItem])
public typealias LoomEmojiPack = (info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])

public func loomOrderedLists(_ views: [OrderedItemListView]) -> LoomOrderedLists {
    var result: LoomOrderedLists = ([:], [:], [])
    for list in views {
        switch list.collectionId {
        case Namespaces.OrderedItemList.CloudUniqueStarGifts: result.gifts = list.items.compactMap { $0.contents.get(RecentStarGiftItem.self) }
        case Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions: result.reactions[list.collectionId] = list.items.compactMap { $0.contents.get(RecentReactionItem.self) }
        default: result.media[list.collectionId] = list.items.compactMap { $0.contents.get(RecentMediaItem.self) }
        }
    }
    return result
}

extension TelegramEngine {
    public func loomReadStickerPackItems<T>(_ read: @escaping ((ItemCollectionId) -> [StickerPackItem]) -> T) -> Signal<T, NoError> {
        account.postbox.transaction { transaction in read { transaction.getItemCollectionItems(collectionId: $0).compactMap { $0 as? StickerPackItem } } }
    }
    public func loomReadEmojiPackContents(_ id: ItemCollectionId, minimum: Int) -> Signal<[StickerPackItem], NoError> {
        account.postbox.transaction { transaction in
            let top = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks, itemId: FeaturedStickerPackItemId(id.id).rawValue)?.contents.get(FeaturedStickerPackItem.self)?.topItems ?? []
            return !top.isEmpty && top.count >= minimum ? top : transaction.getItemCollectionItems(collectionId: id).compactMap { $0 as? StickerPackItem }
        }
    }
    public func loomReadInstalledEmoji(matching tokens: [String]) -> Signal<[StickerPackItem], NoError> {
        account.postbox.transaction { $0.searchItemCollection(namespace: Namespaces.ItemCollection.CloudEmojiPacks, query: .any(tokens.map { ValueBoxKey($0) })).compactMap { $0 as? StickerPackItem } }
    }
    public func loomReadEmojiPacks(listIds: [Int32]) -> Signal<([LoomEmojiPack], LoomOrderedLists), NoError> {
        let infos = PostboxViewKey.itemCollectionInfos(namespaces: [Namespaces.ItemCollection.CloudEmojiPacks])
        let keys = listIds.map { PostboxViewKey.orderedItemList(id: $0) }
        return account.postbox.combinedView(keys: [infos] + keys) |> map { view -> ([LoomEmojiPack], LoomOrderedLists) in
            let entries = (view.views[infos] as? ItemCollectionInfosView)?.entriesByNamespace[Namespaces.ItemCollection.CloudEmojiPacks] ?? []
            let packs = entries.compactMap { entry -> LoomEmojiPack? in
                guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                return (info, entry.firstItem as? StickerPackItem, Int(entry.count), [])
            }
            return (packs, loomOrderedLists(keys.compactMap { view.views[$0] as? OrderedItemListView }))
        }
    }
    public func loomReadStickerPage(collectionIndex: Int32, collectionId: ItemCollectionId, around item: StickerPackItem, ids: Set<Int64>, count: Int) -> Signal<[Int64: TelegramMediaFile], NoError> {
        let store = account.postbox, center = ItemCollectionViewEntryIndex(collectionIndex: collectionIndex, collectionId: collectionId, itemIndex: item.index)
        return store.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [collectionId.namespace], aroundIndex: center, count: count + 2)
            |> take(1) |> mapToSignal { view -> Signal<[Int64: TelegramMediaFile], NoError> in
                var files: [Int64: TelegramMediaFile] = [:]
                for entry in view.entries where entry.index.collectionId == collectionId {
                    if let item = entry.item as? StickerPackItem, ids.contains(item.file.fileId.id) { files[item.file.fileId.id] = item.file._parse() }
                }
                if files.count == ids.count { return .single(files) }
                return store.transaction { transaction in
                    var result = files
                    for case let item as StickerPackItem in transaction.getItemCollectionItems(collectionId: collectionId) {
                        let id = item.file.fileId.id
                        if ids.contains(id), result[id] == nil { result[id] = item.file._parse() }
                    }
                    return result
                }
            }
    }
}
