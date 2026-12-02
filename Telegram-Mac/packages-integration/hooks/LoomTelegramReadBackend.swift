import Foundation
import HiddenChats
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class LoomTelegramEngineReadBackend: TelegramReadBackend {
    let engine: TelegramEngine
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let visibility: Signal<HiddenChatsVisibility, NoError>
    private let searchCursors = SearchCursorStore()

    init(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>, visibility: Signal<HiddenChatsVisibility, NoError>) {
        self.engine = engine
        self.accountManager = accountManager
        self.visibility = visibility
    }

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        let read = MetaDisposable()
        let gate = TelegramReadVisibilityGate()
        var hasVisibility = false
        let privacy = (visibility
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            lhs.isPrivate == rhs.isPrivate && (lhs.isPrivate || lhs.hiddenPeerIds == rhs.hiddenPeerIds)
        })
        |> deliverOnMainQueue).start(next: { visibility in
            guard let generation = gate.advance() else { return }
            let refresh = hasVisibility
            hasVisibility = true
            let publish: (Value) -> Void = { value in
                gate.perform(generation) { emit(value) }
            }
            if refresh { publish(TelegramReadVisibility.invalidated) }
            read.set(nil)
            let startRead = {
                if refresh && !visibility.isPrivate && !source.once {
                    publish(TelegramReadVisibility.cleared)
                }
                guard gate.isCurrent(generation) else { return }
                let policy = TelegramReadVisibility(hiddenPeerIds: Set(visibility.hiddenPeerIds.map(telegramReadPeerKey)), isPrivate: visibility.isPrivate)
                let cancel = policy.start(source, arguments: arguments, emit: publish, complete: {
                    gate.perform(generation, complete)
                }) { arguments, emit, complete in
                    self.startEngine(source, arguments: arguments, visibility: visibility, emit: emit, complete: complete)
                }
                if gate.isCurrent(generation) {
                    read.set(ActionDisposable(action: cancel))
                } else {
                    cancel()
                }
            }
            if refresh {
                DispatchQueue.main.async(execute: startRead)
            } else {
                startRead()
            }
        })
        return {
            gate.cancel()
            privacy.dispose()
            read.dispose()
        }
    }

    func observe<T, E>(_ signal: Signal<T, E>, once: Bool = false, emit: @escaping (Value) -> Void,
                       complete: @escaping () -> Void, project: @escaping (T) -> Value) -> () -> Void {
        let values = once ? signal |> take(1) : signal
        let disposable = (values |> map(project))
            .start(next: emit, error: { _ in complete() }, completed: complete)
        return disposable.dispose
    }

    func lastMessages(_ peer: PeerId, count: Int) -> Signal<[MessageHistoryEntry], NoError> {
        engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            .peer(peerId: peer, threadId: nil),
            index: .upperBound,
            anchorIndex: .upperBound,
            count: count,
            fixedCombinedReadStates: nil,
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in
            Array(appReadEntries(view).suffix(count).reversed())
        }
    }

    func recentTextMessages(count: Int, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        guard let tracker = engine.account.viewTracker else { return .single(.list([])) }
        let predicate = visibleChatPredicate(chatListPredicate(for: "all", includeArchive: true), visibility: visibility)
        let list = tracker.tailChatListView(groupId: .root, filterPredicate: predicate, count: 40)
        return list
        |> map { view, _ -> [PeerId] in
            let recent = view.entries.compactMap { entry -> MessageIndex? in
                guard case let .MessageEntry(data) = entry else { return nil }
                let index = data.index.messageIndex
                guard visibility.isVisible(index.id.peerId), project(index.id.peerId) != .null else { return nil }
                return index
            }.sorted(by: >)
            var peers = Set<PeerId>()
            return recent.map(\.id.peerId).filter { peers.insert($0).inserted }.prefix(10).sorted()
        }
        |> distinctUntilChanged
        |> mapToSignal { [weak self] peers in
            guard let self, !peers.isEmpty else { return .single(.list([])) }
            return combineLatest(peers.map { self.lastMessages($0, count: min(count * 2, 200)) })
            |> map { histories in
                let messages = histories.joined().filter { entry in
                    visibility.isVisible(entry.message) && project(entry.message.id) != .null
                        && !entry.message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }.sorted { $0.index > $1.index }
                return projectList(messages.prefix(count), project)
            }
        }
    }

    func unreadMessages(count: Int, cursor: TelegramReadMessageCursor?, folder: EngineChatList.Group?, folderId: Int32?,
                        includeMuted: Bool, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let upperBound = cursor.map(messageIndex)
        return unreadChats(folder: folder, folderId: folderId, includeMuted: includeMuted, visibility: visibility)
        |> mapToSignal { [weak self] chats -> Signal<Value, NoError> in
            guard let self else { return .complete() }
            return self.unreadPage(chats: chats, count: count, upperBound: upperBound, visibility: visibility)
            |> mapToSignal { page, missing -> Signal<Value, NoError> in
                guard !missing.isEmpty else { return .single(page) }
                let fills = missing.map { self.historyHoleFill(peerId: $0, count: count + 1) }
                let refreshed = combineLatest(fills)
                |> mapToSignal { _ in
                    self.unreadPage(chats: chats, count: count, upperBound: upperBound, visibility: visibility)
                }
                |> map { page, _ in page }
                return .single(page) |> then(refreshed)
            }
        }
        |> distinctUntilChanged
    }

    private func historyHoleFill(peerId: PeerId, count: Int) -> Signal<Int, NoError> {
        engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: nil),
            index: .upperBound,
            anchorIndex: .upperBound,
            count: min(200, count),
            fixedCombinedReadStates: nil,
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in view.entries.count }
        |> distinctUntilChanged
    }

    private func unreadChats(folder: EngineChatList.Group?, folderId: Int32?, includeMuted: Bool,
                             visibility: HiddenChatsVisibility) -> Signal<[LoomUnreadChat], NoError> {
        let tracker: AccountViewTracker = engine.account.viewTracker
        let views: Signal<ChatListView, NoError>
        if let folderId {
            views = engine.peers.updatedChatListFilters()
            |> map { filters -> ChatListFilterData? in
                for item in filters {
                    if case let .filter(id, _, _, data) = item, id == folderId { return data }
                }
                return nil
            }
            |> mapToSignal { data -> Signal<ChatListView, NoError> in
                guard let data else { return .complete() }
                let predicate = unreadOnlyPredicate(folderPredicate(data), includeMuted: includeMuted)
                return tracker.tailChatListView(groupId: .root, filterPredicate: visibleChatPredicate(predicate, visibility: visibility), count: 200)
                |> map { view, _ in view }
            }
        } else {
            let base = chatListPredicate(for: "unread", includeArchive: folder == nil)
            let predicate = unreadOnlyPredicate(base, includeMuted: includeMuted)
            let groupId: PeerGroupId = folder?._asGroup() ?? .root
            views = tracker.tailChatListView(groupId: groupId, filterPredicate: visibleChatPredicate(predicate, visibility: visibility), count: 200)
            |> map { view, _ in view }
        }
        return views
        |> map { view -> [LoomUnreadChat] in
            var seen = Set<PeerId>()
            var chats: [LoomUnreadChat] = []
            for entry in view.entries {
                guard case let .MessageEntry(data) = entry, let readState = data.readState else { continue }
                let peerId = data.index.messageIndex.id.peerId
                guard peerId.namespace != Namespaces.Peer.SecretChat, visibility.isVisible(peerId), readState.state.count > 0 else { continue }
                if !includeMuted && data.isRemovedFromTotalUnreadCount { continue }
                guard seen.insert(peerId).inserted else { continue }
                let isForum = (data.renderedPeer.peer as? TelegramChannel)?.flags.contains(.isForum) ?? false
                chats.append(LoomUnreadChat(peerId: peerId, topIndex: data.index.messageIndex, unreadCount: readState.state.count, isForum: isForum))
            }
            return chats.sorted { $0.topIndex > $1.topIndex }
        }
        |> distinctUntilChanged
    }

    private func unreadPage(chats: [LoomUnreadChat], count: Int, upperBound: MessageIndex?,
                            visibility: HiddenChatsVisibility) -> Signal<(Value, [PeerId]), NoError> {
        engine.account.postbox.transaction { transaction -> (Value, [PeerId]) in
            let limit = count + 1
            var collected: [Message] = []
            var missing: [PeerId] = []
            for chat in chats {
                var top = chat.topIndex
                if let upperBound, upperBound < top { top = upperBound }
                if collected.count >= limit && top < collected[limit - 1].index { continue }
                let scan = scanUnreadIncoming(transaction, chat: chat, upperBound: upperBound, limit: limit, visibility: visibility)
                let expected = min(limit, Int(chat.unreadCount))
                if upperBound == nil && !scan.reachedReadMarker && scan.messages.count < expected && missing.count < 5 {
                    missing.append(chat.peerId)
                }
                collected.append(contentsOf: scan.messages)
                collected.sort { $0.index > $1.index }
                if collected.count > limit {
                    collected.removeLast(collected.count - limit)
                }
            }
            let page = Array(collected.prefix(count))
            let hasMore = collected.count > count
            let nextCursor: String? = hasMore ? page.last.flatMap { makeMessageCursor($0) }?.string : nil
            var items: [Value] = []
            for message in page {
                let record: Value = project(message)
                if record != .null { items.append(record) }
            }
            let value = TelegramReadRecords.page(items: .list(items), hasEarlier: hasMore, hasLater: upperBound != nil, nextCursor: nextCursor)
            return (value, missing)
        }
    }

    func historyMessages(peerId: PeerId, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        historyPage(location: .peer(peerId: peerId, threadId: nil), tag: nil, count: count, cursor: cursor)
    }

    func contactsPage(count: Int, cursor: String?, withPresence: Bool) -> Signal<Value, NoError> {
        let offset = Int(TelegramReadOffsetCursor.offset(cursor) ?? 0)
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: withPresence))
        |> map { list -> Value in
            let sorted = list.peers.sorted { $0.id.toInt64() < $1.id.toInt64() }
            let start = min(offset, sorted.count)
            let slice = sorted.dropFirst(start).prefix(count)
            let end = start + slice.count
            var items: [Value] = []
            for peer in slice {
                let peerValue = project(peer)
                guard peerValue != .null else { continue }
                var presence: Value = .null
                if withPresence, let value = list.presences[peer.id] {
                    presence = projectPresence(value)
                }
                items.append(.record(["peer": peerValue, "presence": presence]))
            }
            let hasMore = end < sorted.count
            let nextCursor: String? = hasMore ? TelegramReadOffsetCursor.token(end) : nil
            return TelegramReadRecords.page(items: .list(items), hasEarlier: hasMore, hasLater: start > 0, nextCursor: nextCursor)
        }
        |> distinctUntilChanged
    }

    func liveCurrentGroupCall(_ peer: PeerId) -> Signal<EngineGroupCallDescription?, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.GroupCallDescription(id: peer))
    }

    func isOrderedMediaSaved(_ id: MediaId, listId: Int32) -> Signal<Bool, NoError> {
        let key: PostboxViewKey = .orderedItemList(id: listId)
        return engine.account.postbox.combinedView(keys: [key])
        |> map { views in
            guard let view = views.views[key] as? OrderedItemListView else { return false }
            return view.items.contains { RecentMediaItemId($0.id).mediaId == id }
        }
        |> distinctUntilChanged
    }

    func liveRecentInlineBots() -> Signal<Value, NoError> {
        let key: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudRecentInlineBots)
        let postbox = engine.account.postbox
        return postbox.combinedView(keys: [key])
        |> mapToSignal { views -> Signal<Value, NoError> in
            let entries = (views.views[key] as? OrderedItemListView)?.items ?? []
            return postbox.transaction { transaction -> Value in
                var rows: [Value] = []
                for entry in entries.prefix(200) {
                    let peerId = RecentPeerItemId(entry.id).peerId
                    guard let rawPeer = transaction.getPeer(peerId) else { continue }
                    let peer = project(EnginePeer(rawPeer))
                    guard peer != .null else { continue }
                    let rating = entry.contents.get(RecentPeerItem.self)?.rating ?? 0
                    rows.append(.record(["peer": peer, "rating": project(rating)]))
                }
                return .list(rows)
            }
        }
    }

    func liveSearchInstalledPacks(query: String, namespace: ItemCollectionId.Namespace) -> Signal<Value, NoError> {
        let key: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return engine.account.postbox.combinedView(keys: [key])
        |> map { views in
            guard let view = views.views[key] as? ItemCollectionInfosView else {
                return .record(["packs": .list([]), "items": .list([])])
            }
            let matching = view.entriesByNamespace[namespace]?.compactMap { entry -> Value? in
                guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                if !needle.isEmpty && !info.title.lowercased().contains(needle) && !info.shortName.lowercased().contains(needle) {
                    return nil
                }
                return .record(["pack": project(info), "installed": .bool(true), "preview": .null])
            } ?? []
            return .record(["packs": .list(Array(matching.prefix(200))), "items": .list([])])
        }
    }

    func liveUnreadPeerIds(group: EngineChatList.Group) -> Signal<[PeerId], NoError> {
        let predicate = chatListPredicate(for: "unread", includeArchive: false)
        return engine.account.viewTracker.tailChatListView(groupId: group._asGroup(), filterPredicate: predicate, count: 200)
        |> map { view, _ in
            view.entries.reversed().compactMap { entry -> PeerId? in
                if case let .MessageEntry(data) = entry { return data.index.messageIndex.id.peerId }
                return nil
            }
        }
        |> distinctUntilChanged
    }

    func liveLocalChannelIds() -> Signal<[PeerId], NoError> {
        let predicate = chatListPredicate(for: "channels", includeArchive: false)
        let root = engine.account.viewTracker.tailChatListView(groupId: .root, filterPredicate: predicate, count: 200)
        let archive = engine.account.viewTracker.tailChatListView(groupId: Namespaces.PeerGroup.archive, filterPredicate: predicate, count: 200)
        return combineLatest(root, archive)
        |> map { rootPair, archivePair in
            var seen = Set<PeerId>()
            var ids: [PeerId] = []
            let rootEntries: [ChatListEntry] = rootPair.0.entries.reversed()
            let archiveEntries: [ChatListEntry] = archivePair.0.entries.reversed()
            for entry in rootEntries + archiveEntries {
                if case let .MessageEntry(data) = entry, seen.insert(data.index.messageIndex.id.peerId).inserted {
                    ids.append(data.index.messageIndex.id.peerId)
                }
            }
            return ids
        }
        |> distinctUntilChanged
    }

    func livePinnedTopics(_ peer: PeerId) -> Signal<[Int64], NoError> {
        let key: PostboxViewKey = .messageHistoryThreadIndex(id: peer, summaryComponents: ChatListEntrySummaryComponents())
        let postbox = engine.account.postbox
        return postbox.combinedView(keys: [key])
        |> mapToSignal { _ in
            postbox.transaction { $0.getPeerPinnedThreads(peerId: peer) }
        }
        |> distinctUntilChanged
    }

    func liveIsHiddenByCollapsedCommunity(_ peer: PeerId) -> Signal<Bool, NoError> {
        let key: PostboxViewKey = .basicPeer(peer)
        return combineLatest(engine.peers.updatedCommunitiesState(), engine.account.postbox.combinedView(keys: [key]))
        |> mapToSignal { [engine] _, _ in
            engine.peers.isHiddenByCollapsedCommunity(peerId: peer)
        }
        |> distinctUntilChanged
    }

    func liveCommunities() -> Signal<[EnginePeer], NoError> {
        let postbox = engine.account.postbox
        return engine.peers.updatedCommunitiesState()
        |> mapToSignal { state in
            postbox.transaction { transaction in
                (state.communityIds ?? []).compactMap { transaction.getPeer($0).map(EnginePeer.init) }
            }
        }
    }

    func liveChatList(group: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?, count: Int,
                      cursor: TelegramReadChatCursor?, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let groupId = group._asGroup()
        let visiblePredicate = visibleChatPredicate(filterPredicate, visibility: visibility)
        let signal: Signal<(ChatListView, ViewUpdateType), NoError>
        if let cursor {
            let anchor = chatListIndex(cursor)
            signal = engine.account.viewTracker.aroundChatListView(groupId: groupId, filterPredicate: visiblePredicate, index: anchor, count: count + 1)
        } else {
            signal = engine.account.viewTracker.tailChatListView(groupId: groupId, filterPredicate: visiblePredicate, count: count)
        }
        return signal
        |> map { view, _ in
            let anchor = cursor.map(chatListIndex)
            let raw = view.entries.reversed().compactMap { entry -> ChatListEntry.MessageEntryData? in
                guard case let .MessageEntry(data) = entry,
                      visibility.isVisible(data.index.messageIndex.id.peerId) else { return nil }
                if let anchor, data.index >= anchor { return nil }
                return data
            }
            let page = Array(raw.prefix(count))
            let items = page.compactMap(projectChatListEntry)
            let nextCursor = view.earlierIndex != nil ? page.last.flatMap(makeChatCursor)?.string : nil
            return .record([
                "items": .list(items),
                "hasEarlier": .bool(view.earlierIndex != nil),
                "hasLater": .bool(view.laterIndex != nil),
                "isLoading": .bool(false),
                "nextCursor": nextCursor.map(Value.string) ?? .null,
            ])
        }
    }

    func filteredChatList(filter: String, folderId: Int32?, count: Int, cursor: TelegramReadChatCursor?,
                          visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        if filter == "folder" {
            guard let folderId else {
                return .single(.record(["items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false), "isLoading": .bool(false), "nextCursor": .null]))
            }
            return engine.peers.updatedChatListFilters()
            |> mapToSignal { [self] filters -> Signal<Value, NoError> in
                for item in filters {
                    if case let .filter(id, _, _, data) = item, id == folderId {
                        let predicate = folderPredicate(data)
                        return self.liveChatList(group: .root, filterPredicate: predicate, count: count, cursor: cursor, visibility: visibility)
                    }
                }
                return .single(.record(["items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false), "isLoading": .bool(false), "nextCursor": .null]))
            }
        }
        if filter == "archived" {
            return liveChatList(group: .archive, filterPredicate: nil, count: count, cursor: cursor, visibility: visibility)
        }
        if filter == "all" {
            return liveChatList(group: .root, filterPredicate: nil, count: count, cursor: cursor, visibility: visibility)
        }
        let predicate = chatListPredicate(for: filter, includeArchive: false)
        return liveChatList(group: .root, filterPredicate: predicate, count: count, cursor: cursor, visibility: visibility)
    }

    func unreadSummary() -> Signal<Value, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TotalReadCounters())
        |> map { counters in
            let allTags = PeerSummaryCounterTags(rawValue: Int32.max)
            let filteredMessages = counters.count(for: .filtered, in: .messages, with: allTags)
            let filteredChats = counters.count(for: .filtered, in: .chats, with: allTags)
            let rawMessages = counters.count(for: .raw, in: .messages, with: allTags)
            let rawChats = counters.count(for: .raw, in: .chats, with: allTags)
            return .record([
                "unreadMessages": project(filteredMessages),
                "unreadChats": project(filteredChats),
                "totalUnreadMessages": project(rawMessages),
                "totalUnreadChats": project(rawChats),
            ])
        }
    }

    func peerUnread(_ peer: PeerId) -> Signal<Value, NoError> {
        let counters = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peer))
        let unseen = unseenCounters(peer)
        return combineLatest(counters, unseen)
        |> map { read, stats in
            var dict: [String: Value] = [
                "peerId": project(peer),
                "unreadCount": project(read.count),
                "isMarkedUnread": .bool(read.markedUnread),
                "isUnread": .bool(read.isUnread),
                "isMuted": .bool(read.isMuted),
            ]
            if case let .record(extra) = stats {
                for (k, v) in extra { dict[k] = v }
            }
            return .record(dict)
        }
    }

    func pinnedChatIds(group: EngineChatList.Group) -> Signal<Value, NoError> {
        let groupId = group._asGroup()
        let postbox = engine.account.postbox
        return engine.account.viewTracker.tailChatListView(groupId: groupId, count: 1)
        |> mapToSignal { _ in
            postbox.transaction { transaction -> [PeerId] in
                transaction.getPinnedItemIds(groupId: groupId).compactMap { item in
                    if case let .peer(peerId) = item { return peerId }
                    return nil
                }
            }
        }
        |> distinctUntilChanged
        |> map { projectList($0, project) }
    }

    func messagesInRange(peerId: PeerId, from: Int32, to: Int32, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        guard from <= to else {
            return .single(.record([
                "items": .list([]), "from": project(from), "to": project(to),
                "hasEarlier": .bool(false), "hasLater": .bool(false), "nextCursor": .null,
            ]))
        }
        let anchorIndex: MessageHistoryAnchorIndex
        let upperCutoff: MessageIndex?
        if let cursor {
            let idx = messageIndex(cursor)
            anchorIndex = .message(idx)
            upperCutoff = idx
        } else {
            let idx = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max), timestamp: to)
            anchorIndex = .message(idx)
            upperCutoff = nil
        }
        return engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: nil),
            index: anchorIndex,
            anchorIndex: anchorIndex,
            count: min(200, max(count * 2, 40)),
            fixedCombinedReadStates: nil,
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in
            let filtered = appReadEntries(view).reversed().filter { entry in
                let ts = entry.message.timestamp
                guard ts >= from && ts <= to else { return false }
                if let upperCutoff, entry.index >= upperCutoff { return false }
                return true
            }
            let page = Array(filtered.prefix(count))
            let hasEarlierInView = filtered.count > count || (view.earlierId != nil && (page.last.map { $0.message.timestamp >= from } ?? true))
            let nextCursor = hasEarlierInView ? page.last.flatMap(makeMessageCursor)?.string : nil
            return .record([
                "items": .list(page.compactMap(project)),
                "from": project(from),
                "to": project(to),
                "hasEarlier": .bool(hasEarlierInView),
                "hasLater": .bool(view.laterId != nil),
                "nextCursor": nextCursor.map(Value.string) ?? .null,
            ])
        }
    }

    func messagesForDay(peerId: PeerId, date: TelegramReadDayDate, tzOffset: Int32, count: Int,
                        cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        guard let range = date.timestampRange(tzOffset: tzOffset) else {
            return .single(.null)
        }
        return messagesInRange(peerId: peerId, from: range.from, to: range.to, count: count, cursor: cursor)
        |> map { value in
            guard case var .record(fields) = value else { return value }
            fields["date"] = .string(date.string)
            return .record(fields)
        }
    }

    func messagesAround(peerId: PeerId, messageId: MessageId, count: Int) -> Signal<Value, NoError> {
        let postbox = engine.account.postbox
        return postbox.transaction { transaction -> MessageIndex in
            if let existing = transaction.getMessage(messageId) {
                return existing.index
            }
            return MessageIndex(id: messageId, timestamp: 0)
        }
        |> mapToSignal { [engine] index in
            engine.account.viewTracker.aroundMessageHistoryViewForLocation(
                .peer(peerId: peerId, threadId: nil),
                index: .message(index),
                anchorIndex: .message(index),
                count: count,
                fixedCombinedReadStates: nil,
                tag: nil,
                appendMessagesFromTheSameGroup: false,
                orderStatistics: []
            )
            |> map { view, _, _ in
                let ordered = Array(appReadEntries(view).suffix(count).reversed())
                let earlierCursor = view.earlierId != nil ? ordered.last.flatMap(makeMessageCursor)?.string : nil
                let laterCursor = view.laterId != nil ? ordered.first.flatMap(makeMessageCursor)?.string : nil
                return .record([
                    "anchorId": project(messageId),
                    "items": .list(ordered.compactMap(project)),
                    "hasEarlier": .bool(view.earlierId != nil),
                    "hasLater": .bool(view.laterId != nil),
                    "earlierCursor": earlierCursor.map(Value.string) ?? .null,
                    "laterCursor": laterCursor.map(Value.string) ?? .null,
                ])
            }
        }
    }

    func taggedMessages(peerId: PeerId, tag: MessageTags, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        historyPage(location: .peer(peerId: peerId, threadId: nil), tag: .tag(tag), count: count, cursor: cursor)
    }

    func threadMessages(peerId: PeerId, threadId: Int64, count: Int, cursor: TelegramReadMessageCursor?,
                        visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        visibleThreadRead(peerId: peerId, threadId: threadId, visibility: visibility) {
            self.historyPage(location: .peer(peerId: peerId, threadId: threadId), tag: nil, count: count, cursor: cursor)
        }
    }

    func threadInfo(peerId: PeerId, threadId: Int64, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        visibleThreadRead(peerId: peerId, threadId: threadId, visibility: visibility) {
            self.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: peerId, threadId: threadId))
            |> map { projectOptional($0, projectThreadData) }
        }
    }

    private func visibleThreadRead(peerId: PeerId, threadId: Int64, visibility: HiddenChatsVisibility,
                                   read: @escaping () -> Signal<Value, NoError>) -> Signal<Value, NoError> {
        guard !visibility.isVisible(PeerId(threadId)) else { return read() }
        if peerId == engine.account.peerId {
            return .single(.null) |> then(.never())
        }
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> map { $0?._asPeer().isMonoForum == false }
        |> distinctUntilChanged
        |> mapToSignal { allowed in allowed ? read() : .single(.null) }
    }

    func mediaMessages(peerId: PeerId, filter: String, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        let tag = messageTag(filter) ?? .photoOrVideo
        return historyPage(location: .peer(peerId: peerId, threadId: nil), tag: .tag(tag), count: count, cursor: cursor)
        |> map { value in
            guard case var .record(fields) = value else { return value }
            fields["filter"] = .string(filter)
            return .record(fields)
        }
    }

    func savedMessagesFiltered(tag: String?, count: Int, cursor: TelegramReadMessageCursor?, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let inputTag: HistoryViewInputTag?
        if let tag {
            guard let reaction = parseReactionKey(tag) else { return .single(.null) }
            inputTag = .customTag(ReactionsMessageAttribute.messageTag(reaction: reaction), nil)
        } else {
            inputTag = nil
        }
        return historyPage(location: .peer(peerId: engine.account.peerId, threadId: nil), tag: inputTag, count: count, cursor: cursor) { message in
            guard !visibility.hiddenPeerIds.isEmpty else { return true }
            if let threadId = message.threadId, !visibility.isVisible(PeerId(threadId)) { return false }
            if let source = message.forwardInfo?.sourceMessageId, !visibility.isVisible(source.peerId) { return false }
            if let source = message.forwardInfo?.source, !visibility.isVisible(source.id) { return false }
            return !message.attributes.contains { attribute in
                guard let source = attribute as? SourceReferenceMessageAttribute else { return false }
                return !visibility.isVisible(source.messageId.peerId)
            }
        }
    }

    private func historyPage(location: ChatLocationInput, tag: HistoryViewInputTag?, count: Int,
                             cursor: TelegramReadMessageCursor?, isVisible: @escaping (Message) -> Bool = { _ in true }) -> Signal<Value, NoError> {
        let anchorIndex: MessageHistoryAnchorIndex
        let cutoff: MessageIndex?
        if let cursor {
            let idx = messageIndex(cursor)
            anchorIndex = .message(idx)
            cutoff = idx
        } else {
            anchorIndex = .upperBound
            cutoff = nil
        }
        return engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            location,
            index: anchorIndex,
            anchorIndex: anchorIndex,
            count: cursor == nil ? count : min(200, count + 2),
            fixedCombinedReadStates: nil,
            tag: tag,
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in
            let entries = appReadEntries(view).reversed().filter { entry in
                guard isVisible(entry.message) else { return false }
                if let cutoff { return entry.index < cutoff }
                return true
            }
            let page = Array(entries.prefix(count))
            let hasEarlier = entries.count > count || view.earlierId != nil
            let nextCursor = hasEarlier ? page.last.flatMap(makeMessageCursor)?.string : nil
            return TelegramReadRecords.page(
                items: .list(page.compactMap(project)),
                hasEarlier: hasEarlier,
                hasLater: view.laterId != nil,
                nextCursor: nextCursor
            )
        }
    }

    func mediaCounts(_ peerId: PeerId) -> Signal<Value, NoError> {
        let categories: [(String, MessageTags)] = [
            ("media", .photoOrVideo),
            ("photos", .photo),
            ("videos", .video),
            ("files", .file),
            ("music", .music),
            ("links", .webPage),
            ("voice", .voice),
            ("roundVideos", .roundVideo),
            ("voiceOrVideo", .voiceOrInstantVideo),
            ("gifs", .gif),
            ("polls", .polls),
            ("pinned", .pinned),
        ]
        let keys = categories.map {
            PostboxViewKey.historyTagSummaryView(tag: $0.1, peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, customTag: nil)
        }
        return engine.account.postbox.combinedView(keys: keys)
        |> map { views in
            var dict: [String: Value] = [:]
            for (index, item) in categories.enumerated() {
                let count = (views.views[keys[index]] as? MessageHistoryTagSummaryView)?.count
                dict[item.0] = count.map { .int(Int($0)) } ?? .null
            }
            return .record(dict)
        }
    }

    func unseenCounters(_ peerId: PeerId) -> Signal<Value, NoError> {
        let mentionKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
        let reactionKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: .reaction)
        let pollKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: .pollVote)
        let key: PostboxViewKey = .messageCounterStats(keys: [mentionKey, reactionKey, pollKey])
        return engine.account.postbox.combinedView(keys: [key])
        |> map { views in
            let stats = (views.views[key] as? MessageCounterStatsView)?.stats ?? [:]
            let mention = stats[mentionKey]
            let reaction = stats[reactionKey]
            let poll = stats[pollKey]
            return TelegramReadRecords.unseenCounters(
                unreadMentions: Int(mention?.count ?? 0),
                unreadReactions: Int(reaction?.count ?? 0),
                unreadPollVotes: Int(poll?.count ?? 0),
                firstMentionId: mention?.lowest.map { project(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null,
                firstReactionId: reaction?.lowest.map { project(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null,
                firstPollVoteId: poll?.lowest.map { project(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null
            )
        }
    }

    func unseenCounterMessages(peerId: PeerId, kind: MessageCounterKind, count: Int,
                               cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        let counterKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
        let viewKey: PostboxViewKey = .messageCounterStats(keys: [counterKey])
        let postbox = engine.account.postbox
        return postbox.combinedView(keys: [viewKey])
        |> mapToSignal { _ in
            postbox.transaction { transaction -> Value in
                let startId: MessageId.Id = cursor.map { $0.messageId.id + 1 } ?? 1
                let ids = transaction.getMessageCounterMembers(counterKey, from: startId, limit: count + 1)
                let hasMore = ids.count > count
                let pageIds = Array(ids.prefix(count))
                let messages = pageIds.compactMap { id in
                    transaction.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id))
                }
                let nextCursor = hasMore ? messages.last.flatMap { msg in
                    TelegramReadMessageID("message:\(msg.id.peerId.namespace._internalGetInt32Value()):\(msg.id.peerId.id._internalGetInt64Value()):\(msg.id.namespace):\(msg.id.id)").map {
                        TelegramReadMessageCursor(messageId: $0, timestamp: msg.timestamp).string
                    }
                } : nil
                return TelegramReadRecords.page(
                    items: .list(messages.compactMap { project(EngineMessage($0)) }),
                    hasEarlier: hasMore,
                    hasLater: false,
                    nextCursor: nextCursor
                )
            }
        }
    }

    func messageByLink(_ link: TelegramReadMessageLink, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let resolvePeer: Signal<EnginePeer?, NoError>
        switch link.target {
        case let .channelId(channelId):
            let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
            resolvePeer = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        case let .username(username):
            resolvePeer = engine.peers.resolvePeerByName(name: username, referrer: nil)
            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                if case let .result(peer) = result { return .single(peer) }
                return .complete()
            }
            |> take(1)
        }
        return resolvePeer
        |> mapToSignal { [engine] peer -> Signal<Value, NoError> in
            guard let peer, visibility.isVisible(peer.id) else { return .single(.null) }
            let targetId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: link.messageId)
            let loadSignal = engine.messages.getMessagesLoadIfNecessary([targetId], strategy: .cloud(skipLocal: false))
            |> `catch` { _ -> Signal<GetMessagesResult, NoError> in
                .single(.result([]))
            }
            let mapped: Signal<Value, NoError> = loadSignal
            |> mapToSignal { result -> Signal<Value, NoError> in
                guard case let .result(messages) = result else { return .complete() }
                let messageValue: Value = messages.first.map { project($0) } ?? .null
                let threadValue: Value = link.threadId.map { .int(Int($0)) } ?? .null
                return .single(.record([
                    "peer": project(peer),
                    "message": messageValue,
                    "threadId": threadValue,
                ]))
            }
            return mapped |> take(1)
        }
    }

    func translationAvailability(peerId: PeerId?) -> Signal<Value, NoError> {
        let appConfig = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App())
        if let peerId {
            let view = engine.account.viewTracker.peerView(peerId)
            return combineLatest(appConfig, view)
            |> map { config, peerView in
                projectTranslationAvailability(config: config, peerView: peerView)
            }
        }
        return appConfig |> map { config in
            projectTranslationAvailability(config: config, peerView: nil)
        }
    }

    func messageSummary(_ messageId: MessageId) -> Signal<Value, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
        |> map { message in
            guard let message else { return .null }
            return projectMessageSummary(message)
        }
    }

    func legacySearchMessages(location: SearchMessagesLocation, query: String, count: Int32,
                              visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let results = engine.messages.searchMessages(location: location, query: query, state: nil, centerId: nil, limit: count)
        |> map { project($0.0) }
        guard case let .peer(peerId, _, _, _, _, _, _) = location else { return results }
        return searchWithVisibleTotal(results, peerId: peerId, visibility: visibility)
    }

    private func searchWithVisibleTotal(_ results: Signal<Value, NoError>, peerId: PeerId?,
                                        visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        guard let peerId, !visibility.hiddenPeerIds.isEmpty else { return results }
        let showTotal = engine.account.postbox.transaction { transaction -> Bool in
            let data = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData
            guard let migratedPeer = data?.migrationReference?.maxMessageId.peerId else { return true }
            return visibility.isVisible(migratedPeer)
        }
        return combineLatest(results, showTotal)
        |> map { value, showTotal in
            guard !showTotal, case var .record(fields) = value else { return value }
            fields["totalCount"] = .null
            return .record(fields)
        }
    }

    func searchMessagesFiltered(
        query: String, filter: String, peerId: PeerId?, fromPeerId: PeerId?,
        minDate: Int32?, maxDate: Int32?, scope: String, folderId: Int32?,
        count: Int32, cursor: String?, visibility: HiddenChatsVisibility
    ) -> Signal<Value, NoError> {
        let tags = messageTag(filter)
        let location: SearchMessagesLocation
        if let peerId {
            location = .peer(peerId: peerId, fromId: fromPeerId, tags: tags, reactions: nil, threadId: nil, minDate: minDate, maxDate: maxDate)
        } else {
            location = .general(scope: searchMessagesScope(scope), groupId: nil, tags: tags, minDate: minDate, maxDate: maxDate, folderId: folderId, communityId: nil)
        }
        let key = SearchCursorKey.messages(location: location, query: query)
        let state = searchCursors.state(for: cursor, key: key)
        let results = engine.messages.searchMessages(location: location, query: query, state: state, centerId: nil, limit: count)
        |> map { [searchCursors] result, nextState -> Value in
            let token = result.completed ? nil : searchCursors.store(nextState, key: key)
            return .record([
                "messages": projectList(result.messages, project),
                "totalCount": project(result.totalCount),
                "isComplete": .bool(result.completed),
                "nextCursor": token.map(Value.string) ?? .null,
            ])
        }
        return searchWithVisibleTotal(results, peerId: peerId, visibility: visibility)
    }

    func searchHashtagPaginated(hashtag: String, peerId: PeerId?, count: Int32, cursor: String?,
                                visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let cleaned = hashtag.hasPrefix("#") ? String(hashtag.dropFirst()) : hashtag
        if let peerId {
            return searchMessagesFiltered(
                query: "#" + cleaned, filter: "all", peerId: peerId, fromPeerId: nil,
                minDate: nil, maxDate: nil, scope: "everywhere", folderId: nil, count: count, cursor: cursor, visibility: visibility
            )
        }
        let key = SearchCursorKey.hashtag(cleaned)
        let state = searchCursors.state(for: cursor, key: key)
        return engine.messages.searchHashtagPosts(hashtag: cleaned, state: state, limit: count)
        |> map { [searchCursors] result, nextState in
            let token = result.completed ? nil : searchCursors.store(nextState, key: key)
            return .record([
                "messages": projectList(result.messages, project),
                "totalCount": project(result.totalCount),
                "isComplete": .bool(result.completed),
                "nextCursor": token.map(Value.string) ?? .null,
            ])
        }
    }

    func unseenReplyMessages(peerId: PeerId, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        let selfPeerId = engine.account.peerId
        return historyPage(location: .peer(peerId: peerId, threadId: nil), tag: nil, count: count, cursor: cursor) { message in
            guard message.flags.contains(.Incoming) else { return false }
            for attribute in message.attributes {
                if let reply = attribute as? ReplyMessageAttribute {
                    if let parent = message.associatedMessages[reply.messageId] {
                        return parent.author?.id == selfPeerId || !parent.flags.contains(.Incoming)
                    }
                    return true
                }
            }
            return false
        }
    }

    func searchMessagesCountFiltered(query: String, filter: String, peerId: PeerId?, fromPeerId: PeerId?,
                                     minDate: Int32?, maxDate: Int32?, scope: String, folderId: Int32?) -> Signal<Int?, NoError> {
        let tags = messageTag(filter)
        let location: SearchMessagesLocation
        if let peerId {
            location = .peer(peerId: peerId, fromId: fromPeerId, tags: tags, reactions: nil, threadId: nil, minDate: minDate, maxDate: maxDate)
        } else {
            location = .general(scope: searchMessagesScope(scope), groupId: nil, tags: tags, minDate: minDate, maxDate: maxDate, folderId: folderId, communityId: nil)
        }
        return engine.messages.getSearchMessageCount(location: location, query: query)
    }

    func searchLocalChats(query: String, scope: String) -> Signal<[EngineRenderedPeer], NoError> {
        engine.contacts.searchLocalPeers(query: query, scope: searchMessagesScope(scope), predicate: nil)
    }

    func searchGifsPaginated(query: String, cursor: String?) -> Signal<Value, NoError> {
        engine.stickers.searchGifs(query: query, nextOffset: cursor ?? "")
        |> map { collection in
            guard let collection else {
                return .record(["items": .list([]), "nextCursor": .null])
            }
            return projectGifSearchResults(collection)
        }
    }

    func peerInfo(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.viewTracker.peerView(peerId)
        |> map { view in
            projectPeerInfo(view)
        }
    }

    func commonChats(peerId: PeerId, count: Int) -> Signal<Value, NoError> {
        let context = GroupsInCommonContext(account: engine.account, peerId: peerId)
        return context.state
        |> map { state in
            let isLoading: Bool
            let canLoadMore: Bool
            switch state.dataState {
            case .loading:
                isLoading = true
                canLoadMore = false
            case let .ready(more):
                isLoading = false
                canLoadMore = more
            }
            let peers = state.peers.prefix(count).compactMap { $0.peer.map { project(EnginePeer($0)) } }.filter { $0 != .null }
            return .record([
                "peers": .list(peers),
                "count": state.count.map(Value.int) ?? .null,
                "isLoading": .bool(isLoading),
                "canLoadMore": .bool(canLoadMore),
            ])
        }
    }

    func peerMembers(peerId: PeerId, filter: String, query: String?, offset: Int32, count: Int32) -> Signal<Value, NoError> {
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            let category = channelMembersCategory(filter: filter, query: query)
            return engine.peers.channelMembers(peerId: peerId, category: category, offset: offset, limit: count, hash: 0)
            |> map { participants in
                guard let participants else {
                    return .record(["items": .list([]), "hasMore": .bool(false), "nextOffset": .null])
                }
                let items = participants.prefix(Int(count)).compactMap(projectChannelMember)
                let hasMore = participants.count >= Int(count)
                return .record([
                    "items": .list(items),
                    "hasMore": .bool(hasMore),
                    "nextOffset": hasMore ? .int(Int(offset) + items.count) : .null,
                ])
            }
        }
        return engine.account.postbox.transaction { transaction -> Value in
            guard let cached = transaction.getPeerCachedData(peerId: peerId) as? CachedGroupData,
                  let participants = cached.participants?.participants else {
                return .record(["items": .list([]), "hasMore": .bool(false), "nextOffset": .null])
            }
            let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            var matched: [Value] = []
            for participant in participants {
                guard let rawPeer = transaction.getPeer(participant.peerId) else { continue }
                let role: String
                let rank: String?
                let joinedAt: Int?
                switch participant {
                case let .creator(_, r):
                    role = "creator"
                    rank = r
                    joinedAt = nil
                case let .admin(_, _, at, r):
                    role = "admin"
                    rank = r
                    joinedAt = Int(at)
                case let .member(_, _, at, r):
                    role = "member"
                    rank = r
                    joinedAt = Int(at)
                }
                if filter == "admins" && role != "creator" && role != "admin" { continue }
                if filter == "bots", let user = rawPeer as? TelegramUser, user.botInfo == nil { continue }
                if filter == "restricted" || filter == "banned" { continue }
                let peerRecord = project(EnginePeer(rawPeer))
                guard peerRecord != .null else { continue }
                if !needle.isEmpty {
                    let title: String
                    if case let .record(fields) = peerRecord {
                        title = (fields["title"]?.asString ?? "").lowercased()
                    } else {
                        title = ""
                    }
                    let username = (EnginePeer(rawPeer).addressName ?? "").lowercased()
                    if !title.contains(needle) && !username.contains(needle) { continue }
                }
                let presence = transaction.getPeerPresence(peerId: participant.peerId).map(projectRawPresence) ?? .null
                matched.append(TelegramReadRecords.member(peer: peerRecord, role: role, rank: rank, joinedAt: joinedAt, presence: presence))
            }
            let start = min(Int(offset), matched.count)
            let end = min(start + Int(count), matched.count)
            let page = Array(matched[start..<end])
            let hasMore = end < matched.count
            return .record([
                "items": .list(page),
                "hasMore": .bool(hasMore),
                "nextOffset": hasMore ? .int(end) : .null,
            ])
        }
    }

    func orderedMediaList(listId: Int32) -> Signal<Value, NoError> {
        let key: PostboxViewKey = .orderedItemList(id: listId)
        return engine.account.postbox.combinedView(keys: [key])
        |> map { views in
            guard let view = views.views[key] as? OrderedItemListView else { return .list([]) }
            let items = view.items.prefix(200).compactMap { entry -> Value? in
                guard let mediaItem = entry.contents.get(RecentMediaItem.self) else { return nil }
                let projected = project(mediaItem.media)
                return projected == .null ? nil : projected
            }
            return .list(items)
        }
    }

    func featuredStickerPacks() -> Signal<Value, NoError> {
        let key: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudFeaturedStickerPacks)
        return engine.account.postbox.combinedView(keys: [key])
        |> map { views in
            guard let view = views.views[key] as? OrderedItemListView else { return .list([]) }
            let items = view.items.prefix(200).compactMap { entry -> Value? in
                guard let item = entry.contents.get(FeaturedStickerPackItem.self) else { return nil }
                return .record([
                    "pack": project(item.info),
                    "items": projectList(item.topItems, project),
                    "unread": .bool(item.unread),
                ])
            }
            return .list(items)
        }
    }

    func peerActiveStories(_ peerId: PeerId) -> Signal<Value, NoError> {
        let itemsKey: PostboxViewKey = .storyItems(peerId: peerId)
        let stateKey: PostboxViewKey = .storiesState(key: .peer(peerId))
        let postbox = engine.account.postbox
        return postbox.combinedView(keys: [itemsKey, stateKey])
        |> mapToSignal { views in
            let entries = (views.views[itemsKey] as? StoryItemsView)?.items ?? []
            let maxReadId = (views.views[stateKey] as? StoryStatesView)?.value?.get(Stories.PeerState.self)?.maxReadId ?? 0
            return postbox.transaction { transaction -> Value in
                let items = entries.prefix(200).compactMap { entry -> Value? in
                    guard case let .item(raw) = entry.value.get(Stories.StoredItem.self), let media = raw.media else { return nil }
                    let engineItem = EngineStoryItem(
                        id: raw.id,
                        timestamp: raw.timestamp,
                        expirationTimestamp: raw.expirationTimestamp,
                        media: EngineMedia(media),
                        alternativeMediaList: raw.alternativeMediaList.map(EngineMedia.init),
                        mediaAreas: raw.mediaAreas,
                        text: raw.text,
                        entities: raw.entities,
                        views: nil,
                        privacy: nil,
                        isPinned: raw.isPinned,
                        isExpired: raw.isExpired,
                        isPublic: raw.isPublic,
                        isPending: false,
                        isCloseFriends: raw.isCloseFriends,
                        isContacts: raw.isContacts,
                        isSelectedContacts: raw.isSelectedContacts,
                        isForwardingDisabled: raw.isForwardingDisabled,
                        isEdited: raw.isEdited,
                        isMy: raw.isMy,
                        myReaction: raw.myReaction,
                        forwardInfo: raw.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, transaction: transaction) },
                        music: raw.music.flatMap(EngineMedia.init),
                        author: raw.authorId.flatMap { transaction.getPeer($0).flatMap(EnginePeer.init) },
                        folderIds: raw.folderIds
                    )
                    return project(engineItem)
                }
                return .record([
                    "peerId": project(peerId),
                    "maxReadId": project(maxReadId),
                    "items": .list(items),
                ])
            }
        }
    }

    func peerStoryList(peerId: PeerId, isArchived: Bool) -> Signal<Value, NoError> {
        let context = PeerStoryListContext(account: engine.account, peerId: peerId, isArchived: isArchived, folderId: nil)
        return context.state
        |> map { state in
            .record([
                "items": projectList(state.items.map(\.storyItem), project),
                "totalCount": project(state.totalCount),
                "isLoading": .bool(state.isLoading),
                "hasMore": .bool(state.loadMoreToken != nil),
            ])
        }
    }

    func starsBalance() -> Signal<Value, NoError> {
        let context = engine.payments.peerStarsContext()
        return context.state
        |> map { state in
            guard let state else {
                return TelegramReadRecords.starsBalance(amount: "0", nanos: 0, isPending: false, isLoading: true)
            }
            return TelegramReadRecords.starsBalance(
                amount: String(state.balance.value),
                nanos: Int(state.balance.nanos),
                isPending: state.flags.contains(.isPendingBalance),
                isLoading: state.isLoading
            )
        }
    }

    func starsTransactions(direction: String, cursor: String?, count: Int, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let starsContext = engine.payments.peerStarsContext()
        let mode: StarsTransactionsContext.Mode
        switch direction {
        case "incoming": mode = .incoming
        case "outgoing": mode = .outgoing
        default: mode = .all
        }
        let txContext = engine.payments.peerStarsTransactionsContext(subject: .starsContext(starsContext), mode: mode)
        let offset = cursor.flatMap { $0.hasPrefix("stx:") ? Int($0.dropFirst(4)) : nil } ?? 0
        return txContext.state
        |> filter { !$0.isLoading || !$0.transactions.isEmpty }
        |> take(1)
        |> map { state in
            let visible = state.transactions.filter { tx in
                if case let .peer(peer) = tx.peer {
                    return visibility.isVisible(peer.id)
                }
                return true
            }
            let start = min(offset, visible.count)
            let end = min(start + count, visible.count)
            let page = start < end ? visible[start..<end].map(projectStarsTransaction) : []
            let hasMore = end < visible.count || state.canLoadMore
            return .record([
                "items": .list(page),
                "nextCursor": hasMore ? .string("stx:\(end)") : .null,
                "hasMore": .bool(hasMore),
            ])
        }
    }

    func peerProfileGifts(peerId: PeerId, filter: String, sort: String, count: Int32) -> Signal<Value, NoError> {
        let filters = profileGiftFilter(filter)
        let sorting: ProfileGiftsContext.Sorting = sort == "value" ? .value : .date
        let context = ProfileGiftsContext(account: engine.account, peerId: peerId, collectionId: nil, sorting: sorting, filter: filters, limit: count)
        return context.state
        |> map { state in
            let isLoading: Bool
            let hasMore: Bool
            switch state.dataState {
            case .loading:
                isLoading = true
                hasMore = false
            case let .ready(canLoadMore, _):
                isLoading = false
                hasMore = canLoadMore
            }
            let items = state.filteredGifts.prefix(Int(count)).map(projectProfileGift)
            return .record([
                "items": .list(items),
                "count": state.count.map { .int(Int($0)) } ?? .null,
                "isLoading": .bool(isLoading),
                "hasMore": .bool(hasMore),
            ])
        }
    }

    func peerGiftCount(_ peerId: PeerId) -> Signal<Int?, NoError> {
        engine.account.viewTracker.peerView(peerId)
        |> map { view in
            if let userData = view.cachedData as? CachedUserData {
                return userData.starGiftsCount.map(Int.init)
            }
            if let channelData = view.cachedData as? CachedChannelData {
                return channelData.starGiftsCount.map(Int.init)
            }
            return nil
        }
        |> distinctUntilChanged
    }

    func callHistory(scope: String, count: Int, cursor: TelegramReadMessageCursor?, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let engineScope: EngineCallList.Scope = scope == "missed" ? .missed : .all
        let anchor = cursor.map(messageIndex) ?? MessageIndex.absoluteUpperBound()
        return engine.messages.callList(scope: engineScope, index: anchor, itemCount: count)
        |> map { list in
            let calls = list.items.compactMap { item -> (EngineMessage, [EngineMessage])? in
                guard case let .message(message, group) = item, visibility.isVisible(message) else { return nil }
                return (message, group.filter(visibility.isVisible))
            }
            let page = calls.prefix(count)
            let items = page.compactMap { projectCallItem(message: $0.0, group: $0.1) }
            let lastMessage = page.last?.0
            let nextCursor = list.hasEarlier ? lastMessage.flatMap { msg in
                TelegramReadMessageID("message:\(msg.id.peerId.namespace._internalGetInt32Value()):\(msg.id.peerId.id._internalGetInt64Value()):\(msg.id.namespace):\(msg.id.id)").map {
                    TelegramReadMessageCursor(messageId: $0, timestamp: msg.timestamp).string
                }
            } : nil
            return TelegramReadRecords.page(
                items: .list(items),
                hasEarlier: list.hasEarlier,
                hasLater: list.hasLater,
                nextCursor: nextCursor
            )
        }
    }

    func canViewStats(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.viewTracker.peerView(peerId)
        |> map { view in
            let peer = view.peers[peerId]
            let channel = peer as? TelegramChannel
            let cached = view.cachedData as? CachedChannelData
            let canView = cached?.flags.contains(.canViewStats) ?? false
            let isCreator = channel?.flags.contains(.isCreator) ?? false
            let isAdmin = isCreator || channel?.adminRights != nil
            let isBroadcast: Bool
            if case .broadcast = channel?.info { isBroadcast = true } else { isBroadcast = false }
            let isGroup: Bool
            if case .group = channel?.info { isGroup = true } else { isGroup = false }
            return .record([
                "peerId": project(peerId),
                "canViewStats": .bool(canView),
                "isChannel": .bool(isBroadcast),
                "isGroup": .bool(isGroup),
                "isAdmin": .bool(isAdmin),
                "isCreator": .bool(isCreator),
            ])
        }
    }

    func channelStats(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.viewTracker.peerView(peerId)
        |> map { view -> Bool in
            guard let channel = view.peers[peerId] as? TelegramChannel,
                  case .broadcast = channel.info,
                  let cached = view.cachedData as? CachedChannelData else { return false }
            return cached.flags.contains(.canViewStats)
        }
        |> distinctUntilChanged
        |> mapToSignal { [engine] allowed -> Signal<Value, NoError> in
            guard allowed else { return .single(.null) }
            let context = ChannelStatsContext(postbox: engine.account.postbox, network: engine.account.network, peerId: peerId)
            return context.state |> map { state in
                projectOptional(state.stats, projectChannelStats)
            }
        }
    }

    func groupStats(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.viewTracker.peerView(peerId)
        |> map { view -> Bool in
            guard let channel = view.peers[peerId] as? TelegramChannel,
                  case .group = channel.info,
                  let cached = view.cachedData as? CachedChannelData else { return false }
            return cached.flags.contains(.canViewStats)
        }
        |> distinctUntilChanged
        |> mapToSignal { [engine] allowed -> Signal<Value, NoError> in
            guard allowed else { return .single(.null) }
            let context = GroupStatsContext(postbox: engine.account.postbox, network: engine.account.network, accountPeerId: engine.account.peerId, peerId: peerId)
            return context.state |> map { state in
                projectOptional(state.stats, projectGroupStats)
            }
        }
    }

    func messageStats(_ messageId: MessageId) -> Signal<Value, NoError> {
        engine.account.viewTracker.peerView(messageId.peerId)
        |> map { view -> Bool in
            guard let cached = view.cachedData as? CachedChannelData else { return false }
            return cached.flags.contains(.canViewStats)
        }
        |> distinctUntilChanged
        |> mapToSignal { [engine] allowed -> Signal<Value, NoError> in
            guard allowed else { return .single(.null) }
            let context = MessageStatsContext(account: engine.account, messageId: messageId)
            return context.state |> map { state in
                projectOptional(state.stats, projectMessageStats)
            }
        }
    }
}

private final class TelegramReadVisibilityGate {
    private let lock = NSRecursiveLock()
    private var generation: UInt64? = 0

    func advance() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        generation = generation.map { $0 &+ 1 }
        return generation
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.generation == generation
    }

    func perform(_ generation: UInt64, _ action: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        if self.generation == generation { action() }
    }

    func cancel() {
        lock.lock()
        generation = nil
        lock.unlock()
    }
}

private enum SearchCursorKey: Equatable {
    case messages(location: SearchMessagesLocation, query: String)
    case hashtag(String)
}

private final class SearchCursorStore {
    private let lock = NSLock()
    private var nextId: UInt64 = 1
    private var order: [String] = []
    private var entries: [String: (key: SearchCursorKey, state: SearchMessagesState)] = [:]
    private let capacity = 32

    func store(_ state: SearchMessagesState, key: SearchCursorKey) -> String {
        lock.lock()
        defer { lock.unlock() }
        let token = "s:\(nextId)"
        nextId &+= 1
        entries[token] = (key, state)
        order.append(token)
        while order.count > capacity {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        return token
    }

    func state(for token: String?, key: SearchCursorKey) -> SearchMessagesState? {
        guard let token else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[token], entry.key == key else { return nil }
        order.removeAll { $0 == token }
        order.append(token)
        return entry.state
    }
}

func peerID(_ id: TelegramReadPeerID) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(id.namespace), id: ._internalFromInt64Value(id.id))
}

func messageID(_ id: TelegramReadMessageID) -> MessageId {
    MessageId(peerId: peerID(id.peer), namespace: id.namespace, id: id.id)
}

func mediaID(_ id: TelegramReadMediaID) -> MediaId {
    MediaId(namespace: id.namespace, id: id.id)
}

func messageIndex(_ cursor: TelegramReadMessageCursor) -> MessageIndex {
    MessageIndex(id: messageID(cursor.messageId), timestamp: cursor.timestamp)
}

func chatListIndex(_ cursor: TelegramReadChatCursor) -> ChatListIndex {
    let peer = peerID(cursor.peer)
    let msgId = MessageId(peerId: peer, namespace: cursor.messageNamespace, id: cursor.messageId)
    let messageIdx = MessageIndex(id: msgId, timestamp: cursor.timestamp)
    return ChatListIndex(pinningIndex: cursor.pinIndex.flatMap(UInt16.init(exactly:)), messageIndex: messageIdx)
}

func makeMessageCursor(_ entry: MessageHistoryEntry) -> TelegramReadMessageCursor? {
    makeMessageCursor(entry.message)
}

func makeMessageCursor(_ message: Message) -> TelegramReadMessageCursor? {
    let id = message.id
    guard let msg = TelegramReadMessageID("message:\(id.peerId.namespace._internalGetInt32Value()):\(id.peerId.id._internalGetInt64Value()):\(id.namespace):\(id.id)") else { return nil }
    return TelegramReadMessageCursor(messageId: msg, timestamp: message.timestamp)
}

func appReadEntries(_ view: MessageHistoryView) -> [MessageHistoryEntry] {
    guard case let .peer(states)? = view.transientReadStates ?? view.fixedReadStates else { return view.entries }
    return view.entries.map { entry in
        guard entry.message.flags.contains(.Incoming), let state = states[entry.message.id.peerId] else { return entry }
        let isRead = state.isIncomingMessageIndexRead(entry.message.index)
        guard isRead != entry.isRead else { return entry }
        return MessageHistoryEntry(message: entry.message, isRead: isRead, location: entry.location,
                                   monthLocation: entry.monthLocation, attributes: entry.attributes)
    }
}

func unreadOnlyPredicate(_ base: ChatListFilterPredicate, includeMuted: Bool) -> ChatListFilterPredicate {
    var predicate = base
    let include = base.include
    predicate.include = { peer, isMuted, isUnread, isContact, counter in
        guard isUnread, includeMuted || !isMuted else { return false }
        return include(peer, isMuted, isUnread, isContact, counter)
    }
    return predicate
}

struct LoomUnreadChat: Equatable {
    let peerId: PeerId
    let topIndex: MessageIndex
    let unreadCount: Int32
    let isForum: Bool
}

struct LoomUnreadScan {
    let messages: [Message]
    let reachedReadMarker: Bool
}

func scanUnreadIncoming(_ transaction: Transaction, chat: LoomUnreadChat, upperBound: MessageIndex?, limit: Int,
                        visibility: HiddenChatsVisibility) -> LoomUnreadScan {
    let cloud = Namespaces.Message.Cloud
    let peerId = chat.peerId
    let peerState = transaction.getCombinedPeerReadState(peerId)
    let lower = MessageIndex.lowerBound(peerId: peerId, namespace: cloud)
    var from: MessageIndex
    if let upperBound {
        from = MessageIndex.upperBound(peerId: peerId, timestamp: upperBound.timestamp, namespace: cloud)
    } else {
        from = MessageIndex.upperBound(peerId: peerId, namespace: cloud)
    }
    var threadReadIds: [Int64: Int32] = [:]
    var found: [Message] = []
    var scanned = 0
    let scanLimit = chat.isForum ? 400 : 1000
    let batchSize = 64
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
                if let cached = threadReadIds[threadId] {
                    maxReadId = cached
                } else {
                    let data = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self)
                    maxReadId = data?.maxIncomingReadId
                    if let maxReadId { threadReadIds[threadId] = maxReadId }
                }
                if let maxReadId {
                    isRead = message.id.id <= maxReadId
                } else {
                    isRead = peerState?.isIncomingMessageIndexRead(message.index) ?? true
                }
            } else {
                isRead = peerState?.isIncomingMessageIndexRead(message.index) ?? true
                if isRead {
                    reachedReadMarker = true
                    break scan
                }
            }
            guard !isRead, message.flags.contains(.Incoming), visibility.isVisible(message) else { continue }
            found.append(message)
            if found.count >= limit { break scan }
        }
        from = batch[batch.count - 1].index
        if batch.count < batchSize { break }
    }
    return LoomUnreadScan(messages: found, reachedReadMarker: reachedReadMarker)
}

func makeChatCursor(_ data: ChatListEntry.MessageEntryData) -> TelegramReadChatCursor? {
    let peer = data.index.messageIndex.id.peerId
    guard let readPeer = TelegramReadPeerID("peer:\(peer.namespace._internalGetInt32Value()):\(peer.id._internalGetInt64Value())") else { return nil }
    return TelegramReadChatCursor(
        peer: readPeer,
        pinIndex: data.index.pinningIndex.map(Int32.init),
        messageNamespace: data.index.messageIndex.id.namespace,
        messageId: data.index.messageIndex.id.id,
        timestamp: data.index.messageIndex.timestamp
    )
}

func chatGroup(_ name: String) -> EngineChatList.Group {
    name == "archive" ? .archive : .root
}

func searchLocation(_ peer: TelegramReadPeerID?) -> SearchMessagesLocation {
    if let peer {
        return .peer(peerId: peerID(peer), fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
    }
    return .general(scope: .everywhere, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
}

func messageTag(_ filter: String) -> MessageTags? {
    switch filter {
    case "media": return .photoOrVideo
    case "photos": return .photo
    case "videos": return .video
    case "files": return .file
    case "music": return .music
    case "links": return .webPage
    case "voice": return .voice
    case "roundVideos": return .roundVideo
    case "voiceOrVideo": return .voiceOrInstantVideo
    case "gifs": return .gif
    case "polls": return .polls
    case "pinned": return .pinned
    case "liveLocations": return .liveLocation
    default: return nil
    }
}

func searchMessagesScope(_ name: String) -> TelegramSearchPeersScope {
    switch name {
    case "channels": return .channels
    case "groups": return .groups
    case "private": return .privateChats
    case "bots": return .bots
    case "posts": return .globalPosts(allowPaidStars: nil)
    default: return .everywhere
    }
}

func channelMembersCategory(filter: String, query: String?) -> ChannelMembersCategory {
    let f: ChannelMembersCategoryFilter
    if let query, !query.isEmpty { f = .search(query) } else { f = .all }
    switch filter {
    case "admins": return .admins
    case "contacts": return .contacts(f)
    case "bots": return .bots(f)
    case "restricted": return .restricted(f)
    case "banned": return .banned(f)
    default: return .recent(f)
    }
}

func emojiCategoryKind(_ name: String) -> EmojiSearchCategories.Kind {
    switch name {
    case "status": return .status
    case "avatar": return .avatar
    case "stickers": return .combinedChatStickers
    default: return .emoji
    }
}

func profileGiftFilter(_ name: String) -> ProfileGiftsContext.Filters {
    switch name {
    case "unlimited": return .unlimited
    case "limited": return [.limitedUpgradable, .limitedNonUpgradable]
    case "unique": return .unique
    case "displayed": return .displayed
    case "hidden": return .hidden
    default: return .All
    }
}

func parseReactionKey(_ raw: String) -> MessageReaction.Reaction? {
    if raw == "stars" { return .stars }
    if raw.hasPrefix("custom:") {
        guard let id = Int64(raw.dropFirst(7)) else { return nil }
        return .custom(id)
    }
    return .builtin(raw)
}

func chatListPredicate(for filter: String, includeArchive: Bool) -> ChatListFilterPredicate {
    let extraGroups: [PeerGroupId] = includeArchive ? [Namespaces.PeerGroup.archive] : []
    return ChatListFilterPredicate(
        includePeerIds: [],
        excludePeerIds: [],
        pinnedPeerIds: [],
        messageCounterKind: nil,
        includeAdditionalPeerGroupIds: extraGroups
    ) { peer, isMuted, isUnread, isContact, _ in
        guard peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        switch filter {
        case "unread":
            return isUnread
        case "muted":
            return isMuted
        case "unmuted":
            return !isMuted
        case "bots":
            if let user = peer as? TelegramUser { return user.botInfo != nil }
            return false
        case "users":
            if let user = peer as? TelegramUser { return user.botInfo == nil }
            return false
        case "contacts":
            if let user = peer as? TelegramUser { return user.botInfo == nil && isContact }
            return false
        case "nonContacts":
            if let user = peer as? TelegramUser { return user.botInfo == nil && !isContact }
            return false
        case "groups":
            if peer is TelegramGroup { return true }
            if let channel = peer as? TelegramChannel, case .group = channel.info { return true }
            return false
        case "channels":
            if let channel = peer as? TelegramChannel, case .broadcast = channel.info { return true }
            return false
        default:
            return true
        }
    }
}

func visibleChatPredicate(_ filter: ChatListFilterPredicate?, visibility: HiddenChatsVisibility) -> ChatListFilterPredicate? {
    guard var filter, !visibility.hiddenPeerIds.isEmpty else { return filter }
    filter.excludePeerIds.formUnion(visibility.hiddenPeerIds)
    filter.pinnedPeerIds.removeAll { visibility.hiddenPeerIds.contains($0) }
    return filter
}

func folderPredicate(_ data: ChatListFilterData) -> ChatListFilterPredicate {
    var includePeers = Set(data.includePeers.peers)
    includePeers.formUnion(data.includePeers.pinnedPeers)
    let excludePeers = Set(data.excludePeers)
    let extraGroups: [PeerGroupId] = data.excludeArchived ? [] : [Namespaces.PeerGroup.archive]
    return ChatListFilterPredicate(
        includePeerIds: includePeers,
        excludePeerIds: excludePeers,
        pinnedPeerIds: data.includePeers.pinnedPeers,
        messageCounterKind: nil,
        includeAdditionalPeerGroupIds: extraGroups
    ) { peer, isMuted, isUnread, isContact, _ in
        guard peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        if data.excludeMuted && isMuted { return false }
        if data.excludeRead && !isUnread { return false }
        if let user = peer as? TelegramUser {
            if user.botInfo != nil {
                return data.categories.contains(.bots)
            }
            return isContact ? data.categories.contains(.contacts) : data.categories.contains(.nonContacts)
        }
        if peer is TelegramGroup {
            return data.categories.contains(.groups)
        }
        if let channel = peer as? TelegramChannel {
            switch channel.info {
            case .group: return data.categories.contains(.groups)
            case .broadcast: return data.categories.contains(.channels)
            }
        }
        return false
    }
}

func archivedNamespace(_ name: String) -> ArchivedStickerPacksNamespace {
    switch name {
    case "masks": return .masks
    case "emoji": return .emoji
    default: return .stickers
    }
}

func packNamespace(_ name: String) -> ItemCollectionId.Namespace {
    switch name {
    case "masks": return Namespaces.ItemCollection.CloudMaskPacks
    case "emoji": return Namespaces.ItemCollection.CloudEmojiPacks
    default: return Namespaces.ItemCollection.CloudStickerPacks
    }
}

func stickerScope(_ name: String) -> SearchStickersScope {
    switch name {
    case "installed": return [.installed]
    case "remote": return [.remote]
    default: return [.installed, .remote]
    }
}

extension LoomTelegramEngineReadBackend {
    func eventStream(
        kind: TelegramEventKind,
        filter: String = "all",
        peerId: PeerId? = nil,
        messageId: MessageId? = nil,
        incomingOnly: Bool = false,
        hasMedia: Bool? = nil,
        query: String? = nil,
        minLength: Int? = nil,
        folder: EngineChatList.Group? = nil,
        scope: String = "all",
        visibility: HiddenChatsVisibility
    ) -> Signal<Value, NoError> {
        switch kind {
        case .typing:
            guard let peerId, visibility.isVisible(peerId) else { return .never() }
            let postbox = engine.account.postbox
            return engine.account.peerInputActivities(peerId: PeerActivitySpace(peerId: peerId, category: .global))
            |> mapToSignal { entries in
                postbox.transaction { transaction -> [Value] in
                    let visible = entries.filter {
                        $0.0.namespace != Namespaces.Peer.SecretChat && visibility.isVisible($0.0)
                    }
                    return visible.prefix(50).map { actorId, activity in
                        let peerVal = transaction.getPeer(actorId).map { project(EnginePeer($0)) } ?? .null
                        let (label, progress) = Self.describeActivity(activity)
                        return TelegramEventRecords.typingActivity(
                            peerId: telegramReadPeerKey(actorId),
                            peer: peerVal,
                            activity: label,
                            progress: progress
                        )
                    }
                }
            }
            |> distinctUntilChanged
            |> map { items in
                TelegramEventRecords.typing(timestamp: Int(Date().timeIntervalSince1970),
                                            peerId: telegramReadPeerKey(peerId), activities: items)
            }
        case .readState:
            guard let peerId, visibility.isVisible(peerId) else { return .never() }
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId))
            |> distinctUntilChanged
            |> map { counters in
                TelegramEventRecords.readState(
                    timestamp: Int(Date().timeIntervalSince1970),
                    peerId: telegramReadPeerKey(peerId),
                    maxIncomingReadId: 0,
                    maxOutgoingReadId: 0,
                    unreadCount: Int(counters.count),
                    isMarkedUnread: counters.markedUnread
                )
            }
        case .chatListChange:
            let targetGroup = folder ?? .root
            return liveChatList(group: targetGroup, filterPredicate: nil, count: 30, cursor: nil, visibility: visibility)
            |> map { page in
                var peerIds: [String] = []
                if case let .record(fields) = page, case let .list(items)? = fields["items"] {
                    for item in items {
                        if case let .record(row) = item, let pid = row["peerId"]?.asString {
                            if let id = TelegramReadPeerID(pid), id.namespace != 3, visibility.isVisible(peerID(id)) {
                                peerIds.append(pid)
                            }
                        }
                    }
                }
                return peerIds
            }
            |> distinctUntilChanged
            |> map { peerIds in
                TelegramEventRecords.chatListChange(
                    timestamp: Int(Date().timeIntervalSince1970),
                    folder: targetGroup == .archive ? "archive" : "root",
                    changeKind: "updated",
                    peerIds: peerIds
                )
            }
        case .storyPosted:
            if let peerId {
                guard visibility.isVisible(peerId) else { return .never() }
                return peerActiveStories(peerId)
                |> distinctUntilChanged
                |> mapToSignal { value in
                    guard case let .record(rec) = value,
                          case let .list(items)? = rec["items"],
                          let latest = items.last,
                          case let .record(storyRec) = latest,
                          let storyId = storyRec["id"]?.asInt else { return .complete() }
                    return .single(TelegramEventRecords.storyPosted(
                        timestamp: Int(Date().timeIntervalSince1970),
                        peerId: telegramReadPeerKey(peerId),
                        storyId: storyId,
                        story: latest
                    ))
                }
            }
            return .never()
        case .newMessage, .edit, .delete, .reaction, .call:
            return .never()
        }
    }

    func messageAnalytics(peerId: PeerId, from: Int32?, to: Int32?, maxMessages: Int, topWordsLimit: Int) -> Signal<Value, NoError> {
        let capped = max(1, min(TelegramMessageAnalyticsEngine.hardMessageCap, maxMessages))
        let postbox = engine.account.postbox
        return postbox.transaction { transaction -> [TelegramAnalyticsSample] in
            var samples: [TelegramAnalyticsSample] = []
            samples.reserveCapacity(min(capped, 512))
            let upper = to.map { MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max), timestamp: $0) }
                ?? MessageIndex.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
            let lower = from.map { MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), timestamp: $0) }
                ?? MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
            let messages = transaction.getMessages(peerId: peerId, namespace: Namespaces.Message.Cloud,
                                                   from: upper, includeFrom: true, to: lower, limit: capped)
            for message in messages {
                let authorPeer = message.author
                let authorId = authorPeer.map { telegramReadPeerKey($0.id) }
                let authorTitle: String
                if let user = authorPeer as? TelegramUser {
                    authorTitle = [user.firstName, user.lastName].compactMap { $0 }.joined(separator: " ")
                } else {
                    authorTitle = authorPeer?.debugDisplayTitle ?? "Member"
                }
                var kinds: [String] = []
                var hasLink = false
                for media in message.media {
                    if media is TelegramMediaImage { kinds.append("photo") }
                    else if let file = media as? TelegramMediaFile {
                        if file.isVoice { kinds.append("voice") }
                        else if file.isMusic { kinds.append("music") }
                        else if file.isAnimated { kinds.append("gif") }
                        else if file.isVideo { kinds.append("video") }
                        else if file.isSticker { kinds.append("sticker") }
                        else { kinds.append("file") }
                    } else if media is TelegramMediaPoll { kinds.append("poll") }
                    else if media is TelegramMediaWebpage { hasLink = true }
                }
                samples.append(TelegramAnalyticsSample(
                    id: project(message.id).text,
                    peerId: telegramReadPeerKey(peerId),
                    authorId: authorId,
                    authorTitle: authorTitle,
                    text: message.text,
                    timestamp: Int(message.timestamp),
                    mediaKinds: kinds,
                    hasLink: hasLink
                ))
            }
            return samples
        }
        |> mapToSignal { samples in
            Signal { subscriber in
                TelegramMessageAnalyticsEngine.computeAsync(
                    peerId: telegramReadPeerKey(peerId),
                    samples: samples,
                    from: from.map(Int.init),
                    to: to.map(Int.init),
                    maxMessages: capped,
                    topWordsLimit: topWordsLimit
                ) { result in
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    func rankedSearch(
        query: String,
        peerIds: [PeerId]?,
        filter: String,
        minDate: Int32?,
        maxDate: Int32?,
        count: Int,
        cursor: String?,
        visibility: HiddenChatsVisibility
    ) -> Signal<Value, NoError> {
        let offset = cursor.flatMap { $0.hasPrefix("r:") ? Int($0.dropFirst(2)) : nil } ?? 0
        let tags = messageTag(filter)
        let location: SearchMessagesLocation
        if let peerIds, peerIds.count == 1 {
            location = .peer(peerId: peerIds[0], fromId: nil, tags: tags, reactions: nil, threadId: nil, minDate: minDate, maxDate: maxDate)
        } else {
            location = .general(scope: .everywhere, groupId: nil, tags: tags, minDate: minDate, maxDate: maxDate, folderId: nil, communityId: nil)
        }
        let allowedPeers = peerIds.map { Set($0.map(telegramReadPeerKey)) }
        return engine.messages.searchMessages(location: location, query: query, state: nil, centerId: nil, limit: 100)
        |> mapToSignal { result, _ in
            Signal { subscriber in
                var docs: [TelegramSearchDocument] = []
                for msg in result.messages {
                    guard visibility.isVisible(msg.id.peerId) else { continue }
                    let peerKey = telegramReadPeerKey(msg.id.peerId)
                    if let allowedPeers, !allowedPeers.contains(peerKey) { continue }
                    let chatTitle = msg.peers[msg.id.peerId]?.debugDisplayTitle ?? peerKey
                    docs.append(TelegramSearchDocument(
                        peerId: peerKey,
                        chatTitle: chatTitle,
                        messageId: project(msg.id).text,
                        text: msg.text,
                        timestamp: Int(msg.timestamp),
                        mediaKinds: [],
                        hasLink: msg.media.contains { $0 is TelegramMediaWebpage },
                        messageValue: project(msg)
                    ))
                }
                TelegramRankedSearchEngine.searchAsync(
                    query: query,
                    documents: docs,
                    peerIds: allowedPeers,
                    filter: filter,
                    minDate: minDate.map(Int.init),
                    maxDate: maxDate.map(Int.init),
                    count: count,
                    offset: offset
                ) { page in
                    subscriber.putNext(page)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    func messageContextWindow(peerId: PeerId, messageId: MessageId, before: Int, after: Int) -> Signal<Value, NoError> {
        let total = max(1, min(120, before + after + 5))
        return messagesAround(peerId: peerId, messageId: messageId, count: total)
        |> map { page in
            guard case let .record(fields) = page, case let .list(items)? = fields["items"] else {
                return TelegramPowerQueryRecords.messageContextWindow(
                    peerId: telegramReadPeerKey(peerId), anchorId: project(messageId).text, anchor: .null,
                    before: [], after: [], hasEarlier: false, hasLater: false
                )
            }
            let targetId = project(messageId).text
            let idx = items.firstIndex { item in
                if case let .record(rec) = item { return rec["id"]?.asString == targetId }
                return false
            }
            let anchor = idx.map { items[$0] } ?? .null
            let afterItems: [Value]
            let beforeItems: [Value]
            if let idx {
                afterItems = Array(items[max(0, idx - after)..<idx])
                beforeItems = Array(items[(idx + 1)..<min(items.count, idx + 1 + before)])
            } else {
                afterItems = []
                beforeItems = Array(items.prefix(before))
            }
            return TelegramPowerQueryRecords.messageContextWindow(
                peerId: telegramReadPeerKey(peerId),
                anchorId: targetId,
                anchor: anchor,
                before: beforeItems,
                after: afterItems,
                hasEarlier: fields["hasEarlier"] == .bool(true),
                hasLater: fields["hasLater"] == .bool(true),
                earlierCursor: fields["earlierCursor"]?.asString,
                laterCursor: fields["laterCursor"]?.asString
            )
        }
    }

    func messageThreadTree(peerId: PeerId, rootMessageId: MessageId, maxDepth: Int, maxNodes: Int) -> Signal<Value, NoError> {
        let limit = max(1, min(200, maxNodes))
        return engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: Int64(rootMessageId.id)),
            index: .upperBound,
            anchorIndex: .upperBound,
            count: limit,
            fixedCombinedReadStates: nil,
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in
            let inputs: [TelegramThreadTreeBuilder.NodeInput] = view.entries.map { entry in
                var replyId: String?
                for attr in entry.message.attributes {
                    if let reply = attr as? ReplyMessageAttribute {
                        replyId = project(reply.messageId).asString
                        break
                    }
                }
                return TelegramThreadTreeBuilder.NodeInput(
                    messageId: project(entry.message.id).text,
                    replyToMessageId: replyId,
                    timestamp: Int(entry.message.timestamp),
                    value: project(entry)
                )
            }
            return TelegramThreadTreeBuilder.build(
                peerId: telegramReadPeerKey(peerId),
                rootMessageId: project(rootMessageId).text,
                messages: inputs,
                maxDepth: maxDepth,
                maxNodes: limit
            )
        }
    }

    func messageReactors(messageId: MessageId, reaction: String?, count: Int, cursor: String?) -> Signal<Value, NoError> {
        let parsedReaction = reaction.flatMap(parseReactionKey)
        return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
        |> mapToSignal { [engine] message -> Signal<Value, NoError> in
            guard let message else {
                return .single(TelegramPowerQueryRecords.reactorsPage(
                    messageId: project(messageId).text, reaction: reaction, totalCount: 0, items: [], hasMore: false
                ))
            }
            let context = engine.messages.messageReactionList(message: message, readStats: nil, reaction: parsedReaction)
            return context.state
            |> take(1)
            |> map { state in
                let items: [Value] = state.items.prefix(count).compactMap { item in
                    let peerVal = project(item.peer)
                    guard peerVal != .null else { return nil }
                    let reactVal = item.reaction.map(project) ?? .null
                    let isStars = item.reaction == .stars
                    return TelegramPowerQueryRecords.reactorItem(
                        peer: peerVal,
                        reaction: reactVal,
                        timestamp: item.timestamp.map(Int.init),
                        isMyReaction: state.hasOutgoingReaction && item.peer.id == engine.account.peerId,
                        isPaidStars: isStars
                    )
                }
                return TelegramPowerQueryRecords.reactorsPage(
                    messageId: project(messageId).text,
                    reaction: reaction,
                    totalCount: state.totalCount,
                    items: items,
                    hasMore: state.canLoadMore
                )
            }
        }
    }

    func messageReadReceipts(messageId: MessageId) -> Signal<Value, NoError> {
        engine.messages.messageReadStats(id: messageId)
        |> map { stats in
            guard let stats else {
                return TelegramPowerQueryRecords.readReceipts(
                    messageId: project(messageId).text,
                    available: false,
                    totalReadCount: 0,
                    reactionCount: 0,
                    receipts: []
                )
            }
            let receipts: [Value] = stats.peers.prefix(200).compactMap { peer in
                let peerVal = project(peer)
                guard peerVal != .null else { return nil }
                let readAt = stats.readTimestamps[peer.id].map { Value.int(Int($0)) } ?? .null
                return .record(["peer": peerVal, "readAt": readAt])
            }
            return TelegramPowerQueryRecords.readReceipts(
                messageId: project(messageId).text,
                available: true,
                totalReadCount: receipts.count,
                reactionCount: Int(stats.reactionCount),
                receipts: receipts
            )
        }
    }

    func messageLinkPreviews(peerId: PeerId, messageId: MessageId?, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError> {
        if let messageId {
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
            |> map { message in
                let items = message.map { Self.extractLinkPreviews(from: $0._asMessage()) } ?? []
                return TelegramPowerQueryRecords.linkPreviewPage(peerId: telegramReadPeerKey(peerId), items: items, hasEarlier: false)
            }
        }
        let anchorIndex: MessageHistoryAnchorIndex = cursor.map { .message(messageIndex($0)) } ?? .upperBound
        return engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: nil),
            index: anchorIndex,
            anchorIndex: anchorIndex,
            count: count,
            fixedCombinedReadStates: nil,
            tag: .tag(.webPage),
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in
            let entries = Array(appReadEntries(view).reversed().prefix(count))
            let items = entries.flatMap { Self.extractLinkPreviews(from: $0.message) }
            let nextCursor = view.earlierId != nil ? entries.last.flatMap(makeMessageCursor)?.string : nil
            return TelegramPowerQueryRecords.linkPreviewPage(
                peerId: telegramReadPeerKey(peerId),
                items: Array(items.prefix(count)),
                hasEarlier: view.earlierId != nil,
                nextCursor: nextCursor
            )
        }
    }

    func peerSimilarity(peerId: PeerId, count: Int, visibility: HiddenChatsVisibility) -> Signal<Value, NoError> {
        let common = commonChats(peerId: peerId, count: count) |> take(1)
        let recommended = engine.peers.recommendedChannels(peerId: peerId) |> take(1)
        return combineLatest(common, recommended)
        |> map { commonPage, recommendedChannels in
            var commonList: [Value] = []
            var commonCount: Int?
            if case let .record(rec) = commonPage {
                if case let .list(peers)? = rec["peers"] { commonList = peers }
                commonCount = rec["count"]?.asInt
            }
            var similar: [Value] = []
            if let recommendedChannels {
                for ch in recommendedChannels.channels.prefix(count) where visibility.isVisible(ch.peer.id) {
                    let peerVal = project(ch.peer)
                    guard peerVal != .null else { continue }
                    similar.append(.record([
                        "peer": peerVal,
                        "reason": .string("similarChannel"),
                        "subscriberCount": .int(Int(ch.subscribers)),
                        "score": .double(0.85),
                    ]))
                }
            }
            return TelegramPowerQueryRecords.peerSimilarity(
                peerId: telegramReadPeerKey(peerId),
                commonChats: commonList,
                commonChatCount: commonCount,
                similarPeers: similar
            )
        }
    }

    func peerUsernames(peerId: PeerId) -> Signal<Value, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> map { peer in
            var list: [Value] = []
            var primary: String?
            if let peer {
                primary = peer.addressName
                let rawUsernames: [TelegramPeerUsername]
                switch peer {
                case let .user(user): rawUsernames = user.usernames
                case let .channel(channel): rawUsernames = channel.usernames
                default: rawUsernames = []
                }
                for item in rawUsernames.prefix(50) {
                    list.append(.record([
                        "username": .string(item.username),
                        "isActive": .bool(item.flags.contains(.isActive)),
                        "isEditable": .bool(item.flags.contains(.isEditable)),
                        "isCollectible": .bool(!item.flags.contains(.isEditable)),
                    ]))
                }
                if list.isEmpty, let primary {
                    list.append(.record([
                        "username": .string(primary),
                        "isActive": .bool(true),
                        "isEditable": .bool(true),
                        "isCollectible": .bool(false),
                    ]))
                }
            }
            return TelegramPowerQueryRecords.peerUsernames(
                peerId: telegramReadPeerKey(peerId),
                primaryUsername: primary,
                usernames: list
            )
        }
    }

    func collectibleUsernameInfo(username: String) -> Signal<Value, NoError> {
        let cleaned = username.hasPrefix("@") ? String(username.dropFirst()) : username
        return engine.peers.getCollectibleUsernameInfo(username: cleaned)
        |> map { info in
            guard let info else { return .null }
            return TelegramPowerQueryRecords.collectibleUsernameInfo(
                username: cleaned,
                purchaseDate: Int(info.purchaseDate),
                currency: info.currency,
                amount: String(info.currencyAmount),
                cryptoCurrency: info.cryptoCurrency,
                cryptoAmount: String(info.cryptoCurrencyAmount),
                url: info.url
            )
        }
    }

    func chatBoostsAndPremium(peerId: PeerId) -> Signal<Value, NoError> {
        let peerView = engine.account.viewTracker.peerView(peerId)
        let boost = engine.peers.getChannelBoostStatus(peerId: peerId) |> take(1)
        let requiresPremium = engine.peers.subscribeIsPremiumRequiredForMessaging(id: peerId)
        return combineLatest(peerView, boost, requiresPremium)
        |> map { view, boostStatus, reqPremium in
            let rawPeer = view.peers[peerId]
            let isPremium = (rawPeer as? TelegramUser)?.flags.contains(.isPremium) == true || (boostStatus?.level ?? 0) > 0
            let premiumPct: Double? = boostStatus?.premiumAudience.flatMap { $0.total > 0 ? $0.value / $0.total : nil }
            return TelegramPowerQueryRecords.chatBoostsAndPremium(
                peerId: telegramReadPeerKey(peerId),
                isPremium: isPremium,
                boostLevel: Int(boostStatus?.level ?? 0),
                boosts: Int(boostStatus?.boosts ?? 0),
                currentLevelBoosts: Int(boostStatus?.currentLevelBoosts ?? 0),
                nextLevelBoosts: boostStatus?.nextLevelBoosts,
                boostedByMe: boostStatus?.boostedByMe ?? false,
                premiumAudiencePercent: premiumPct,
                requiresPremiumToMessage: reqPremium
            )
        }
    }

    func translateMessage(messageId: MessageId, toLang: String, tone: String) -> Signal<Value, NoError> {
        let parsedTone = TranslationTone(rawValue: tone) ?? .neutral
        return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
        |> mapToSignal { [engine] message -> Signal<Value, NoError> in
            guard let message else {
                return .single(TelegramPowerQueryRecords.messageTranslation(
                    messageId: project(messageId).text, toLang: toLang, tone: tone,
                    originalText: "", translatedText: nil, cached: false, available: false
                ))
            }
            for attr in message.attributes {
                if let cached = attr as? TranslationMessageAttribute, cached.toLang == toLang {
                    return .single(TelegramPowerQueryRecords.messageTranslation(
                        messageId: project(messageId).text, toLang: toLang, tone: tone,
                        originalText: message.text, translatedText: cached.text, cached: true, available: true
                    ))
                }
            }
            return engine.messages.translate(text: message.text, toLang: toLang, entities: [], tone: parsedTone, messageId: messageId)
            |> map { result in
                TelegramPowerQueryRecords.messageTranslation(
                    messageId: project(messageId).text, toLang: toLang, tone: tone,
                    originalText: message.text, translatedText: result?.0, cached: false, available: result != nil
                )
            }
            |> `catch` { _ in
                .single(TelegramPowerQueryRecords.messageTranslation(
                    messageId: project(messageId).text, toLang: toLang, tone: tone,
                    originalText: message.text, translatedText: nil, cached: false, available: false
                ))
            }
        }
    }

    func summarizeMessage(messageId: MessageId, toLang: String?) -> Signal<Value, NoError> {
        let summarize = engine.messages.summarizeMessage(messageId: messageId, translateToLang: toLang)
        return Signal<Value, NoError> { subscriber in
            return summarize.start(error: { _ in
                subscriber.putCompletion()
            }, completed: {
                subscriber.putCompletion()
            })
        }
        |> then(
            engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
            |> map { message in
                var summaryText: String?
                var fromLang: String?
                if let message {
                    for attr in message.attributes {
                        if let summary = attr as? SummarizationMessageAttribute {
                            fromLang = summary.fromLang
                            summaryText = summary.summary?.text ?? summary.translated.values.first?.text
                            break
                        }
                    }
                }
                return TelegramPowerQueryRecords.messageSummarizeResult(
                    messageId: project(messageId).text,
                    toLang: toLang,
                    summaryText: summaryText,
                    fromLang: fromLang,
                    cached: summaryText != nil,
                    available: summaryText != nil
                )
            }
        )
    }

    func messagePaginationWindow(
        peerId: PeerId,
        anchorId: MessageId?,
        count: Int,
        cursor: TelegramReadMessageCursor?,
        direction: String
    ) -> Signal<Value, NoError> {
        let anchorIndex: MessageHistoryAnchorIndex
        if let cursor {
            anchorIndex = .message(messageIndex(cursor))
        } else if let anchorId {
            anchorIndex = .message(MessageIndex(id: anchorId, timestamp: 0))
        } else {
            anchorIndex = .upperBound
        }
        return engine.account.viewTracker.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: nil),
            index: anchorIndex,
            anchorIndex: anchorIndex,
            count: count,
            fixedCombinedReadStates: nil,
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            orderStatistics: []
        )
        |> map { view, _, _ in
            let ordered = Array(appReadEntries(view).suffix(count).reversed())
            let earlierCursor = view.earlierId != nil ? ordered.last.flatMap(makeMessageCursor)?.string : nil
            let laterCursor = view.laterId != nil ? ordered.first.flatMap(makeMessageCursor)?.string : nil
            return TelegramPowerQueryRecords.paginationWindowPage(
                peerId: telegramReadPeerKey(peerId),
                anchorId: anchorId.map { project($0).text },
                items: ordered.compactMap(project),
                windowStart: 0,
                windowEnd: ordered.count,
                totalKnown: ordered.count + (view.earlierId != nil ? 1 : 0),
                hasEarlier: view.earlierId != nil,
                hasLater: view.laterId != nil,
                earlierCursor: earlierCursor,
                laterCursor: laterCursor
            )
        }
    }

    private static func extractLinkPreviews(from message: Message) -> [Value] {
        var out: [Value] = []
        for media in message.media {
            guard let webpage = media as? TelegramMediaWebpage,
                  case let .Loaded(content) = webpage.content else { continue }
            out.append(TelegramPowerQueryRecords.linkPreviewItem(
                messageId: project(message.id).text,
                timestamp: Int(message.timestamp),
                url: content.url,
                displayUrl: content.displayUrl,
                siteName: content.websiteName,
                title: content.title,
                description: content.text,
                type: content.type,
                hasImage: content.image != nil,
                image: content.image != nil ? "photo:\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)" : nil,
                author: content.author
            ))
        }
        return out
    }

    private static func describeActivity(_ activity: PeerInputActivity) -> (String, Int?) {
        switch activity {
        case .typingText: return ("typing", nil)
        case let .uploadingFile(progress): return ("uploadingFile", Int(progress))
        case .recordingVoice: return ("recordingVoice", nil)
        case let .uploadingPhoto(progress): return ("uploadingPhoto", Int(progress))
        case let .uploadingVideo(progress): return ("uploadingVideo", Int(progress))
        case .playingGame: return ("playingGame", nil)
        case .recordingInstantVideo: return ("recordingVideo", nil)
        case let .uploadingInstantVideo(progress): return ("uploadingVideoNote", Int(progress))
        case .speakingInGroupCall: return ("speaking", nil)
        case .choosingSticker: return ("choosingSticker", nil)
        case .interactingWithEmoji, .seeingEmojiInteraction: return ("emoji", nil)
        }
    }
}

final class LoomTelegramEngineWriteBackend: TelegramWriteBackend {
    let engine: TelegramEngine

    init(engine: TelegramEngine) {
        self.engine = engine
    }

    private func cachedPeerValue<T>(_ id: TelegramReadPeerID, fallback: T,
                                    _ project: @escaping (Peer?) -> T) -> T {
        let semaphore = DispatchSemaphore(value: 0)
        let result = Atomic(value: fallback)
        let disposable = engine.account.postbox.transaction { transaction in
            project(transaction.getPeer(peerID(id)))
        }.startStandalone(next: { value in
            _ = result.swap(value)
            semaphore.signal()
        })
        defer { disposable.dispose() }
        guard semaphore.wait(timeout: .now() + 0.05) == .success else { return fallback }
        return result.with { $0 }
    }

    func resolvePeerTitle(_ peerId: TelegramReadPeerID) -> String? {
        cachedPeerValue(peerId, fallback: nil) { $0?.debugDisplayTitle }
    }

    func canPinMessages(in peerId: TelegramReadPeerID) -> Bool {
        cachedPeerValue(peerId, fallback: false) { peer in
            if peer is TelegramUser { return true }
            if let group = peer as? TelegramGroup {
                switch group.role {
                case .creator: return true
                case let .admin(rights, _): return rights.rights.contains(.canPinMessages)
                case .member: return false
                }
            }
            if let channel = peer as? TelegramChannel {
                return channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(.canPinMessages) == true
            }
            return false
        }
    }

    func supportsUndo(_ operation: TelegramWriteOperation) -> Bool {
        switch operation {
        case .sendText, .reply, .scheduleMessage, .createPoll: return true
        default: return operation.isGenerated && operation.isUndoable
        }
    }

    func hasAdminRight(_ right: TelegramWriteAdminRight, in peerId: TelegramReadPeerID) -> Bool {
        let flag: TelegramChatAdminRightsFlags
        switch right {
        case .pinMessages: return canPinMessages(in: peerId)
        case .changeInfo: flag = .canChangeInfo
        case .manageTopics: flag = .canManageTopics
        }
        return cachedPeerValue(peerId, fallback: false) { peer in
            if let group = peer as? TelegramGroup {
                guard right == .changeInfo else { return false }
                switch group.role {
                case .creator: return true
                case let .admin(rights, _): return rights.rights.contains(flag)
                case .member: return false
                }
            }
            if let channel = peer as? TelegramChannel {
                if right == .manageTopics && !channel.flags.contains(.isForum) { return false }
                return channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(flag) == true
            }
            return false
        }
    }

    private static func ownMessageSummary(_ message: Message) -> String {
        if !message.text.isEmpty { return message.text }
        if let poll = message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll {
            return "Poll: " + poll.text
        }
        return "(media without text)"
    }

    func ownMessageTexts(_ ids: [TelegramReadMessageID]) -> [String]? {
        let targets = ids.map(messageID)
        let semaphore = DispatchSemaphore(value: 0)
        let result = Atomic<[String]?>(value: nil)
        let disposable = engine.account.postbox.transaction { transaction -> [String]? in
            var texts: [String] = []
            for id in targets {
                guard let message = transaction.getMessage(id), !message.flags.contains(.Incoming) else { return nil }
                texts.append(Self.ownMessageSummary(message))
            }
            return texts
        }.startStandalone(next: { value in
            _ = result.swap(value)
            semaphore.signal()
        })
        defer { disposable.dispose() }
        guard semaphore.wait(timeout: .now() + 0.05) == .success else { return nil }
        return result.with { $0 }
    }

    enum GeneratedWriteFailure {
        case rejected
    }

    func perform<T, E>(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value?, _ signal: Signal<T, E>,
                       completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void,
                       result: @escaping (T?) -> [String: Value], undoValue: @escaping (T?) -> Value) {
        let last = Atomic<T?>(value: nil)
        _ = signal.startStandalone(next: { value in
            _ = last.swap(value)
        }, error: { _ in
            completion(.failure(TelegramAPIError(.backendFailed, operation: operation.rawValue)))
        }, completed: {
            let value = last.with { $0 }
            let output = TelegramWriteUndoPayload.result(operation, arguments: arguments, extra: result(value))
            var undo: Value?
            if operation.isUndoable {
                undo = TelegramWriteUndoPayload.make(operation, arguments: arguments, previous: previous ?? undoValue(value))
            }
            completion(.success(TelegramWriteExecutionResult(result: output, undoPayload: undo)))
        })
    }

    func capture(_ signal: Signal<Value, NoError>, then: @escaping (Value) -> Void) {
        _ = (signal |> take(1)).startStandalone(next: { value in
            then(value)
        })
    }

    func revert<T, E>(_ operation: TelegramWriteOperation, _ signal: Signal<T, E>,
                      completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
        _ = signal.startStandalone(error: { _ in
            completion(.failure(TelegramAPIError(.backendFailed, operation: TelegramWriteOperation.undo.rawValue)))
        }, completed: {
            completion(.success(.record(["reverted": .string(operation.rawValue)])))
        })
    }

    func currentMessageText(_ id: MessageId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            transaction.getMessage(id).map { Value.string($0.text) } ?? .null
        }
    }

    func currentPeerTitle(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            let peer = transaction.getPeer(peerId)
            if let channel = peer as? TelegramChannel { return .string(channel.title) }
            if let group = peer as? TelegramGroup { return .string(group.title) }
            return .null
        }
    }

    func currentPeerDescription(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            let cached = transaction.getPeerCachedData(peerId: peerId)
            let about = (cached as? CachedChannelData)?.about ?? (cached as? CachedGroupData)?.about
            return about.map(Value.string) ?? .null
        }
    }

    func currentContactName(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            let user = transaction.getPeer(peerId) as? TelegramUser
            return .record([
                "isContact": .bool(transaction.isPeerContact(peerId: peerId)),
                "firstName": .string(user?.firstName ?? ""),
                "lastName": .string(user?.lastName ?? ""),
            ])
        }
    }

    func restoreContact(_ peerId: PeerId, previous: Value) -> Signal<Never, NoError> {
        guard case let .record(fields) = previous, fields["isContact"] == .bool(true) else {
            return engine.contacts.deleteContactPeerInteractively(peerId: peerId)
        }
        let firstName = fields["firstName"]?.asString ?? ""
        let lastName = fields["lastName"]?.asString ?? ""
        return engine.contacts.updateContactName(peerId: peerId, firstName: firstName, lastName: lastName)
        |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
    }

    func setChatPinned(_ peerId: PeerId, pinned: Bool) -> Signal<Bool, GeneratedWriteFailure> {
        let item: PinnedItemId = .peer(peerId)
        return engine.account.postbox.transaction { transaction -> PeerGroupId in
            transaction.getPeerChatListIndex(peerId)?.0 ?? .root
        }
        |> mapToSignal { [engine] group -> Signal<(TogglePeerChatPinnedLocation, Bool), NoError> in
            let location: TogglePeerChatPinnedLocation = .group(group)
            return engine.peers.getPinnedItemIds(location: location) |> map { (location, $0.contains(item)) }
        }
        |> castError(GeneratedWriteFailure.self)
        |> mapToSignal { [engine] state -> Signal<Bool, GeneratedWriteFailure> in
            let (location, wasPinned) = state
            if wasPinned == pinned { return .single(wasPinned) }
            return engine.peers.toggleItemPinned(location: location, itemId: item)
            |> castError(GeneratedWriteFailure.self)
            |> mapToSignal { result -> Signal<Bool, GeneratedWriteFailure> in
                switch result {
                case .done: return .single(wasPinned)
                case .limitExceeded: return .fail(.rejected)
                }
            }
        }
    }

    func setChatInFolder(_ folderId: Int32, peerId: PeerId, included: Bool) -> Signal<Bool, GeneratedWriteFailure> {
        let previous = Atomic<Bool?>(value: nil)
        return engine.peers.updateChatListFiltersInteractively { filters in
            filters.map { item in
                guard case let .filter(id, title, emoticon, data) = item, id == folderId else { return item }
                var updated = data
                let contains = updated.includePeers.peers.contains(peerId)
                _ = previous.swap(contains)
                if included && !contains {
                    updated.includePeers.setPeers(updated.includePeers.peers + [peerId])
                } else if !included && contains {
                    updated.includePeers.setPeers(updated.includePeers.peers.filter { $0 != peerId })
                }
                return .filter(id: id, title: title, emoticon: emoticon, data: updated)
            }
        }
        |> castError(GeneratedWriteFailure.self)
        |> mapToSignal { _ -> Signal<Bool, GeneratedWriteFailure> in
            guard let value = previous.with({ $0 }) else { return .fail(.rejected) }
            return .single(value)
        }
    }

    func removeCreatedTopic(_ peerId: PeerId, threadId: Value) -> Signal<Never, GeneratedWriteFailure> {
        guard let raw = threadId.asString, let id = Int64(raw) else { return .fail(.rejected) }
        return engine.peers.removeForumChannelThread(id: peerId, threadId: id) |> castError(GeneratedWriteFailure.self)
    }

    private static func unpaidReactionUpdate(_ reaction: MessageReaction.Reaction) -> UpdateMessageReaction? {
        switch reaction {
        case let .builtin(value): return .builtin(value)
        case let .custom(fileId): return .custom(fileId: fileId, file: nil)
        case .stars: return nil
        }
    }

    func executeWrite(
        _ operation: TelegramWriteOperation,
        arguments: TelegramReadArguments,
        completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void
    ) {
        switch operation {
        case .sendText:
            guard let peer = arguments.peerId(0), let text = arguments.string(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let target = peerID(peer)
            let replySubject = arguments.messageId(2).map { EngineMessageReplySubject(messageId: messageID($0), quote: nil, innerSubject: nil) }
            let threadId = arguments.int64(3)
            let silent = arguments.bool(4) ?? false
            _ = engine.messages.enqueueOutgoingMessage(
                to: target, replyTo: replySubject, threadId: threadId, storyId: nil,
                content: .text(text, []), silentPosting: silent, scheduleTime: nil
            ).startStandalone(next: { ids in
                let sent = ids.compactMap { $0 }.map { project($0) }
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "messageIds": .list(sent)]),
                    undoPayload: sent.isEmpty ? nil : .record(["peerId": .string(peer.string), "messageIds": .list(sent)])
                )))
            })

        case .reply:
            guard let peer = arguments.peerId(0), let replyTo = arguments.messageId(1), let text = arguments.string(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let target = peerID(peer)
            let replySubject = EngineMessageReplySubject(messageId: messageID(replyTo), quote: nil, innerSubject: nil)
            let threadId = arguments.int64(3)
            let silent = arguments.bool(4) ?? false
            _ = engine.messages.enqueueOutgoingMessage(
                to: target, replyTo: replySubject, threadId: threadId, storyId: nil,
                content: .text(text, []), silentPosting: silent, scheduleTime: nil
            ).startStandalone(next: { ids in
                let sent = ids.compactMap { $0 }.map { project($0) }
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "replyToMessageId": .string(replyTo.string), "messageIds": .list(sent)]),
                    undoPayload: sent.isEmpty ? nil : .record(["peerId": .string(peer.string), "messageIds": .list(sent)])
                )))
            })

        case .forward:
            completion(.failure(TelegramAPIError(.confirmationUnavailable, operation: operation.rawValue)))

        case .react:
            guard let id = arguments.messageId(0), let raw = arguments.string(1),
                  let reaction = parseReactionKey(raw), let reactionUpdate = Self.unpaidReactionUpdate(reaction) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let target = messageID(id)
            let remove = arguments.bool(2) ?? false
            let update: Signal<Never, NoError>
            if remove {
                update = engine.account.postbox.transaction { transaction -> [UpdateMessageReaction] in
                    guard let message = transaction.getMessage(target),
                          let reactions = mergedMessageReactions(attributes: message.attributes, isTags: false) else { return [] }
                    return reactions.reactions.compactMap { item in
                        guard item.isSelected, item.value != reaction else { return nil }
                        return Self.unpaidReactionUpdate(item.value)
                    }
                }
                |> mapToSignal { [engine] selected in
                    updateMessageReactionsInteractively(account: engine.account, messageIds: [target],
                                                        reactions: selected, isLarge: false, storeAsRecentlyUsed: false)
                }
            } else {
                update = updateMessageReactionsInteractively(account: engine.account, messageIds: [target],
                    reactions: [reactionUpdate], isLarge: false, storeAsRecentlyUsed: false, add: true)
            }
            _ = update.startStandalone(completed: {
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["messageId": .string(id.string), "reaction": .string(raw), "removed": .bool(remove)]),
                    undoPayload: nil
                )))
            })

        case .markRead:
            guard let peer = arguments.peerId(0) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            if let maxMsg = arguments.messageId(1) {
                _ = engine.messages.applyMaxReadMessageIdInteractively(messageId: messageID(maxMsg)).startStandalone(next: { _ in
                    completion(.success(TelegramWriteExecutionResult(
                        result: .record(["peerId": .string(peer.string), "markedRead": .bool(true)]),
                        undoPayload: nil
                    )))
                })
            } else {
                let upper = MessageIndex.upperBound(peerId: peerID(peer), namespace: Namespaces.Message.Cloud)
                _ = engine.messages.applyMaxReadIndexInteractively(index: upper).startStandalone(completed: {
                    completion(.success(TelegramWriteExecutionResult(
                        result: .record(["peerId": .string(peer.string), "markedRead": .bool(true)]),
                        undoPayload: nil
                    )))
                })
            }

        case .saveDraft:
            guard let peer = arguments.peerId(0), let text = arguments.string(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let target = peerID(peer)
            let threadId = arguments.int64(3)
            let replySubject = arguments.messageId(2).map { EngineMessageReplySubject(messageId: messageID($0), quote: nil, innerSubject: nil) }
            let inputState: SynchronizeableChatInputState? = text.isEmpty ? nil : SynchronizeableChatInputState(
                replySubject: replySubject, text: text, entities: [], timestamp: Int32(Date().timeIntervalSince1970),
                textSelection: nil, messageEffectId: nil, suggestedPost: nil
            )
            let update = engine.peers.getOpaqueChatInterfaceState(peerId: target, threadId: threadId)
            |> mapToSignal { [engine] previous in
                engine.peers.setOpaqueChatInterfaceState(peerId: target, threadId: threadId, state: OpaqueChatInterfaceState(
                    opaqueData: previous?.opaqueData, historyScrollMessageIndex: previous?.historyScrollMessageIndex,
                    mediaDraftState: previous?.mediaDraftState, synchronizeableInputState: inputState
                ))
            }
            _ = update.startStandalone(completed: {
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "text": .string(text)]), undoPayload: nil
                )))
            })

        case .pin, .unpin:
            guard let peer = arguments.peerId(0), let msg = arguments.messageId(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let update: PinnedMessageUpdate = operation == .pin
                ? .pin(id: messageID(msg), silent: arguments.bool(2) ?? false, forThisPeerOnlyIfPossible: !(arguments.bool(3) ?? true))
                : .clear(id: messageID(msg))
            _ = engine.messages.requestUpdatePinnedMessage(peerId: peerID(peer), update: update).startStandalone(error: { _ in
                completion(.failure(TelegramAPIError(.backendFailed, operation: operation.rawValue)))
            }, completed: {
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "messageId": .string(msg.string), "isPinned": .bool(operation == .pin)]),
                    undoPayload: nil
                )))
            })

        case .addToFolder:
            guard let folderId = arguments.int32(0), let peer = arguments.peerId(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let target = peerID(peer)
            _ = engine.peers.updateChatListFiltersInteractively { filters in
                filters.map { item in
                    guard case let .filter(id, title, emoticon, previousData) = item, id == folderId else { return item }
                    var data = previousData
                    if !data.includePeers.peers.contains(target) {
                        data.includePeers.setPeers(data.includePeers.peers + [target])
                    }
                    return .filter(id: id, title: title, emoticon: emoticon, data: data)
                }
            }.startStandalone(next: { _ in
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["folderId": .int(Int(folderId)), "peerId": .string(peer.string)]),
                    undoPayload: nil
                )))
            })

        case .mute, .unmute:
            guard let peer = arguments.peerId(0) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let interval: Int32? = operation == .unmute ? 0 : (arguments.int32(1) ?? Int32.max)
            _ = engine.peers.updatePeerMuteSetting(peerId: peerID(peer), threadId: nil, muteInterval: interval).startStandalone(completed: {
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "isMuted": .bool(interval != 0)]),
                    undoPayload: nil
                )))
            })

        case .scheduleMessage:
            guard let peer = arguments.peerId(0), let text = arguments.string(1), let scheduleAt = arguments.int32(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let replySubject = arguments.messageId(3).map { EngineMessageReplySubject(messageId: messageID($0), quote: nil, innerSubject: nil) }
            let threadId = arguments.int64(4)
            let silent = arguments.bool(5) ?? false
            _ = engine.messages.enqueueOutgoingMessage(
                to: peerID(peer), replyTo: replySubject, threadId: threadId, storyId: nil,
                content: .text(text, []), silentPosting: silent, scheduleTime: scheduleAt
            ).startStandalone(next: { ids in
                let sent = ids.compactMap { $0 }.map { project($0) }
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "scheduleAt": .int(Int(scheduleAt)), "messageIds": .list(sent)]),
                    undoPayload: sent.isEmpty ? nil : .record(["peerId": .string(peer.string), "messageIds": .list(sent)])
                )))
            })

        case .createPoll:
            guard let peer = arguments.peerId(0), let question = arguments.string(1), let options = arguments.strings(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let anonymous = arguments.bool(3) ?? true
            let multiple = arguments.bool(4) ?? false
            let quizIdx = arguments.integer(5)
            let pollOptions = options.enumerated().map { idx, text in
                TelegramMediaPollOption(text: text, entities: [], opaqueIdentifier: Data([UInt8(idx)]), date: nil, addedBy: nil)
            }
            let kind: TelegramMediaPollKind = quizIdx != nil ? .quiz(multipleAnswers: multiple) : .poll(multipleAnswers: multiple)
            let correctAnswers: [Data]? = quizIdx.map { [Data([UInt8($0)])] }
            let poll = TelegramMediaPoll(
                pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: Int64.random(in: 1...Int64.max)),
                publicity: anonymous ? .anonymous : .public,
                kind: kind,
                text: question,
                textEntities: [],
                options: pollOptions,
                correctAnswers: correctAnswers,
                results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                isClosed: false,
                deadlineTimeout: nil,
                deadlineDate: nil,
                pollHash: 0
            )
            let message = EnqueueMessage.message(
                text: "", attributes: [], inlineStickers: [:],
                mediaReference: .standalone(media: poll),
                threadId: arguments.int64(6), replyToMessageId: nil, replyToStoryId: nil,
                localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []
            )
            _ = enqueueMessages(account: engine.account, peerId: peerID(peer), messages: [message]).startStandalone(next: { ids in
                let sent = ids.compactMap { $0 }.map { project($0) }
                completion(.success(TelegramWriteExecutionResult(
                    result: .record(["peerId": .string(peer.string), "question": .string(question), "messageIds": .list(sent)]),
                    undoPayload: sent.isEmpty ? nil : .record(["peerId": .string(peer.string), "messageIds": .list(sent)])
                )))
            })

        case .undo:
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))

        default:
            executeGeneratedWrite(operation, arguments: arguments, completion: completion)
        }
    }

    func executeUndo(
        originalOperation: TelegramWriteOperation,
        undoPayload: Value,
        completion: @escaping (Result<Value, TelegramAPIError>) -> Void
    ) {
        if originalOperation.isGenerated {
            guard let restored = TelegramWriteUndoPayload.restore(originalOperation, from: undoPayload) else {
                completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
                return
            }
            executeGeneratedUndo(originalOperation, arguments: restored.arguments, previous: restored.previous, completion: completion)
            return
        }
        guard supportsUndo(originalOperation), case let .record(payload) = undoPayload,
              case let .list(rawIds)? = payload["messageIds"] else {
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
            return
        }
        let ids = rawIds.compactMap { $0.asString.flatMap(TelegramReadMessageID.init).map(messageID) }
        guard !ids.isEmpty, ids.count == rawIds.count else {
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
            return
        }
        _ = engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone).startStandalone(completed: {
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        })
    }
}
