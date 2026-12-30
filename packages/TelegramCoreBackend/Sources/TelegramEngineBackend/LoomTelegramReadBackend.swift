import ChatPermissions
import EmojiCatalog
import Foundation
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import SwiftSignalKit
import TelegramCore

public final class LoomTelegramEngineReadBackend: TelegramReadBackend {
    let engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>
    private let visibility: Signal<LoomTelegramReadVisibility, NoError>
    private let searchCursors: SearchCursorStore
    public init(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>, visibility: Signal<LoomTelegramReadVisibility, NoError>, searchCursors: SearchCursorStore = .init()) {
        (self.engine, self.accountManager, self.visibility, self.searchCursors) = (engine, accountManager, visibility, searchCursors)
        let network = engine.account.network
        PresenceClock.follow { [weak network] in network?.globalTimeDifference }
    }
    public func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        let read = MetaDisposable(), gate = TelegramReadVisibilityGate()
        var hasVisibility = false
        let privacy = (visibility |> distinctUntilChanged(isEqual: { lhs, rhs in
            lhs.isPrivate == rhs.isPrivate && (lhs.isPrivate || lhs.hiddenPeerIds == rhs.hiddenPeerIds)
        }) |> deliverOnMainQueue).start(next: { visibility in
            guard let generation = gate.advance() else { return }
            let refresh = hasVisibility
            hasVisibility = true
            let publish: (Value) -> Void = { value in gate.perform(generation) { emit(value) } }
            if refresh { publish(TelegramReadVisibility.invalidated) }
            read.set(nil)
            let startRead = {
                if refresh && !visibility.isPrivate && !source.once { publish(TelegramReadVisibility.cleared) }
                guard gate.isCurrent(generation) else { return }
                let policy = TelegramReadVisibility(hiddenPeerIds: Set(visibility.hiddenPeerIds.map(telegramReadPeerKey)), isPrivate: visibility.isPrivate)
                let cancel = policy.start(source, arguments: arguments, emit: publish, complete: {
                    gate.perform(generation, complete)
                }) { arguments, emit, complete in self.startEngine(source, arguments: arguments, visibility: visibility, emit: emit, complete: complete) }
                if gate.isCurrent(generation) { read.set(ActionDisposable(action: cancel)) } else { cancel() }
            }
            if refresh { DispatchQueue.main.async(execute: startRead) } else { startRead() }
        })
        return {
            gate.cancel()
            privacy.dispose()
            read.dispose()
        }
    }
    func observe<E>(_ signal: Signal<Value, E>, once: Bool = false, emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        let engine = self.engine, values = (once ? signal |> take(1) : signal) |> mapToQueue { value -> Signal<Value, E> in
            engine.copyProtectedChats(messageImageChats(value)) |> map { $0.isEmpty ? value : hidingMessageImages(value, of: $0) } |> castError(E.self)
        }
        return values.start(next: emit, error: { _ in complete() }, completed: complete).dispose
    }
    public func lastMessages(_ peer: EnginePeer.Id, count: Int) -> Signal<[EngineRawMessageHistoryEntry], NoError> {
        engine.loomReadHistoryView(.peer(peerId: peer, threadId: nil), anchor: .upperBound, count: count) |> map { view, _, _ in latestReadEntries(view, count: count) }
    }
    func recentTextMessages(count: Int, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let predicate = visibleChatPredicate(chatListPredicate(for: "all", includeArchive: true), visibility: visibility)
        guard let list = engine.loomReadInitialChatList(filterPredicate: predicate, count: 40) else { return .single(.list([])) }
        let peers = list |> map { view, _ -> [EnginePeer.Id] in
            let recent = view.entries.compactMap { entry -> EngineMessage.Index? in
                guard case let .MessageEntry(data) = entry else { return nil }
                let index = data.index.messageIndex
                guard visibility.isVisible(index.id.peerId), readPeerId(index.id.peerId) != nil else { return nil }
                return index
            }.sorted(by: >)
            var peers = Set<EnginePeer.Id>()
            return recent.map(\.id.peerId).filter { peers.insert($0).inserted }.prefix(10).sorted()
        }
        return recentTextPages(peers, count: count, visibility: visibility) { [weak self] peer in self?.lastMessages(peer, count: min(count * 2, 200)) ?? .single([]) }
    }
    func unreadMessages(count: Int, cursor: TelegramReadMessageCursor?, folder: EngineChatList.Group?, folderId: Int32?,
                        includeMuted: Bool, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let upperBound = cursor.map(messageIndex)
        return unreadChats(folder: folder, folderId: folderId, includeMuted: includeMuted, visibility: visibility) |> mapToSignal { [weak self] chats -> AppValueSignal in
            guard let self else { return .complete() }
            return self.unreadPage(chats: chats, count: count, upperBound: upperBound, visibility: visibility) |> mapToSignal { page, missing -> AppValueSignal in
                guard !missing.isEmpty else { return .single(page) }
                let fills = missing.map { self.historyHoleFill(peerId: $0, count: count + 1) }
                let refreshed = combineLatest(fills) |> mapToSignal { _ in self.unreadPage(chats: chats, count: count, upperBound: upperBound, visibility: visibility) }
                |> map { page, _ in page }
                return .single(page) |> then(refreshed)
            }
        } |> distinctUntilChanged
    }
    private func historyHoleFill(peerId: EnginePeer.Id, count: Int) -> Signal<Int, NoError> {
        engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, count: min(200, count)) |> map { view, _, _ in view.entries.count }
        |> distinctUntilChanged
    }
    private func unreadChats(folder: EngineChatList.Group?, folderId: Int32?, includeMuted: Bool,
                             visibility: LoomTelegramReadVisibility) -> Signal<[LoomUnreadChat], NoError> {
        func read(_ base: EngineChatListFilterPredicate, group: EnginePeerGroupId = .root) -> Signal<[EngineChatListEntry], NoError> {
            let predicate = unreadOnlyPredicate(base, includeMuted: includeMuted)
            return self.engine.loomReadTailChatList(groupId: group, filterPredicate: visibleChatPredicate(predicate, visibility: visibility), count: 200)
            |> map { view, _ in view.entries }
        }
        let entries: Signal<[EngineChatListEntry], NoError>
        if let folderId { entries = loomUnreadFolderEntries(engine.peers.updatedChatListFilters(), folderId: folderId) { read($0) } } else {
            entries = read(chatListPredicate(for: "unread", includeArchive: folder == nil), group: folder?._asGroup() ?? .root)
        }
        return entries |> map { entries -> [LoomUnreadChat] in
            var seen = Set<EnginePeer.Id>(), chats: [LoomUnreadChat] = []
            for entry in entries {
                guard case let .MessageEntry(data) = entry, let readState = data.readState else { continue }
                let peerId = data.index.messageIndex.id.peerId
                guard peerId.namespace != Namespaces.Peer.SecretChat, visibility.isVisible(peerId), readState.state.count > 0 else { continue }
                if !includeMuted && data.isRemovedFromTotalUnreadCount { continue }
                guard seen.insert(peerId).inserted else { continue }
                let isForum = (data.renderedPeer.peer as? TelegramChannel)?.flags.contains(.isForum) ?? false
                chats.append(LoomUnreadChat(peerId: peerId, topIndex: data.index.messageIndex, unreadCount: readState.state.count, isForum: isForum))
            }
            return chats.sorted { $0.topIndex > $1.topIndex }
        } |> distinctUntilChanged
    }
    private func unreadPage(chats: [LoomUnreadChat], count: Int, upperBound: EngineMessage.Index?, visibility: LoomTelegramReadVisibility) -> Signal<(Value, [EnginePeer.Id]), NoError> {
        engine.loomReadUnreadMessages(chats: chats, count: count, upperBound: upperBound, isVisible: visibility.isVisible)
        |> map { collected, missing in (projectUnreadPage(collected, count: count, hasLater: upperBound != nil), missing) }
    }
    public func historyMessages(peerId: EnginePeer.Id, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        historyPage(location: .peer(peerId: peerId, threadId: nil), tag: nil, count: count, cursor: cursor)
    }
    func contactsPage(count: Int, cursor: String?, withPresence: Bool) -> AppValueSignal {
        let offset = Int(TelegramReadOffsetCursor.offset(cursor) ?? 0)
        return engine.data.subscribe(EngineItem.Contacts.List(includePresences: withPresence))
        |> map { list -> Value in projectContactPage(list, offset: offset, count: count, withPresence: withPresence) } |> distinctUntilChanged
    }
    func liveCurrentGroupCall(_ peer: EnginePeer.Id) -> Signal<EngineGroupCallDescription?, NoError> { engine.data.subscribe(EngineItem.Peer.GroupCallDescription(id: peer)) }
    func isOrderedMediaSaved(_ id: EngineMedia.Id, listId: Int32) -> Signal<Bool, NoError> { engine.loomReadIsOrderedMediaSaved(id, listId: listId) |> distinctUntilChanged }
    func liveRecentInlineBots() -> AppValueSignal {
        engine.loomReadRecentInlineBots() |> map { entries in
            .list(entries.compactMap { entry in
                let peer = project(entry.peer)
                guard peer != .null else { return nil }
                return ["peer": peer, "rating": project(entry.rating)]
            })
        }
    }
    func liveSearchInstalledPacks(query: String, namespace: Int32) -> AppValueSignal {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return engine.loomReadInstalledPacks(namespace: namespace) |> map { packs in installedPacksPage(packs, matching: needle) }
    }
    func liveUnreadPeerIds(group: EngineChatList.Group) -> Signal<[EnginePeer.Id], NoError> {
        let predicate = chatListPredicate(for: "unread", includeArchive: false)
        return engine.loomReadTailChatList(groupId: group._asGroup(), filterPredicate: predicate, count: 200) |> map { view, _ in
            view.entries.reversed().compactMap { entry -> EnginePeer.Id? in
                if case let .MessageEntry(data) = entry { return data.index.messageIndex.id.peerId }
                return nil
            }
        } |> distinctUntilChanged
    }
    func liveLocalChannelIds() -> Signal<[EnginePeer.Id], NoError> {
        let predicate = chatListPredicate(for: "channels", includeArchive: false)
        let root = engine.loomReadTailChatList(groupId: .root, filterPredicate: predicate, count: 200)
        let archive = engine.loomReadTailChatList(groupId: Namespaces.PeerGroup.archive, filterPredicate: predicate, count: 200)
        return combineLatest(root, archive) |> map { rootPair, archivePair in localChannelIds(root: rootPair.0.entries, archive: archivePair.0.entries) }
        |> distinctUntilChanged
    }
    func livePinnedTopics(_ peer: EnginePeer.Id) -> Signal<[Int64], NoError> { engine.loomReadPinnedTopics(peer) |> distinctUntilChanged }
    func liveIsHiddenByCollapsedCommunity(_ peer: EnginePeer.Id) -> Signal<Bool, NoError> { engine.data.loomReadIsHiddenByCollapsedCommunity(peer) }
    func liveCommunities() -> Signal<[EnginePeer], NoError> {
        engine.peers.updatedCommunitiesState() |> mapToSignal { [engine] state in engine.data.loomReadStoredPeers(state.communityIds ?? []) }
    }
    func liveChatList(group: EngineChatList.Group, filterPredicate: EngineChatListFilterPredicate?, count: Int,
                      cursor: TelegramReadChatCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let groupId = group._asGroup(), visiblePredicate = visibleChatPredicate(filterPredicate, visibility: visibility)
        let signal: Signal<(EngineRawChatListView, EngineViewUpdateType), NoError>
        let anchor = cursor.map(chatListIndex)
        if let anchor {
            signal = engine.loomReadAroundChatList(groupId: groupId, filterPredicate: visiblePredicate, index: anchor, count: count + 1)
        } else { signal = engine.loomReadTailChatList(groupId: groupId, filterPredicate: visiblePredicate, count: count) }
        return signal |> map { view, _ in
            liveChatListPage(view.entries, count: count, anchor: anchor, hasEarlier: view.earlierIndex != nil, hasLater: view.laterIndex != nil, visibility: visibility)
        }
    }
    func filteredChatList(filter: String, folderId: Int32?, count: Int, cursor: TelegramReadChatCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        if filter == "folder" {
            guard let folderId else { return .single(emptyChatListPage) }
            return loomFolderPage(engine.peers.updatedChatListFilters(), folderId: folderId) { [self] predicate in
                liveChatList(group: .root, filterPredicate: predicate, count: count, cursor: cursor, visibility: visibility)
            }
        }
        if filter == "archived" { return liveChatList(group: .archive, filterPredicate: nil, count: count, cursor: cursor, visibility: visibility) }
        if filter == "all" { return liveChatList(group: .root, filterPredicate: nil, count: count, cursor: cursor, visibility: visibility) }
        let predicate = chatListPredicate(for: filter, includeArchive: false)
        return liveChatList(group: .root, filterPredicate: predicate, count: count, cursor: cursor, visibility: visibility)
    }
    func unreadSummary() -> AppValueSignal {
        engine.data.subscribe(EngineItem.Messages.TotalReadCounters()) |> map { counters in
            let allTags = EnginePeerSummaryCounterTags(rawValue: Int32.max), filteredMessages = counters.count(for: .filtered, in: .messages, with: allTags)
            let filteredChats = counters.count(for: .filtered, in: .chats, with: allTags), rawMessages = counters.count(for: .raw, in: .messages, with: allTags)
            let rawChats = counters.count(for: .raw, in: .chats, with: allTags)
            return [ "unreadMessages": project(filteredMessages), "unreadChats": project(filteredChats),
                "totalUnreadMessages": project(rawMessages), "totalUnreadChats": project(rawChats)]
        }
    }
    func peerUnread(_ peer: EnginePeer.Id) -> AppValueSignal {
        let counters = engine.data.subscribe(EngineItem.Messages.PeerReadCounters(id: peer)), unseen = unseenCounters(peer)
        return combineLatest(counters, unseen) |> map { read, stats in
            var dict: [String: Value] = ["peerId": project(peer), "unreadCount": project(read.count), "isMarkedUnread": .bool(read.markedUnread),
                "isUnread": .bool(read.isUnread), "isMuted": .bool(read.isMuted)]
            if case let .record(extra) = stats { for (k, v) in extra { dict[k] = v } }
            return .record(dict)
        }
    }
    func pinnedChatIds(group: EngineChatList.Group) -> AppValueSignal {
        engine.loomReadPinnedChatIds(group._asGroup()) |> distinctUntilChanged |> map { projectList($0, project) }
    }
    func messagesInRange(peerId: EnginePeer.Id, from: Int32, to: Int32, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        guard from <= to else {
            return .single(.record(["items": .list([]), "from": project(from), "to": project(to), "hasEarlier": false, "hasLater": false, "nextCursor": .null]))
        }
        let upperCutoff = cursor.map(messageIndex)
        let anchorIndex: EngineMessageHistoryAnchorIndex = .message(upperCutoff ?? EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max), timestamp: to))
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: anchorIndex, count: min(200, max(count * 2, 40)))
        |> map { view, _, _ in projectHistoryRange(view, from: from, to: to, count: count, upperCutoff: upperCutoff) }
    }
    func messagesForDay(peerId: EnginePeer.Id, date: TelegramReadDayDate, tzOffset: Int32, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        guard let range = date.timestampRange(tzOffset: tzOffset) else { return .single(.null) }
        return messagesInRange(peerId: peerId, from: range.from, to: range.to, count: count, cursor: cursor) |> map { addingField("date", .string(date.string), to: $0) }
    }
    public func messagesAround(peerId: EnginePeer.Id, messageId: EngineMessage.Id, count: Int) -> AppValueSignal {
        engine.loomReadStoredMessageIndex(messageId) |> map { $0 ?? EngineMessage.Index(id: messageId, timestamp: 0) } |> mapToSignal { [engine] index in
            engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: .message(index), count: count) |> map { view, _, _ in
                let window = projectHistoryWindow(view, count: count)
                return [ "anchorId": project(messageId), "items": .list(window.items), "hasEarlier": .bool(view.earlierId != nil),
                    "hasLater": .bool(view.laterId != nil), "earlierCursor": window.earlierCursor.map(Value.string) ?? .null,
                    "laterCursor": window.laterCursor.map(Value.string) ?? .null]
            }
        }
    }
    func taggedMessages(peerId: EnginePeer.Id, tag: EngineMessage.Tags, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        historyPage(location: .peer(peerId: peerId, threadId: nil), tag: .tag(tag), count: count, cursor: cursor)
    }
    func threadMessages(peerId: EnginePeer.Id, threadId: Int64, count: Int, cursor: TelegramReadMessageCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        visibleThreadRead(peerId: peerId, threadId: threadId, visibility: visibility) {
            self.historyPage(location: .peer(peerId: peerId, threadId: threadId), tag: nil, count: count, cursor: cursor)
        }
    }
    func threadInfo(peerId: EnginePeer.Id, threadId: Int64, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        visibleThreadRead(peerId: peerId, threadId: threadId, visibility: visibility) {
            self.engine.data.subscribe(EngineItem.Messages.ThreadInfo(peerId: peerId, threadId: threadId)) |> map { projectOptional($0, projectThreadData) }
        }
    }
    private func visibleThreadRead(peerId: EnginePeer.Id, threadId: Int64, visibility: LoomTelegramReadVisibility, read: @escaping () -> AppValueSignal) -> AppValueSignal {
        guard !visibility.isVisible(EnginePeer.Id(threadId)) else { return read() }
        if peerId == engine.account.peerId { return .single(.null) |> then(.never()) }
        return engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)) |> map { $0?._asPeer().isMonoForum == false }
        |> distinctUntilChanged |> mapToSignal { allowed in allowed ? read() : .single(.null) }
    }
    func mediaMessages(peerId: EnginePeer.Id, filter: String, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        let tag = messageTag(filter) ?? .photoOrVideo
        return historyPage(location: .peer(peerId: peerId, threadId: nil), tag: .tag(tag), count: count, cursor: cursor) |> map { addingField("filter", .string(filter), to: $0) }
    }
    func savedMessagesFiltered(tag: String?, count: Int, cursor: TelegramReadMessageCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let inputTag: EngineHistoryViewInputTag?
        if let tag {
            guard let reaction = parseReactionKey(tag) else { return .single(.null) }
            inputTag = .customTag(ReactionsMessageAttribute.messageTag(reaction: reaction), nil)
        } else { inputTag = nil }
        return historyPage(location: .peer(peerId: engine.account.peerId, threadId: nil), tag: inputTag, count: count, cursor: cursor) { message in
            guard !visibility.hiddenPeerIds.isEmpty else { return true }
            if let threadId = message.threadId, !visibility.isVisible(EnginePeer.Id(threadId)) { return false }
            if let source = message.forwardInfo?.sourceMessageId, !visibility.isVisible(source.peerId) { return false }
            if let source = message.forwardInfo?.source, !visibility.isVisible(source.id) { return false }
            return !message.attributes.contains { attribute in
                guard let source = attribute as? SourceReferenceMessageAttribute else { return false }
                return !visibility.isVisible(source.messageId.peerId)
            }
        }
    }
    private func historyPage(location: EngineChatLocationInput, tag: EngineHistoryViewInputTag?, count: Int,
                             cursor: TelegramReadMessageCursor?, isVisible: @escaping (EngineRawMessage) -> Bool = { _ in true }) -> AppValueSignal {
        let cutoff = cursor.map(messageIndex)
        let anchorIndex: EngineMessageHistoryAnchorIndex = cutoff.map(EngineMessageHistoryAnchorIndex.message) ?? .upperBound
        return engine.loomReadHistoryView(location, anchor: anchorIndex, count: cursor == nil ? count : min(200, count + 2), tag: tag)
        |> map { view, _, _ in projectHistoryPage(view, count: count, cutoff: cutoff, isVisible: isVisible) }
    }
    func mediaCounts(_ peerId: EnginePeer.Id) -> AppValueSignal {
        return engine.loomReadHistoryTagCounts(peerId: peerId, tags: mediaCountTags.map { $0.1 }) |> map { counts in
            var dict: [String: Value] = [:]
            for ((name, _), count) in zip(mediaCountTags, counts) { dict[name] = count.map { .int(Int($0)) } ?? .null }
            return .record(dict)
        }
    }
    func unseenCounters(_ peerId: EnginePeer.Id) -> AppValueSignal {
        let mentionKey = EngineMessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
        let reactionKey = EngineMessageCounterKey(peerId: peerId, threadId: nil, kind: .reaction)
        let pollKey = EngineMessageCounterKey(peerId: peerId, threadId: nil, kind: .pollVote)
        return engine.loomReadMessageCounterStats([mentionKey, reactionKey, pollKey]) |> map { stats in
            let mention = stats[mentionKey], reaction = stats[reactionKey], poll = stats[pollKey]
            return TelegramReadRecords.unseenCounters(
                unreadMentions: Int(mention?.count ?? 0), unreadReactions: Int(reaction?.count ?? 0), unreadPollVotes: Int(poll?.count ?? 0),
                firstMentionId: mention?.lowest.map { project(EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null,
                firstReactionId: reaction?.lowest.map { project(EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null,
                firstPollVoteId: poll?.lowest.map { project(EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null)
        }
    }
    func unseenCounterMessages(peerId: EnginePeer.Id, kind: EngineMessageCounterKind, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        let counterKey = EngineMessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
        return engine.loomReadMessageCounterPage(counterKey, cursorId: cursor?.messageId.id, count: count) |> map { messages, hasMore in
            let nextCursor = hasMore ? messages.last.flatMap(makeMessageCursor)?.string : nil
            return TelegramReadRecords.page(items: .list(messages.compactMap { project(EngineMessage($0)) }), hasEarlier: hasMore, hasLater: false, nextCursor: nextCursor)
        }
    }
    func messageByLink(_ link: TelegramReadMessageLink, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let resolvePeer: Signal<EnginePeer?, NoError>
        switch link.target {
        case let .channelId(channelId):
            let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(channelId))
            resolvePeer = engine.data.storedPeer(peerId)
        case let .username(username): resolvePeer = engine.peers.resolvePeerByNameOnce(username)
        }
        return resolvePeer |> mapToSignal { [engine] peer -> AppValueSignal in
            guard let peer, visibility.isVisible(peer.id) else { return .single(.null) }
            let targetId = EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: link.messageId)
            return engine.messages.loadChatMessage(targetId) |> `catch` { _ in .single(nil) } |> map { message in
                .record(["peer": project(peer), "message": message.map { project($0) } ?? .null, "threadId": link.threadId.map { .int(Int($0)) } ?? .null])
            }
        }
    }
    func translationAvailability(peerId: EnginePeer.Id?) -> AppValueSignal {
        let appConfig = engine.data.subscribe(EngineItem.Configuration.App())
        if let peerId {
            let view = engine.loomReadPeerView(peerId)
            return combineLatest(appConfig, view) |> map { config, peerView in projectTranslationAvailability(config: config, peerView: peerView) }
        }
        return appConfig |> map { config in projectTranslationAvailability(config: config, peerView: nil) }
    }
    func messageSummary(_ messageId: EngineMessage.Id) -> AppValueSignal {
        engine.data.subscribe(EngineItem.Messages.Message(id: messageId)) |> map { message in
            guard let message else { return .null }
            return projectMessageSummary(message)
        }
    }
    func legacySearchMessages(location: SearchMessagesLocation, query: String, count: Int32, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let results = engine.messages.searchMessages(location: location, query: query, state: nil, centerId: nil, limit: count) |> map { project($0.0) }
        guard case let .peer(peerId, _, _, _, _, _, _) = location else { return results }
        return searchWithVisibleTotal(results, peerId: peerId, visibility: visibility)
    }
    private func searchWithVisibleTotal(_ results: AppValueSignal, peerId: EnginePeer.Id?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        guard let peerId, !visibility.hiddenPeerIds.isEmpty else { return results }
        let showTotal = engine.loomReadMigratedPeer(peerId) |> map { $0.map(visibility.isVisible) ?? true }
        return combineLatest(results, showTotal) |> map { value, showTotal in
            showTotal ? value : addingField("totalCount", .null, to: value)
        }
    }
    private func filteredLocation(_ filter: String, _ peerId: EnginePeer.Id?, _ from: EnginePeer.Id?, _ min: Int32?, _ max: Int32?, _ scope: String, _ folder: Int32?) -> SearchMessagesLocation {
        let tags = messageTag(filter)
        if let peerId { return .peer(peerId: peerId, fromId: from, tags: tags, reactions: nil, threadId: nil, minDate: min, maxDate: max) }
        return .general(scope: searchMessagesScope(scope), groupId: nil, tags: tags, minDate: min, maxDate: max, folderId: folder, communityId: nil)
    }
    func searchMessagesFiltered(query: String, filter: String, peerId: EnginePeer.Id?, fromPeerId: EnginePeer.Id?, minDate: Int32?, maxDate: Int32?, scope: String, folderId: Int32?,
        count: Int32, cursor: String?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let location = filteredLocation(filter, peerId, fromPeerId, minDate, maxDate, scope, folderId)
        let results = searchPage(.messages(location: location, query: query), cursor) { [engine] in
            engine.messages.searchMessages(location: location, query: query, state: $0, centerId: nil, limit: count)
        }
        return searchWithVisibleTotal(results, peerId: peerId, visibility: visibility)
    }
    func searchHashtagPaginated(hashtag: String, peerId: EnginePeer.Id?, count: Int32, cursor: String?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let cleaned = hashtag.hasPrefix("#") ? String(hashtag.dropFirst()) : hashtag
        if let peerId {
            return searchMessagesFiltered(query: "#" + cleaned, filter: "all", peerId: peerId, fromPeerId: nil,
                minDate: nil, maxDate: nil, scope: "everywhere", folderId: nil, count: count, cursor: cursor, visibility: visibility)
        }
        return searchPage(.hashtag(cleaned), cursor) { [engine] in engine.messages.searchHashtagPosts(hashtag: cleaned, state: $0, limit: count) }
    }
    private func searchPage(_ key: SearchCursorKey, _ cursor: String?, _ search: (SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError>) -> AppValueSignal {
        let last = searchCursors.entry(for: cursor, key: key)
        guard cursor == nil || last != nil else { return .single(["messages": .list([]), "totalCount": .null, "isComplete": .bool(true), "nextCursor": .null]) }
        return search(last?.state) |> map { [searchCursors] result, state in
            let token = result.completed ? nil : searchCursors.store((key, state, Set(result.messages.map(\.id))))
            return [ "messages": projectSearchMessages(result.messages.filter { last?.shown.contains($0.id) != true }), "totalCount": project(result.totalCount),
                "isComplete": .bool(result.completed), "nextCursor": token.map(Value.string) ?? .null]
        }
    }
    func unseenReplyMessages(peerId: EnginePeer.Id, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        return historyPage(location: .peer(peerId: peerId, threadId: nil), tag: nil, count: count, cursor: cursor) { [selfPeerId = engine.account.peerId] message in
            guard message.flags.contains(.Incoming), let reply = replyAttribute(of: message) else { return false }
            if let parent = message.associatedMessages[reply.messageId] { return parent.author?.id == selfPeerId || !parent.flags.contains(.Incoming) }
            return true
        }
    }
    func searchMessagesCountFiltered(query: String, filter: String, peerId: EnginePeer.Id?, fromPeerId: EnginePeer.Id?,
                                     minDate: Int32?, maxDate: Int32?, scope: String, folderId: Int32?) -> Signal<Int?, NoError> {
        let location = filteredLocation(filter, peerId, fromPeerId, minDate, maxDate, scope, folderId)
        return engine.messages.getSearchMessageCount(location: location, query: query)
    }
    func searchLocalChats(query: String, scope: String) -> Signal<[EngineRenderedPeer], NoError> {
        engine.contacts.searchLocalPeers(query: query, scope: searchMessagesScope(scope), predicate: nil)
    }
    func searchGifsPaginated(query: String, cursor: String?) -> AppValueSignal {
        engine.gifSearchPage(query: query, cursor: cursor) |> map { collection in
            guard let collection else { return .record(["items": .list([]), "nextCursor": .null]) }
            return projectGifSearchResults(collection)
        }
    }
    func peerInfo(_ peerId: EnginePeer.Id) -> AppValueSignal { engine.loomReadPeerView(peerId) |> map { view in projectPeerInfo(view) } }
    func commonChats(peerId: EnginePeer.Id, count: Int) -> AppValueSignal {
        return loomContextState(GroupsInCommonContext(account: engine.account, peerId: peerId), \.state) |> map { state in
            let isLoading: Bool, canLoadMore: Bool
            switch state.dataState {
            case .loading: (isLoading, canLoadMore) = (true, false)
            case let .ready(more): (isLoading, canLoadMore) = (false, more)
            }
            let peers = state.peers.prefix(count).compactMap { $0.peer.map { project(EnginePeer($0)) } }.filter { $0 != .null }
            return [ "peers": .list(peers), "count": state.count.map(Value.int) ?? .null, "isLoading": .bool(isLoading), "canLoadMore": .bool(canLoadMore)]
        }
    }
    func peerMembers(peerId: EnginePeer.Id, filter: String, query: String?, offset: Int32, count: Int32) -> AppValueSignal {
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            let category = channelMembersCategory(filter: filter, query: query)
            return engine.peers.channelMembers(peerId: peerId, category: category, offset: offset, limit: count, hash: 0) |> map { participants in
                guard let participants else { return .record(["items": .list([]), "hasMore": false, "nextOffset": .null]) }
                let items = participants.prefix(Int(count)).compactMap(projectChannelMember), hasMore = participants.count >= Int(count)
                return ["items": .list(items), "hasMore": .bool(hasMore), "nextOffset": hasMore ? .int(Int(offset) + items.count) : .null]
            }
        }
        return engine.loomReadStoredGroupParticipants(peerId) |> map { participants in
            guard let participants else { return .record(["items": .list([]), "hasMore": false, "nextOffset": .null]) }
            let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            var matched: [Value] = []
            for (participant, peer, seen) in participants {
                let role: String, rank: String?, joinedAt: Int?
                switch participant {
                case let .creator(_, r): (role, rank, joinedAt) = ("creator", r, nil)
                case let .admin(_, _, at, r): (role, rank, joinedAt) = ("admin", r, Int(at))
                case let .member(_, _, at, r): (role, rank, joinedAt) = ("member", r, Int(at))
                }
                if filter == "admins" && role != "creator" && role != "admin" { continue }
                if filter == "bots", case let .user(user) = peer, user.botInfo == nil { continue }
                if filter == "restricted" || filter == "banned" { continue }
                let peerRecord = project(peer)
                guard peerRecord != .null else { continue }
                if !needle.isEmpty {
                    let title: String = if case let .record(fields) = peerRecord { (fields["title"]?.asString ?? "").lowercased() } else { "" }
                    let username = (peer.addressName ?? "").lowercased()
                    if !title.contains(needle) && !username.contains(needle) { continue }
                }
                let presence = seen.map(projectPresence) ?? .null
                matched.append(TelegramReadRecords.member(peer: peerRecord, role: role, rank: rank, joinedAt: joinedAt, presence: presence))
            }
            let start = min(Int(offset), matched.count), end = min(start + Int(count), matched.count), page = Array(matched[start..<end])
            let hasMore = end < matched.count
            return ["items": .list(page), "hasMore": .bool(hasMore), "nextOffset": hasMore ? .int(end) : .null]
        }
    }
    func orderedMediaList(listId: Int32) -> AppValueSignal {
        engine.loomReadOrderedMedia(listId: listId) |> map { projectList($0) { project($0.media) } }
    }
    func featuredStickerPacks() -> AppValueSignal {
        engine.loomReadFeaturedStickerPacks() |> map { packs in
            let items: [Value] = packs.map { item in ["pack": project(item.info), "items": projectList(item.topItems, project), "unread": .bool(item.unread)] }
            return .list(items)
        }
    }
    func peerActiveStories(_ peerId: EnginePeer.Id) -> AppValueSignal {
        engine.loomReadActiveStories(peerId) |> map { items, maxReadId in ["peerId": project(peerId), "maxReadId": project(maxReadId), "items": .list(items.map(project))] }
    }
    func peerStoryList(peerId: EnginePeer.Id, isArchived: Bool) -> AppValueSignal {
        let context = PeerStoryListContext(account: engine.account, peerId: peerId, isArchived: isArchived, folderId: nil)
        return loomContextState(context, \.state) |> map { state in
            ["items": projectList(state.items.map(\.storyItem), project), "totalCount": project(state.totalCount),
                "isLoading": .bool(state.isLoading), "hasMore": .bool(state.loadMoreToken != nil)]
        }
    }
    func starsBalance() -> AppValueSignal {
        return loomContextState(engine.payments.peerStarsContext(), \.state) |> map { state in
            guard let state else { return TelegramReadRecords.starsBalance(amount: "0", nanos: 0, isPending: false, isLoading: true) }
            return TelegramReadRecords.starsBalance(amount: String(state.balance.value), nanos: Int(state.balance.nanos),
                isPending: state.flags.contains(.isPendingBalance), isLoading: state.isLoading)
        }
    }
    func starsTransactions(direction: String, cursor: String?, count: Int, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let mode: StarsTransactionsContext.Mode = switch direction {
        case "incoming": .incoming
        case "outgoing": .outgoing
        default: .all
        }
        let txContext = engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: engine.account.peerId, ton: false), mode: mode)
        let offset = cursor.flatMap { $0.hasPrefix("stx:") ? Int($0.dropFirst(4)) : nil } ?? 0
        let states = txContext.state |> map { state in
            let visible = state.transactions.filter { tx in
                if case let .peer(peer) = tx.peer { return visibility.isVisible(peer.id) }
                return true
            }
            return (rows: visible, isLoading: state.isLoading, canLoadMore: state.canLoadMore)
        }
        return loomFilledRows(states, offset: offset, count: count, loadMore: txContext.loadMore) |> map { visible, canLoadMore in
            let start = min(offset, visible.count), end = min(start + count, visible.count)
            let page = start < end ? visible[start..<end].map(projectStarsTransaction) : [], hasMore = end < visible.count || canLoadMore
            return [ "items": .list(page), "nextCursor": hasMore ? .string("stx:\(end)") : .null, "hasMore": .bool(hasMore)]
        }
    }
    func peerProfileGifts(peerId: EnginePeer.Id, filter: String, sort: String, count: Int32) -> AppValueSignal {
        let filters = profileGiftFilter(filter), sorting: ProfileGiftsContext.Sorting = sort == "value" ? .value : .date
        let context = ProfileGiftsContext(account: engine.account, peerId: peerId, collectionId: nil, sorting: sorting, filter: filters, limit: count)
        return loomContextState(context, \.state) |> map { state in
            let isLoading: Bool, hasMore: Bool
            switch state.dataState {
            case .loading: (isLoading, hasMore) = (true, false)
            case let .ready(canLoadMore, _): (isLoading, hasMore) = (false, canLoadMore)
            }
            let items = state.filteredGifts.prefix(Int(count)).map(projectProfileGift)
            return [ "items": .list(items), "count": state.count.map { .int(Int($0)) } ?? .null, "isLoading": .bool(isLoading), "hasMore": .bool(hasMore)]
        }
    }
    func peerGiftCount(_ peerId: EnginePeer.Id) -> Signal<Int?, NoError> {
        engine.loomReadPeerView(peerId) |> map { view in
            if let userData = view.cachedData as? CachedUserData { return userData.starGiftsCount.map(Int.init) }
            if let channelData = view.cachedData as? CachedChannelData { return channelData.starGiftsCount.map(Int.init) }
            return nil
        } |> distinctUntilChanged
    }
    func callHistory(scope: String, count: Int, cursor: TelegramReadMessageCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let engineScope: EngineCallList.Scope = scope == "missed" ? .missed : .all, anchor = cursor.map(messageIndex) ?? EngineMessage.Index.absoluteUpperBound()
        return engine.messages.callList(scope: engineScope, index: anchor, itemCount: count) |> map { list in
            let calls = list.items.compactMap { item -> (EngineMessage, [EngineMessage])? in
                guard case let .message(message, group) = item, visibility.isVisible(message) else { return nil }
                return (message, group.filter(visibility.isVisible))
            }
            let page = calls.prefix(count), items = page.compactMap { projectCallItem(message: $0.0, group: $0.1) }
            let nextCursor = list.hasEarlier ? page.last.flatMap { makeMessageCursor($0.0._asMessage()) }?.string : nil
            return TelegramReadRecords.page(items: .list(items), hasEarlier: list.hasEarlier, hasLater: list.hasLater, nextCursor: nextCursor)
        }
    }
    func canViewStats(_ peerId: EnginePeer.Id) -> AppValueSignal {
        engine.loomReadPeerView(peerId) |> map { view in
            let peer = view.peers[peerId], channel = peer as? TelegramChannel, cached = view.cachedData as? CachedChannelData
            let canView = cached?.flags.contains(.canViewStats) ?? false, isCreator = channel?.flags.contains(.isCreator) ?? false
            let isAdmin = isCreator || channel?.adminRights != nil
            let isBroadcast: Bool = if case .broadcast = channel?.info { true } else { false }
            let isGroup: Bool = if case .group = channel?.info { true } else { false }
            return ["peerId": project(peerId), "canViewStats": .bool(canView), "isChannel": .bool(isBroadcast), "isGroup": .bool(isGroup),
                "isAdmin": .bool(isAdmin), "isCreator": .bool(isCreator)]
        }
    }
    private func stats(_ id: EnginePeer.Id, broadcast: Bool? = nil, load: @escaping (TelegramEngine) -> AppValueSignal) -> AppValueSignal {
        engine.loomReadPeerView(id) |> map { view -> Bool in
            guard (view.cachedData as? CachedChannelData)?.flags.contains(.canViewStats) == true else { return false }
            guard let broadcast else { return true }
            guard let channel = view.peers[id] as? TelegramChannel else { return false }
            if case .broadcast = channel.info { return broadcast }
            return !broadcast
        } |> distinctUntilChanged |> mapToSignal { [engine] in $0 ? load(engine) : .single(.null) }
    }
    func channelStats(_ peerId: EnginePeer.Id) -> AppValueSignal {
        stats(peerId, broadcast: true) { loomContextState($0.loomReadChannelStatsContext(peerId), \.state) |> map { projectOptional($0.stats, projectChannelStats) } }
    }
    func groupStats(_ peerId: EnginePeer.Id) -> AppValueSignal {
        stats(peerId, broadcast: false) { loomContextState($0.loomReadGroupStatsContext(peerId), \.state) |> map { projectOptional($0.stats, projectGroupStats) } }
    }
    func messageStats(_ messageId: EngineMessage.Id) -> AppValueSignal {
        stats(messageId.peerId) { loomContextState(MessageStatsContext(account: $0.account, messageId: messageId), \.state) |> map { projectOptional($0.stats, projectMessageStats) } }
    }
}

private func addingField(_ key: String, _ fieldValue: Value, to value: Value) -> Value {
    guard case var .record(fields) = value else { return value }
    fields[key] = fieldValue
    return .record(fields)
}

private func replyAttribute(of message: EngineRawMessage) -> ReplyMessageAttribute? {
    message.attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first
}

private extension NSLocking {
    func synchronized<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}

private final class TelegramReadVisibilityGate {
    private let lock = NSRecursiveLock()
    private var generation: UInt64? = 0
    private func sync<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    func advance() -> UInt64? { sync { generation = generation.map { $0 &+ 1 }; return generation } }
    func isCurrent(_ generation: UInt64) -> Bool { sync { self.generation == generation } }
    func perform(_ generation: UInt64, _ action: () -> Void) { sync { if self.generation == generation { action() } } }
    func cancel() { sync { generation = nil } }
}

private enum SearchCursorKey: Equatable { case messages(location: SearchMessagesLocation, query: String), hashtag(String) }

public final class SearchCursorStore {
    fileprivate typealias Entry = (key: SearchCursorKey, state: SearchMessagesState, shown: Set<EngineMessage.Id>)
    private let entries = Atomic<[(token: String, entry: Entry)]>(value: [])
    private let capacity = 32
    public init() {}
    fileprivate func store(_ entry: Entry) -> String {
        let token = "s:\(UUID().uuidString)"
        _ = entries.modify { $0.suffix(capacity - 1) + [(token, entry)] }
        return token
    }
    fileprivate func entry(for token: String?, key: SearchCursorKey) -> Entry? {
        entries.with { $0.first { $0.token == token && $0.entry.key == key }?.entry }
    }
}
public func peerID(_ id: TelegramReadPeerID) -> EnginePeer.Id { EnginePeer.Id(namespace: ._internalFromInt32Value(id.namespace), id: ._internalFromInt64Value(id.id)) }
public func messageID(_ id: TelegramReadMessageID) -> EngineMessage.Id { EngineMessage.Id(peerId: peerID(id.peer), namespace: id.namespace, id: id.id) }
func loomContextState<Context, T, E>(_ context: Context, _ state: KeyPath<Context, Signal<T, E>>) -> Signal<T, E> {
    context[keyPath: state] |> afterDisposed { withExtendedLifetime(context) {} }
}
func mediaID(_ id: TelegramReadMediaID) -> EngineMedia.Id { EngineMedia.Id(namespace: id.namespace, id: id.id) }
func messageIndex(_ cursor: TelegramReadMessageCursor) -> EngineMessage.Index { EngineMessage.Index(id: messageID(cursor.messageId), timestamp: cursor.timestamp) }
func chatListIndex(_ cursor: TelegramReadChatCursor) -> EngineChatListIndex {
    let peer = peerID(cursor.peer), msgId = EngineMessage.Id(peerId: peer, namespace: cursor.messageNamespace, id: cursor.messageId)
    let messageIdx = EngineMessage.Index(id: msgId, timestamp: cursor.timestamp)
    return EngineChatListIndex(pinningIndex: cursor.pinIndex.flatMap(UInt16.init(exactly:)), messageIndex: messageIdx)
}
func makeMessageCursor(_ entry: EngineRawMessageHistoryEntry) -> TelegramReadMessageCursor? { makeMessageCursor(entry.message) }
func makeMessageCursor(_ message: EngineRawMessage) -> TelegramReadMessageCursor? {
    guard let msg = readMessageId(message.id) else { return nil }
    return TelegramReadMessageCursor(messageId: msg, timestamp: message.timestamp)
}
private let installedPackShape = LoomShape.builder(["installed", "pack", "preview"]), installedPacksPageShape = LoomShape.builder(["items", "packs"])
func installedPacksPage<Packs: Sequence>(_ packs: Packs, matching needle: String) -> Value where Packs.Element == StickerPackCollectionInfo {
    var matching: [Value] = []
    if needle.isEmpty { matching.reserveCapacity(min(packs.underestimatedCount, 200)) }
    for info in packs {
        if !needle.isEmpty && !info.title.lowercased().contains(needle) && !info.shortName.lowercased().contains(needle) { continue }
        matching.append(installedPackShape.make([true, project(info), .null]))
        if matching.count == 200 { break }
    }
    return installedPacksPageShape.make([.list([]), .list(matching)])
}
func localChannelIds(root: [EngineChatListEntry], archive: [EngineChatListEntry]) -> [EnginePeer.Id] {
    let capacity = root.count + archive.count
    var seen = Set<EnginePeer.Id>(minimumCapacity: capacity), ids: [EnginePeer.Id] = []
    ids.reserveCapacity(capacity)
    func append(_ entries: [EngineChatListEntry]) {
        for entry in entries.reversed() {
            guard case let .MessageEntry(data) = entry else { continue }
            let id = data.index.messageIndex.id.peerId
            if seen.insert(id).inserted { ids.append(id) }
        }
    }
    append(root)
    append(archive)
    return ids
}
func projectUnreadPage(_ collected: [EngineRawMessage], count: Int, hasLater: Bool) -> Value {
    let page = collected.prefix(count), hasMore = collected.count > count, nextCursor = hasMore ? page.last.flatMap(makeMessageCursor)?.string : nil
    return TelegramReadRecords.page(items: projectMessages(page), hasEarlier: hasMore, hasLater: hasLater, nextCursor: nextCursor)
}

private final class RecentTextHistory {
    let peer: EnginePeer.Id
    let disposable = MetaDisposable()
    var completed = false
    var entries: [EngineRawMessageHistoryEntry]?
    init(_ peer: EnginePeer.Id) { self.peer = peer }
    func replace(_ next: [EngineRawMessageHistoryEntry]) -> Bool {
        if let entries, entries.count == next.count {
            for index in next.indices where entries[index].message !== next[index].message || entries[index].isRead != next[index].isRead {
                self.entries = next
                return true
            }
            return false
        }
        entries = next
        return true
    }
}
func loomFilledRows<Row>(_ states: Signal<(rows: [Row], isLoading: Bool, canLoadMore: Bool), NoError>, offset: Int, count: Int,
                         loadMore: @escaping () -> Void) -> Signal<([Row], Bool), NoError> {
    states |> filter { state in
        if state.isLoading { return false }
        if state.rows.count - count >= offset || !state.canLoadMore { return true }
        loadMore()
        return false
    } |> take(1) |> map { ($0.rows, $0.canLoadMore) }
}
func recentTextPages(_ peers: Signal<[EnginePeer.Id], NoError>, count: Int, visibility: LoomTelegramReadVisibility,
                     read: @escaping (EnginePeer.Id) -> Signal<[EngineRawMessageHistoryEntry], NoError>) -> AppValueSignal {
    Signal { subscriber in
        let lock = NSLock()
        var histories: [RecentTextHistory] = [], selectionCompleted = false, disposed = false, revision: UInt64 = 0
        func publish(_ history: RecentTextHistory? = nil, entries: [EngineRawMessageHistoryEntry] = []) {
            let work: (version: UInt64, snapshot: [[EngineRawMessageHistoryEntry]])? = lock.synchronized {
                if let history, !histories.contains(where: { $0 === history }) || !history.replace(entries) { return nil }
                guard !disposed, histories.allSatisfy({ $0.entries != nil }) else { return nil }
                revision &+= 1
                return (revision, histories.map { $0.entries ?? [] })
            }
            guard let work else { return }
            let page = recentTextPage(work.snapshot, count: count, visibility: visibility)
            if lock.synchronized({ !disposed && revision == work.version }) { subscriber.putNext(page) }
        }
        func finish(_ history: RecentTextHistory?) {
            let done = lock.synchronized {
                if let history { history.completed = true } else { selectionCompleted = true }
                return !disposed && selectionCompleted && histories.allSatisfy { $0.completed }
            }
            if done { subscriber.putCompletion() }
        }
        let selection = (peers |> distinctUntilChanged).start(next: { ids in
            let diff: (removed: [RecentTextHistory], added: [RecentTextHistory])? = lock.synchronized {
                guard !disposed else { return nil }
                revision &+= 1
                var removed = histories, added: [RecentTextHistory] = []
                histories = ids.map { id in
                    if let index = removed.firstIndex(where: { $0.peer == id }) { return removed.remove(at: index) }
                    let history = RecentTextHistory(id)
                    added.append(history)
                    return history
                }
                return (removed, added)
            }
            guard let diff else { return }
            for history in diff.removed { history.disposable.dispose() }
            if diff.added.isEmpty { publish() }
            for history in diff.added where lock.synchronized({ histories.contains { $0 === history } }) {
                history.disposable.set(read(history.peer).start(next: { entries in publish(history, entries: entries) }, completed: { finish(history) }))
            }
        }, completed: { finish(nil) })
        return ActionDisposable {
            let removed = lock.synchronized {
                disposed = true
                let removed = histories
                histories.removeAll()
                return removed
            }
            selection.dispose()
            for history in removed { history.disposable.dispose() }
        }
    }
}
func recentTextPage(_ histories: [[EngineRawMessageHistoryEntry]], count: Int, visibility: LoomTelegramReadVisibility) -> Value {
    let limit = min(count, 200)
    guard limit > 0 else { return .list([]) }
    var projection = MessagePageProjection(), page: [Value] = []
    page.reserveCapacity(limit)
    let whitespace = CharacterSet.whitespacesAndNewlines
    var entries: [(message: EngineRawMessage, isRead: Bool)] = []
    entries.reserveCapacity(histories.reduce(0) { $0 + $1.count })
    for history in histories { for entry in history { entries.append((entry.message, entry.isRead)) } }
    entries.sort { $0.message.index > $1.message.index }
    for entry in entries {
        guard visibility.isVisible(entry.message), entry.message.text.unicodeScalars.contains(where: { scalar in
                  switch scalar.value {
                  case 9...13, 32: return false
                  case 0...127: return true
                  default: return !whitespace.contains(scalar)
                  }
              }) else { continue }
        let record = projection.value(entry.message, isRead: entry.isRead)
        guard record != .null else { continue }
        page.append(record)
        if page.count == limit { break }
    }
    return .list(page)
}
private let historyPageShape = LoomShape.builder(["hasEarlier", "hasLater", "items", "nextCursor"])
func projectHistoryPage(_ view: EngineRawMessageHistoryView, count: Int, cutoff: EngineMessage.Index?, isVisible: (EngineRawMessage) -> Bool) -> Value {
    let page = historyPageContents(view, count: count, cutoff: cutoff, isVisible: isVisible)
    return historyPageShape.make([.bool(page.hasEarlier), .bool(view.laterId != nil), .list(page.items), page.nextCursor.map(Value.string) ?? .null])
}
func projectHistoryRange(_ view: EngineRawMessageHistoryView, from: Int32, to: Int32, count: Int, upperCutoff: EngineMessage.Index?) -> Value {
    let page = historyPageContents(view, count: count, cutoff: upperCutoff) { message in message.timestamp >= from && message.timestamp <= to }
    return [ "items": .list(page.items), "from": project(from), "to": project(to), "hasEarlier": .bool(page.hasEarlier),
        "hasLater": .bool(view.laterId != nil), "nextCursor": page.nextCursor.map(Value.string) ?? .null]
}
private func historyPageContents(_ view: EngineRawMessageHistoryView, count: Int, cutoff: EngineMessage.Index?,
                                 isVisible: (EngineRawMessage) -> Bool) -> (items: [Value], hasEarlier: Bool, nextCursor: String?) {
    var page = MessagePageProjection()
    let readStates = view.transientReadStates ?? view.fixedReadStates
    var items: [Value] = [], hasEarlier = view.earlierId != nil, last: EngineRawMessage?
    for entry in view.entries.reversed() {
        if hasEarlier && items.count == count { break }
        if let cutoff, entry.index >= cutoff { continue }
        guard isVisible(entry.message) else { continue }
        if items.count == count {
            hasEarlier = true
            break
        }
        if items.isEmpty { items.reserveCapacity(min(view.entries.count, count)) }
        items.append(page.value(appReadEntry(entry, readStates: readStates)))
        last = entry.message
    }
    let nextCursor = hasEarlier ? last.flatMap(makeMessageCursor)?.string : nil
    return (items, hasEarlier, nextCursor)
}
private func appReadEntry(_ entry: EngineRawMessageHistoryEntry, readStates: EngineMessageHistoryViewReadState?) -> EngineRawMessageHistoryEntry {
    guard case let .peer(states)? = readStates, entry.message.flags.contains(.Incoming), let state = states[entry.message.id.peerId] else { return entry }
    let isRead = state.isIncomingMessageIndexRead(entry.message.index)
    guard isRead != entry.isRead else { return entry }
    return EngineRawMessageHistoryEntry(message: entry.message, isRead: isRead, location: entry.location, monthLocation: entry.monthLocation, attributes: entry.attributes)
}
func historyWindowEntries(_ view: EngineRawMessageHistoryView, count: Int) -> ReversedCollection<ArraySlice<EngineRawMessageHistoryEntry>> { view.entries.suffix(count).reversed() }
func latestReadEntries(_ view: EngineRawMessageHistoryView, count: Int) -> [EngineRawMessageHistoryEntry] {
    let entries = historyWindowEntries(view, count: count)
    guard let readStates = view.transientReadStates ?? view.fixedReadStates else { return Array(entries) }
    return entries.map { appReadEntry($0, readStates: readStates) }
}
func projectHistoryWindow(_ view: EngineRawMessageHistoryView, count: Int) -> (items: [Value], earlierCursor: String?, laterCursor: String?) {
    let entries = historyWindowEntries(view, count: count), earlier = view.earlierId != nil ? entries.last.flatMap(makeMessageCursor)?.string : nil
    let later = view.laterId != nil ? entries.first.flatMap(makeMessageCursor)?.string : nil, readStates = view.transientReadStates ?? view.fixedReadStates
    var page = MessagePageProjection()
    let items = entries.map { page.value(appReadEntry($0, readStates: readStates)) }
    return (items, earlier, later)
}
func unreadOnlyPredicate(_ base: EngineChatListFilterPredicate, includeMuted: Bool) -> EngineChatListFilterPredicate {
    var predicate = base
    let include = base.include
    predicate.include = { peer, isMuted, isUnread, isContact, counter in
        guard isUnread, includeMuted || !isMuted else { return false }
        return include(peer, isMuted, isUnread, isContact, counter)
    }
    return predicate
}

struct LoomUnreadChat: Equatable { let peerId: EnginePeer.Id, topIndex: EngineMessage.Index, unreadCount: Int32, isForum: Bool }
func makeChatCursor(_ data: EngineChatListEntry.MessageEntryData) -> TelegramReadChatCursor? {
    guard let readPeer = readPeerId(data.index.messageIndex.id.peerId) else { return nil }
    return TelegramReadChatCursor(peer: readPeer, pinIndex: data.index.pinningIndex.map(Int32.init), messageNamespace: data.index.messageIndex.id.namespace,
        messageId: data.index.messageIndex.id.id, timestamp: data.index.messageIndex.timestamp)
}
func chatGroup(_ name: String) -> EngineChatList.Group { name == "archive" ? .archive : .root }
func searchLocation(_ peer: TelegramReadPeerID?) -> SearchMessagesLocation {
    if let peer { return .peer(peerId: peerID(peer), fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil) }
    return .general(scope: .everywhere, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
}
private func matchesRankedSearchTag(_ message: EngineRawMessage, tag: EngineMessage.Tags) -> Bool {
    let tags = message.tags
    if tags.contains(tag) { return true }
    switch tag {
    case .photoOrVideo: return tags.contains(.photo) || tags.contains(.video)
    case .voiceOrInstantVideo: return tags.contains(.voice) || tags.contains(.roundVideo)
    case .voice: return message.media.contains { ($0 as? TelegramMediaFile)?.isVoice == true }
    case .roundVideo: return message.media.contains { ($0 as? TelegramMediaFile)?.isInstantVideo == true }
    case .webPage: return message.media.contains { $0 is TelegramMediaWebpage } || message.text.contains("http://") || message.text.contains("https://")
    default: return false
    }
}
func analyticsSamples(_ messages: [EngineRawMessage], peerId: EnginePeer.Id) -> [TelegramAnalyticsSample] {
    guard !messages.isEmpty else { return [] }
    let peerKey = telegramReadPeerKey(peerId)
    var samples: [TelegramAnalyticsSample] = []
    samples.reserveCapacity(messages.count)
    var lastAuthor: (peer: EngineRawPeer, id: String, title: String)?
    for message in messages {
        let authorId: String?, authorTitle: String
        if let peer = message.author {
            if let lastAuthor, lastAuthor.peer === peer { (authorId, authorTitle) = (lastAuthor.id, lastAuthor.title) } else {
                let id = telegramReadPeerKey(peer.id)
                authorId = id
                authorTitle = PeerDisplayRule.named(peer, phone: false)
                lastAuthor = (peer, id, authorTitle)
            }
        } else { (authorId, authorTitle) = (nil, "Member") }
        var kinds: [String] = [], hasLink = false
        for media in message.media {
            if media is TelegramMediaImage { kinds.append("photo") }
            else if let file = media as? TelegramMediaFile {
                if file.isVoice { kinds.append("voice") }
                else if file.isMusic { kinds.append("music") }
                else if file.isAnimated { kinds.append("gif") }
                else if file.isVideo { kinds.append("video") }
                else if file.isSticker { kinds.append("sticker") } else { kinds.append("file") }
            } else if media is TelegramMediaPoll { kinds.append("poll") }
            else if media is TelegramMediaWebpage { hasLink = true }
        }
        samples.append(TelegramAnalyticsSample(id: project(message.id).text, peerId: peerKey, authorId: authorId, authorTitle: authorTitle, text: message.text,
            timestamp: Int(message.timestamp), mediaKinds: kinds, hasLink: hasLink))
    }
    return samples
}
@inline(__always)
private func scheduleMessageRead<Prepared>(on queue: DispatchQueue, completion: @escaping (Value) -> Void,
                                           prepare: @escaping () -> Prepared, compute: @escaping (Prepared) -> Value) -> Disposable {
    let reply = Atomic<((Value) -> Void)?>(value: completion)
    let pending = Atomic<(() -> Void)?>(value: {
        let prepared = prepare()
        guard reply.with({ $0 != nil }) else { return }
        let result = compute(prepared)
        reply.swap(nil)?(result)
    })
    queue.async { pending.swap(nil)?() }
    return ActionDisposable {
        _ = reply.swap(nil)
        _ = pending.swap(nil)
    }
}
func analyzeMessages(_ messages: [EngineRawMessage], peerId: EnginePeer.Id, from: Int32?, to: Int32?, maxMessages: Int, topWordsLimit: Int,
                     queue: DispatchQueue = .global(qos: .userInitiated), completion: @escaping (Value) -> Void) -> Disposable {
    scheduleMessageRead(on: queue, completion: completion, prepare: { analyticsSamples(messages, peerId: peerId) }) { samples in
        TelegramMessageAnalyticsEngine.computeSync(
            peerId: telegramReadPeerKey(peerId), samples: samples, from: from.map(Int.init), to: to.map(Int.init), maxMessages: maxMessages, topWordsLimit: topWordsLimit)
    }
}
func rankedSearchDocuments(_ messages: [EngineRawMessage], allowedPeers: Set<EnginePeer.Id>?, filter: String,
                           visibility: LoomTelegramReadVisibility, project: @escaping (EngineRawMessage, Value) -> Value) -> [TelegramSearchDocument] {
    let tag = messageTag(filter)
    var docs: [TelegramSearchDocument] = [], previousPeerId: EnginePeer.Id?, peerKey = ""
    for msg in messages where visibility.isVisible(msg.id.peerId) {
        if let tag, !matchesRankedSearchTag(msg, tag: tag) { continue }
        if previousPeerId != msg.id.peerId {
            if let allowedPeers, !allowedPeers.contains(msg.id.peerId) { continue }
            (peerKey, previousPeerId) = (telegramReadPeerKey(msg.id.peerId), msg.id.peerId)
        }
        let chatTitle = msg.peers[msg.id.peerId]?.debugDisplayTitle ?? peerKey, id = readMessageId(msg.id)
        if docs.isEmpty && allowedPeers == nil && tag == nil { docs.reserveCapacity(messages.count) }
        docs.append(TelegramSearchDocument(
            peerId: peerKey, chatTitle: chatTitle, readId: id, text: msg.text, timestamp: Int(msg.timestamp), projectMessage: { project(msg, $0) }))
    }
    return docs
}
@discardableResult
func rankMessages(_ messages: [EngineRawMessage], query: String, allowedPeers: Set<EnginePeer.Id>?, filter: String,
                  minDate: Int32?, maxDate: Int32?, count: Int, offset: Int, visibility: LoomTelegramReadVisibility,
                  queue: DispatchQueue = .global(qos: .userInitiated), completion: @escaping (Value) -> Void) -> Disposable {
    scheduleMessageRead(on: queue, completion: completion, prepare: {
        var projection = MessagePageProjection()
        return rankedSearchDocuments(messages, allowedPeers: allowedPeers, filter: filter, visibility: visibility) { projection.value($0, id: $1) }
    }) { docs in
        TelegramRankedSearchEngine.searchSync(
            query: query, documents: docs, minDate: minDate.map(Int.init), maxDate: maxDate.map(Int.init), count: count, offset: offset)
    }
}
private let mediaCountTags: [(String, EngineMessage.Tags)] = [
    ("media", .photoOrVideo), ("photos", .photo), ("videos", .video), ("files", .file), ("music", .music),
    ("links", .webPage), ("voice", .voice), ("roundVideos", .roundVideo), ("voiceOrVideo", .voiceOrInstantVideo),
    ("gifs", .gif), ("polls", .polls), ("pinned", .pinned),
]
private let messageTagsByName = Dictionary(uniqueKeysWithValues: mediaCountTags + [("liveLocations", .liveLocation)])
func messageTag(_ filter: String) -> EngineMessage.Tags? { messageTagsByName[filter] }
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
    if name == "limited" { return [.limitedUpgradable, .limitedNonUpgradable] }
    return LoomAppDataAccountBackend.filters[name] ?? .All
}
func parseReactionKey(_ raw: String) -> MessageReaction.Reaction? {
    if raw == "stars" { return .stars }
    if raw.hasPrefix("custom:") {
        guard let id = Int64(raw.dropFirst(7)) else { return nil }
        return .custom(id)
    }
    return .builtin(raw)
}
private func chatCategory(_ peer: EngineRawPeer, isContact: Bool) -> ChatListFilterPeerCategories {
    switch peer {
    case let user as TelegramUser: return user.botInfo != nil ? .bots : isContact ? .contacts : .nonContacts
    case is TelegramGroup: return .groups
    case let channel as TelegramChannel: if case .group = channel.info { return .groups } else { return .channels }
    default: return []
    }
}
func chatListPredicate(for filter: String, includeArchive: Bool) -> EngineChatListFilterPredicate {
    let extraGroups: [EnginePeerGroupId] = includeArchive ? [Namespaces.PeerGroup.archive] : []
    return EngineChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: extraGroups
    ) { peer, isMuted, isUnread, isContact, _ in
        guard peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        switch filter {
        case "unread": return isUnread
        case "muted": return isMuted
        case "unmuted": return !isMuted
        case "bots": return chatCategory(peer, isContact: isContact) == .bots
        case "users": return !chatCategory(peer, isContact: isContact).isDisjoint(with: [.contacts, .nonContacts])
        case "contacts": return chatCategory(peer, isContact: isContact) == .contacts
        case "nonContacts": return chatCategory(peer, isContact: isContact) == .nonContacts
        case "groups": return chatCategory(peer, isContact: isContact) == .groups
        case "channels": return chatCategory(peer, isContact: isContact) == .channels
        default: return true
        }
    }
}
func visibleChatPredicate(_ filter: EngineChatListFilterPredicate?, visibility: LoomTelegramReadVisibility) -> EngineChatListFilterPredicate? {
    guard var filter, !visibility.hiddenPeerIds.isEmpty else { return filter }
    filter.excludePeerIds.formUnion(visibility.hiddenPeerIds)
    filter.pinnedPeerIds.removeAll { visibility.hiddenPeerIds.contains($0) }
    return filter
}

private final class LoomFolderSelection {
    private let lock = NSLock()
    private var missing = false
    private var previous: ChatListFilterData?
    private var included = Set<EnginePeer.Id>()
    func update(_ data: ChatListFilterData) -> EngineChatListFilterPredicate? {
        lock.synchronized {
            if let previous, previous.includePeers.peers == data.includePeers.peers, previous.includePeers.pinnedPeers == data.includePeers.pinnedPeers {
                if previous.categories == data.categories, previous.excludeRead == data.excludeRead,
                   previous.excludeMuted == data.excludeMuted, previous.excludeArchived == data.excludeArchived, previous.excludePeers == data.excludePeers { return nil }
            } else {
                included = data.includePeers.peers.isEmpty ? [] : Set(data.includePeers.peers)
                if !data.includePeers.pinnedPeers.isEmpty { included.formUnion(data.includePeers.pinnedPeers) }
            }
            (missing, previous) = (false, data)
            return folderPredicate(data, includePeers: included)
        }
    }
    func clear() -> Bool {
        lock.synchronized {
            if missing { return false }
            (missing, previous, included) = (true, nil, [])
            return true
        }
    }
}
func projectChatListEntry(_ data: EngineChatListEntry.MessageEntryData) -> Value? {
    guard let rawPeer = data.renderedPeer.peer else { return nil }
    return projectChatListEntry(rawPeer, readCounters: data.readState.map { EnginePeerReadCounters(state: $0) },
        title: data.forumTopicData?.info.data.get(MessageHistoryThreadData.self)?.info.title,
        lastMessageTimestamp: data.messages.first.map { Int($0.timestamp) }, isMuted: data.isRemovedFromTotalUnreadCount,
        isPinned: data.index.pinningIndex != nil, mentions: Int(data.messageCounters[.mention]?.count ?? 0),
        reactions: Int(data.messageCounters[.reaction]?.count ?? 0), pollVotes: Int(data.messageCounters[.pollVote]?.count ?? 0),
        cursor: makeChatCursor(data)?.string)
}
private let chatListPageShape = LoomShape.builder(["hasEarlier", "hasLater", "isLoading", "items", "nextCursor"])
private let emptyChatListPage = chatListPageShape.make([false, false, false, .list([]), .null])
func liveChatListPage(_ entries: [EngineChatListEntry], count: Int, anchor: EngineChatListIndex?, hasEarlier: Bool, hasLater: Bool, visibility: LoomTelegramReadVisibility) -> Value {
    var items: [Value] = [], remaining = count, lastIndex: Int?
    for index in entries.indices.reversed() {
        if remaining <= 0 { break }
        guard case let .MessageEntry(data) = entries[index], visibility.isVisible(data.index.messageIndex.id.peerId) else { continue }
        if let anchor, data.index >= anchor { continue }
        lastIndex = index
        remaining -= 1
        if let item = projectChatListEntry(data) {
            if items.isEmpty { items.reserveCapacity(min(count, entries.count)) }
            items.append(item)
        }
    }
    var nextCursor: Value = .null
    if hasEarlier, let lastIndex, case let .MessageEntry(last) = entries[lastIndex], let cursor = makeChatCursor(last) { nextCursor = .string(cursor.string) }
    return chatListPageShape.make([.bool(hasEarlier), .bool(hasLater), false, .list(items), nextCursor])
}
func loomFolderPage(_ filters: Signal<[ChatListFilter], NoError>, folderId: Int32, read: @escaping (EngineChatListFilterPredicate) -> AppValueSignal) -> AppValueSignal {
    loomFolderRead(filters, folderId: folderId, missing: emptyChatListPage, read: read)
}
func loomUnreadFolderEntries(_ filters: Signal<[ChatListFilter], NoError>, folderId: Int32,
                             read: @escaping (EngineChatListFilterPredicate) -> Signal<[EngineChatListEntry], NoError>) -> Signal<[EngineChatListEntry], NoError> {
    loomFolderRead(filters, folderId: folderId, missing: [], read: read)
}
func loomFolderRead<Result>(_ filters: Signal<[ChatListFilter], NoError>, folderId: Int32,
                                    missing: Result, read: @escaping (EngineChatListFilterPredicate) -> Signal<Result, NoError>) -> Signal<Result, NoError> {
    Signal<Signal<Result, NoError>, NoError> { subscriber in
        let selection = LoomFolderSelection()
        return filters.start(next: { filters in
            for item in filters {
                if case let .filter(id, _, _, data) = item, id == folderId {
                    if let predicate = selection.update(data) { subscriber.putNext(read(predicate)) }
                    return
                }
            }
            if selection.clear() { subscriber.putNext(.single(missing)) }
        }, completed: subscriber.putCompletion)
    } |> switchToLatest
}
private let folderArchive: [EnginePeerGroupId] = [Namespaces.PeerGroup.archive]
private func folderPredicate(_ data: ChatListFilterData, includePeers: Set<EnginePeer.Id>) -> EngineChatListFilterPredicate {
    let excludePeers: Set<EnginePeer.Id> = data.excludePeers.isEmpty ? [] : Set(data.excludePeers), extraGroups: [EnginePeerGroupId] = data.excludeArchived ? [] : folderArchive
    return EngineChatListFilterPredicate(includePeerIds: includePeers, excludePeerIds: excludePeers, pinnedPeerIds: data.includePeers.pinnedPeers,
        messageCounterKind: nil, includeAdditionalPeerGroupIds: extraGroups
    ) { [categories = data.categories, excludeMuted = data.excludeMuted, excludeRead = data.excludeRead] peer, isMuted, isUnread, isContact, _ in
        guard peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        if excludeMuted && isMuted { return false }
        if excludeRead && !isUnread { return false }
        return !categories.isDisjoint(with: chatCategory(peer, isContact: isContact))
    }
}
func archivedNamespace(_ name: String) -> ArchivedStickerPacksNamespace { LoomAppDataAccountBackend.archivedNamespaces[name] ?? .stickers }
func packNamespace(_ name: String) -> Int32 { stickerPackNamespaces[name] ?? Namespaces.ItemCollection.CloudStickerPacks }
func stickerScope(_ name: String) -> SearchStickersScope {
    switch name {
    case "installed": return [.installed]
    case "remote": return [.remote]
    default: return [.installed, .remote]
    }
}
func loomStoryPostedEvents(_ stories: Signal<([EngineStoryItem], Int32), NoError>, peerId: EnginePeer.Id) -> AppValueSignal {
    Signal { subscriber in
        let activeIds = Atomic<[Int32]>(value: [])
        return stories.start(next: { items, _ in
            let previous = activeIds.swap(items.map(\.id))
            guard let latest = items.last, !previous.contains(latest.id) else { return }
            subscriber.putNext(TelegramEventRecords.storyPosted(timestamp: Int(Date().timeIntervalSince1970), peerId: telegramReadPeerKey(peerId), storyId: Int(latest.id),
                story: project(latest), isCloseFriends: latest.isCloseFriends, isPinned: latest.isPinned))
        }, completed: subscriber.putCompletion)
    }
}
private let chatListEventLimit = 30
func chatListEventPeerIds(_ entries: [EngineChatListEntry], visibility: LoomTelegramReadVisibility) -> [String] {
    var peerIds: [String] = []
    peerIds.reserveCapacity(min(entries.count, chatListEventLimit))
    var remaining = chatListEventLimit
    for entry in entries.reversed() {
        guard case let .MessageEntry(data) = entry, visibility.isVisible(data.index.messageIndex.id.peerId) else { continue }
        if let peer = data.renderedPeer.peer, !(peer is TelegramSecretChat), let id = project(peer.id).asString, visibility.isVisible(peer.id) { peerIds.append(id) }
        remaining -= 1
        if remaining == 0 { break }
    }
    return peerIds
}

extension LoomTelegramEngineReadBackend {
    func eventStream(kind: TelegramEventKind, filter _: String = "all", peerId: EnginePeer.Id? = nil, messageId _: EngineMessage.Id? = nil,
        incomingOnly _: Bool = false, hasMedia _: Bool? = nil, query _: String? = nil, minLength _: Int? = nil,
        folder: EngineChatList.Group? = nil, scope _: String = "all", visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        switch kind {
        case .typing:
            guard let peerId, visibility.isVisible(peerId) else { return .never() }
            return engine.loomReadTypingActivities(peerId: peerId, isVisible: visibility.isVisible) |> map { entries in
                entries.map { entry in
                    let peer = entry.peer.map(project) ?? .null
                    let (label, progress) = Self.describeActivity(entry.activity)
                    return TelegramEventRecords.typingActivity(peerId: telegramReadPeerKey(entry.id), peer: peer, activity: label, progress: progress)
                }
            } |> distinctUntilChanged |> map { items in
                TelegramEventRecords.typing(timestamp: Int(Date().timeIntervalSince1970), peerId: telegramReadPeerKey(peerId), activities: items)
            }
        case .readState:
            guard let peerId, visibility.isVisible(peerId) else { return .never() }
            return engine.data.subscribe(EngineItem.Messages.PeerReadCounters(id: peerId)) |> distinctUntilChanged |> map { counters in
                TelegramEventRecords.readState(timestamp: Int(Date().timeIntervalSince1970), peerId: telegramReadPeerKey(peerId), maxIncomingReadId: 0,
                    maxOutgoingReadId: 0, unreadCount: Int(counters.count), isMarkedUnread: counters.markedUnread)
            }
        case .chatListChange:
            let targetGroup = folder ?? .root
            return engine.loomReadTailChatList(groupId: targetGroup._asGroup(), count: chatListEventLimit)
            |> map { view, _ in chatListEventPeerIds(view.entries, visibility: visibility) } |> distinctUntilChanged |> map { peerIds in
                TelegramEventRecords.chatListChange(
                    timestamp: Int(Date().timeIntervalSince1970), folder: targetGroup == .archive ? "archive" : "root", changeKind: "updated", peerIds: peerIds)
            }
        case .storyPosted:
            if let peerId {
                guard visibility.isVisible(peerId) else { return .never() }
                return loomStoryPostedEvents(engine.loomReadActiveStories(peerId, includeReadState: false), peerId: peerId)
            }
            return .never()
        case .newMessage, .edit, .delete, .reaction, .call: return .never()
        }
    }
    private func singleResult(_ start: @escaping (@escaping (Value) -> Void) -> Disposable) -> AppValueSignal {
        Signal { subscriber in
            start { value in
                subscriber.putNext(value)
                subscriber.putCompletion()
            }
        }
    }
    func messageAnalytics(peerId: EnginePeer.Id, from: Int32?, to: Int32?, maxMessages: Int, topWordsLimit: Int) -> AppValueSignal {
        let capped = max(1, min(TelegramMessageAnalyticsEngine.hardMessageCap, maxMessages))
        return engine.loomReadAnalyticsMessages(peerId: peerId, from: from, to: to, limit: capped) |> mapToSignal { messages in
            self.singleResult { analyzeMessages(messages, peerId: peerId, from: from, to: to, maxMessages: capped, topWordsLimit: topWordsLimit, completion: $0) }
        }
    }
    func rankedSearch(query: String, peerIds: [EnginePeer.Id]?, filter: String, minDate: Int32?, maxDate: Int32?, count: Int, cursor: String?, visibility: LoomTelegramReadVisibility
    ) -> AppValueSignal {
        let offset = cursor.flatMap { $0.hasPrefix("r:") ? Int($0.dropFirst(2)) : nil } ?? 0, tags = messageTag(filter)
        let location: SearchMessagesLocation
        if let peerIds, peerIds.count == 1 {
            location = .peer(peerId: peerIds[0], fromId: nil, tags: tags, reactions: nil, threadId: nil, minDate: minDate, maxDate: maxDate)
        } else { location = .general(scope: .everywhere, groupId: nil, tags: tags, minDate: minDate, maxDate: maxDate, folderId: nil, communityId: nil) }
        let allowedPeers = peerIds.map { Set($0) }
        return engine.messages.searchMessages(location: location, query: query, state: nil, centerId: nil, limit: 100) |> mapToSignal { result, _ in
            self.singleResult {
                rankMessages(result.messages, query: query, allowedPeers: allowedPeers, filter: filter, minDate: minDate,
                             maxDate: maxDate, count: count, offset: offset, visibility: visibility, completion: $0)
            }
        }
    }
    func messageContextWindow(peerId: EnginePeer.Id, messageId: EngineMessage.Id, before: Int, after: Int) -> AppValueSignal {
        let total = max(1, min(120, before + after + 5))
        return messagesAround(peerId: peerId, messageId: messageId, count: total) |> map { page in
            guard case let .record(fields) = page, case let .list(items)? = fields["items"] else {
                return TelegramPowerQueryRecords.messageContextWindow(
                    peerId: telegramReadPeerKey(peerId), anchorId: project(messageId).text, anchor: .null, before: [], after: [], hasEarlier: false, hasLater: false)
            }
            let targetId = project(messageId).text
            let idx = items.firstIndex { item in
                if case let .record(rec) = item { return rec["id"]?.asString == targetId }
                return false
            }
            let anchor = idx.map { items[$0] } ?? .null
            let afterItems: [Value], beforeItems: [Value]
            if let idx { (afterItems, beforeItems) = (Array(items[max(0, idx - after)..<idx]), Array(items[(idx + 1)..<min(items.count, idx + 1 + before)])) } else {
                (afterItems, beforeItems) = ([], Array(items.prefix(before)))
            }
            return TelegramPowerQueryRecords.messageContextWindow(
                peerId: telegramReadPeerKey(peerId), anchorId: targetId, anchor: anchor, before: beforeItems, after: afterItems,
                hasEarlier: fields["hasEarlier"] == true, hasLater: fields["hasLater"] == true,
                earlierCursor: fields["earlierCursor"]?.asString, laterCursor: fields["laterCursor"]?.asString)
        }
    }
    public func messageThreadTree(peerId: EnginePeer.Id, rootMessageId: EngineMessage.Id, maxDepth: Int, maxNodes: Int) -> AppValueSignal {
        let limit = max(1, min(200, maxNodes))
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: Int64(rootMessageId.id)), anchor: .upperBound, count: limit) |> map { view, _, _ in
            let inputs: [TelegramThreadTreeBuilder.NodeInput] = view.entries.map { entry in
                let replyId = replyAttribute(of: entry.message).flatMap { project($0.messageId).asString }
                return TelegramThreadTreeBuilder.NodeInput(
                    messageId: project(entry.message.id).text, replyToMessageId: replyId, timestamp: Int(entry.message.timestamp), value: project(entry))
            }
            return TelegramThreadTreeBuilder.build(
                peerId: telegramReadPeerKey(peerId), rootMessageId: project(rootMessageId).text, messages: inputs, maxDepth: maxDepth, maxNodes: limit)
        }
    }
    func messageReactors(messageId: EngineMessage.Id, reaction: String?, count: Int, cursor _: String?) -> AppValueSignal {
        let parsedReaction = reaction.flatMap(parseReactionKey)
        return engine.data.get(EngineItem.Messages.Message(id: messageId)) |> mapToSignal { [engine] message -> AppValueSignal in
            guard let message else {
                return .single(TelegramPowerQueryRecords.reactorsPage(messageId: project(messageId).text, reaction: reaction, totalCount: 0, items: [], hasMore: false))
            }
            let context = engine.messages.messageReactionList(message: message, readStats: nil, reaction: parsedReaction)
            return loomContextState(context, \.state) |> take(1) |> map { state in
                let items: [Value] = state.items.prefix(count).compactMap { item in
                    let peerVal = project(item.peer)
                    guard peerVal != .null else { return nil }
                    let reactVal = item.reaction.map(project) ?? .null, isStars = item.reaction == .stars
                    return TelegramPowerQueryRecords.reactorItem(peer: peerVal, reaction: reactVal, timestamp: item.timestamp.map(Int.init),
                        isMyReaction: state.hasOutgoingReaction && item.peer.id == engine.account.peerId, isPaidStars: isStars)
                }
                return TelegramPowerQueryRecords.reactorsPage(
                    messageId: project(messageId).text, reaction: reaction, totalCount: state.totalCount, items: items, hasMore: state.canLoadMore)
            }
        }
    }
    func messageReadReceipts(messageId: EngineMessage.Id) -> AppValueSignal {
        engine.messages.messageReadStats(id: messageId) |> map { stats in
            guard let stats else {
                return TelegramPowerQueryRecords.readReceipts(messageId: project(messageId).text, available: false, totalReadCount: 0, reactionCount: 0, receipts: [])
            }
            let receipts: [Value] = stats.peers.prefix(200).compactMap { peer in
                let peerVal = project(peer)
                guard peerVal != .null else { return nil }
                let readAt = stats.readTimestamps[peer.id].map { Value.int(Int($0)) } ?? .null
                return ["peer": peerVal, "readAt": readAt]
            }
            return TelegramPowerQueryRecords.readReceipts(messageId: project(messageId).text, available: true, totalReadCount: receipts.count,
                reactionCount: Int(stats.reactionCount), receipts: receipts)
        }
    }
    public func messageLinkPreviews(peerId: EnginePeer.Id, messageId: EngineMessage.Id?, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        if let messageId {
            return engine.data.subscribe(EngineItem.Messages.Message(id: messageId)) |> map { message in
                let items = message.map { Self.extractLinkPreviews(from: $0._asMessage()) } ?? []
                return TelegramPowerQueryRecords.linkPreviewPage(peerId: telegramReadPeerKey(peerId), items: items, hasEarlier: false)
            }
        }
        let anchorIndex: EngineMessageHistoryAnchorIndex = cursor.map { .message(messageIndex($0)) } ?? .upperBound
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: anchorIndex, count: count, tag: .tag(.webPage)) |> map { view, _, _ in
            let entries = historyWindowEntries(view, count: count), items = entries.flatMap { Self.extractLinkPreviews(from: $0.message) }
            let nextCursor = view.earlierId != nil ? entries.last.flatMap(makeMessageCursor)?.string : nil
            return TelegramPowerQueryRecords.linkPreviewPage(
                peerId: telegramReadPeerKey(peerId), items: Array(items.prefix(count)), hasEarlier: view.earlierId != nil, nextCursor: nextCursor)
        }
    }
    func peerSimilarity(peerId: EnginePeer.Id, count: Int, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let common = commonChats(peerId: peerId, count: count) |> take(1), recommended = engine.peers.recommendedChannels(peerId: peerId) |> take(1)
        return combineLatest(common, recommended) |> map { commonPage, recommendedChannels in
            var commonList: [Value] = [], commonCount: Int?
            if case let .record(rec) = commonPage {
                if case let .list(peers)? = rec["peers"] { commonList = peers }
                commonCount = rec["count"]?.asInt
            }
            var similar: [Value] = []
            if let recommendedChannels {
                for ch in recommendedChannels.channels.prefix(count) where visibility.isVisible(ch.peer.id) {
                    let peerVal = project(ch.peer)
                    guard peerVal != .null else { continue }
                    similar.append(.record(["peer": peerVal, "reason": "similarChannel", "subscriberCount": .int(Int(ch.subscribers)), "score": .double(0.85)]))
                }
            }
            return TelegramPowerQueryRecords.peerSimilarity(peerId: telegramReadPeerKey(peerId), commonChats: commonList, commonChatCount: commonCount, similarPeers: similar)
        }
    }
    func peerUsernames(peerId: EnginePeer.Id) -> AppValueSignal {
        engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)) |> map { peer in
            var list: [Value] = [], primary: String?
            if let peer {
                primary = peer.addressName
                for item in peer.usernames.prefix(50) {
                    list.append(.record(["username": .string(item.username), "isActive": .bool(item.flags.contains(.isActive)),
                        "isEditable": .bool(item.flags.contains(.isEditable)), "isCollectible": .bool(!item.flags.contains(.isEditable))]))
                }
                if list.isEmpty, let primary { list.append(.record(["username": .string(primary), "isActive": true, "isEditable": true, "isCollectible": false])) }
            }
            return TelegramPowerQueryRecords.peerUsernames(peerId: telegramReadPeerKey(peerId), primaryUsername: primary, usernames: list)
        }
    }
    func collectibleUsernameInfo(username: String) -> AppValueSignal {
        let cleaned = username.hasPrefix("@") ? String(username.dropFirst()) : username
        return engine.peers.getCollectibleUsernameInfo(username: cleaned) |> map { info in
            guard let info else { return .null }
            return TelegramPowerQueryRecords.collectibleUsernameInfo(
                username: cleaned, purchaseDate: Int(info.purchaseDate), currency: info.currency, amount: String(info.currencyAmount),
                cryptoCurrency: info.cryptoCurrency, cryptoAmount: String(info.cryptoCurrencyAmount), url: info.url)
        }
    }
    func chatBoostsAndPremium(peerId: EnginePeer.Id) -> AppValueSignal {
        let peerView = engine.loomReadPeerView(peerId), boost = engine.peers.getChannelBoostStatus(peerId: peerId) |> take(1)
        let requiresPremium = engine.peers.subscribeIsPremiumRequiredForMessaging(id: peerId)
        return combineLatest(peerView, boost, requiresPremium) |> map { view, boostStatus, reqPremium in
            let rawPeer = view.peers[peerId], isPremium = (rawPeer as? TelegramUser)?.flags.contains(.isPremium) == true || (boostStatus?.level ?? 0) > 0
            let premiumPct: Double? = boostStatus?.premiumAudience.flatMap { $0.total > 0 ? $0.value / $0.total : nil }
            return TelegramPowerQueryRecords.chatBoostsAndPremium(peerId: telegramReadPeerKey(peerId), isPremium: isPremium, boostLevel: Int(boostStatus?.level ?? 0),
                boosts: Int(boostStatus?.boosts ?? 0), currentLevelBoosts: Int(boostStatus?.currentLevelBoosts ?? 0),
                nextLevelBoosts: boostStatus?.nextLevelBoosts, boostedByMe: boostStatus?.boostedByMe ?? false,
                premiumAudiencePercent: premiumPct, requiresPremiumToMessage: reqPremium)
        }
    }
    func translateMessage(messageId: EngineMessage.Id, toLang: String, tone: String) -> AppValueSignal {
        let parsedTone = TranslationTone(rawValue: tone) ?? .neutral, id = project(messageId).text
        func record(_ original: String, translated: String?, cached: Bool = false, available: Bool = false) -> Value {
            TelegramPowerQueryRecords.messageTranslation(
                messageId: id, toLang: toLang, tone: tone, originalText: original, translatedText: translated, cached: cached, available: available)
        }
        return engine.data.get(EngineItem.Messages.Message(id: messageId)) |> mapToSignal { [engine] message -> AppValueSignal in
            guard let message else { return .single(record("", translated: nil)) }
            if let cached = message.attributes.first(where: { ($0 as? TranslationMessageAttribute)?.toLang == toLang }) as? TranslationMessageAttribute {
                return .single(record(message.text, translated: cached.text, cached: true, available: true))
            }
            return engine.messages.translate(text: message.text, toLang: toLang, entities: [], tone: parsedTone, messageId: messageId.namespace == Namespaces.Message.Cloud ? messageId : nil)
            |> map { result in record(message.text, translated: result?.0, available: result != nil) }
            |> `catch` { _ in .single(record(message.text, translated: nil)) }
        }
    }
    func summarizeMessage(messageId: EngineMessage.Id, toLang: String?) -> AppValueSignal {
        let summarize = engine.messages.summarizeMessage(messageId: messageId, translateToLang: toLang)
        return AppValueSignal { subscriber in summarize.start(error: { _ in subscriber.putCompletion() }, completed: { subscriber.putCompletion() }) } |> then(
            engine.data.get(EngineItem.Messages.Message(id: messageId)) |> map { message in
                let summary = messageSummaryFields(message?.attributes.first { $0 is SummarizationMessageAttribute } as? SummarizationMessageAttribute)
                return TelegramPowerQueryRecords.messageSummarizeResult(messageId: project(messageId).text, toLang: toLang, summaryText: summary.text, fromLang: summary.fromLang,
                    cached: summary.text != nil, available: summary.text != nil)
            })
    }
    public func messagePaginationWindow(peerId: EnginePeer.Id, anchorId: EngineMessage.Id?, count: Int, cursor: TelegramReadMessageCursor?, direction _: String
    ) -> AppValueSignal {
        let anchorIndex: EngineMessageHistoryAnchorIndex
        if let cursor { anchorIndex = .message(messageIndex(cursor)) } else if let anchorId {
            anchorIndex = .message(EngineMessage.Index(id: anchorId, timestamp: 0))
        } else { anchorIndex = .upperBound }
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: anchorIndex, count: count) |> map { view, _, _ in
            let window = projectHistoryWindow(view, count: count)
            return TelegramPowerQueryRecords.paginationWindowPage(
                peerId: telegramReadPeerKey(peerId), anchorId: anchorId.map { project($0).text }, items: window.items, windowStart: 0,
                windowEnd: window.items.count, totalKnown: window.items.count + (view.earlierId != nil ? 1 : 0),
                hasEarlier: view.earlierId != nil, hasLater: view.laterId != nil, earlierCursor: window.earlierCursor, laterCursor: window.laterCursor)
        }
    }
    private static func extractLinkPreviews(from message: EngineRawMessage) -> [Value] {
        var out: [Value] = []
        for media in message.media {
            guard let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content else { continue }
            out.append(TelegramPowerQueryRecords.linkPreviewItem(messageId: project(message.id).text, timestamp: Int(message.timestamp), url: content.url,
                displayUrl: content.displayUrl, siteName: content.websiteName, title: content.title, description: content.text,
                type: content.type, hasImage: content.image != nil,
                image: content.image != nil ? "photo:\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)" : nil, author: content.author))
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
