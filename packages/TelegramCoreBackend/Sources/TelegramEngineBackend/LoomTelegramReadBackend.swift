import ChatPermissions
import Foundation
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomTelegramEngineReadBackend: TelegramReadBackend {
    let engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>
    private let visibility: Signal<LoomTelegramReadVisibility, NoError>
    private let searchCursors = SearchCursorStore()
    public init(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        (self.engine, self.accountManager, self.visibility) = (engine, accountManager, visibility)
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
    public func lastMessages(_ peer: PeerId, count: Int) -> Signal<[MessageHistoryEntry], NoError> {
        engine.loomReadHistoryView(.peer(peerId: peer, threadId: nil), anchor: .upperBound, count: count) |> map { view, _, _ in latestReadEntries(view, count: count) }
    }
    func recentTextMessages(count: Int, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let predicate = visibleChatPredicate(chatListPredicate(for: "all", includeArchive: true), visibility: visibility)
        guard let list = engine.loomReadInitialChatList(filterPredicate: predicate, count: 40) else { return .single(.list([])) }
        let peers = list |> map { view, _ -> [PeerId] in
            let recent = view.entries.compactMap { entry -> MessageIndex? in
                guard case let .MessageEntry(data) = entry else { return nil }
                let index = data.index.messageIndex
                guard visibility.isVisible(index.id.peerId), readPeerId(index.id.peerId) != nil else { return nil }
                return index
            }.sorted(by: >)
            var peers = Set<PeerId>()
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
    private func historyHoleFill(peerId: PeerId, count: Int) -> Signal<Int, NoError> {
        engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, count: min(200, count)) |> map { view, _, _ in view.entries.count }
        |> distinctUntilChanged
    }
    private func unreadChats(folder: EngineChatList.Group?, folderId: Int32?, includeMuted: Bool,
                             visibility: LoomTelegramReadVisibility) -> Signal<[LoomUnreadChat], NoError> {
        func read(_ base: ChatListFilterPredicate, group: PeerGroupId = .root) -> Signal<[ChatListEntry], NoError> {
            let predicate = unreadOnlyPredicate(base, includeMuted: includeMuted)
            return self.engine.loomReadTailChatList(groupId: group, filterPredicate: visibleChatPredicate(predicate, visibility: visibility), count: 200)
            |> map { view, _ in view.entries }
        }
        let entries: Signal<[ChatListEntry], NoError>
        if let folderId { entries = loomUnreadFolderEntries(engine.peers.updatedChatListFilters(), folderId: folderId) { read($0) } } else {
            entries = read(chatListPredicate(for: "unread", includeArchive: folder == nil), group: folder?._asGroup() ?? .root)
        }
        return entries |> map { entries -> [LoomUnreadChat] in
            var seen = Set<PeerId>(), chats: [LoomUnreadChat] = []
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
    private func unreadPage(chats: [LoomUnreadChat], count: Int, upperBound: MessageIndex?, visibility: LoomTelegramReadVisibility) -> Signal<(Value, [PeerId]), NoError> {
        engine.loomReadUnreadMessages(chats: chats, count: count, upperBound: upperBound, isVisible: visibility.isVisible)
        |> map { collected, missing in (projectUnreadPage(collected, count: count, hasLater: upperBound != nil), missing) }
    }
    public func historyMessages(peerId: PeerId, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        historyPage(location: .peer(peerId: peerId, threadId: nil), tag: nil, count: count, cursor: cursor)
    }
    func contactsPage(count: Int, cursor: String?, withPresence: Bool) -> AppValueSignal {
        let offset = Int(TelegramReadOffsetCursor.offset(cursor) ?? 0)
        return engine.data.subscribe(EngineItem.Contacts.List(includePresences: withPresence))
        |> map { list -> Value in projectContactPage(list, offset: offset, count: count, withPresence: withPresence) } |> distinctUntilChanged
    }
    func liveCurrentGroupCall(_ peer: PeerId) -> Signal<EngineGroupCallDescription?, NoError> { engine.data.subscribe(EngineItem.Peer.GroupCallDescription(id: peer)) }
    func isOrderedMediaSaved(_ id: MediaId, listId: Int32) -> Signal<Bool, NoError> { engine.loomReadIsOrderedMediaSaved(id, listId: listId) |> distinctUntilChanged }
    func liveRecentInlineBots() -> AppValueSignal {
        engine.loomReadRecentInlineBots() |> map { entries in
            .list(entries.compactMap { entry in
                let peer = project(entry.peer)
                guard peer != .null else { return nil }
                return ["peer": peer, "rating": project(entry.rating)]
            })
        }
    }
    func liveSearchInstalledPacks(query: String, namespace: ItemCollectionId.Namespace) -> AppValueSignal {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return engine.loomReadInstalledPacks(namespace: namespace) |> map { packs in installedPacksPage(packs, matching: needle) }
    }
    func liveUnreadPeerIds(group: EngineChatList.Group) -> Signal<[PeerId], NoError> {
        let predicate = chatListPredicate(for: "unread", includeArchive: false)
        return engine.loomReadTailChatList(groupId: group._asGroup(), filterPredicate: predicate, count: 200) |> map { view, _ in
            view.entries.reversed().compactMap { entry -> PeerId? in
                if case let .MessageEntry(data) = entry { return data.index.messageIndex.id.peerId }
                return nil
            }
        } |> distinctUntilChanged
    }
    func liveLocalChannelIds() -> Signal<[PeerId], NoError> {
        let predicate = chatListPredicate(for: "channels", includeArchive: false)
        let root = engine.loomReadTailChatList(groupId: .root, filterPredicate: predicate, count: 200)
        let archive = engine.loomReadTailChatList(groupId: Namespaces.PeerGroup.archive, filterPredicate: predicate, count: 200)
        return combineLatest(root, archive) |> map { rootPair, archivePair in localChannelIds(root: rootPair.0.entries, archive: archivePair.0.entries) }
        |> distinctUntilChanged
    }
    func livePinnedTopics(_ peer: PeerId) -> Signal<[Int64], NoError> { engine.loomReadPinnedTopics(peer) |> distinctUntilChanged }
    func liveIsHiddenByCollapsedCommunity(_ peer: PeerId) -> Signal<Bool, NoError> { engine.data.loomReadIsHiddenByCollapsedCommunity(peer) }
    func liveCommunities() -> Signal<[EnginePeer], NoError> {
        engine.peers.updatedCommunitiesState() |> mapToSignal { [engine] state in engine.data.loomReadStoredPeers(state.communityIds ?? []) }
    }
    func liveChatList(group: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?, count: Int,
                      cursor: TelegramReadChatCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let groupId = group._asGroup(), visiblePredicate = visibleChatPredicate(filterPredicate, visibility: visibility)
        let signal: Signal<(ChatListView, ViewUpdateType), NoError>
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
            let allTags = PeerSummaryCounterTags(rawValue: Int32.max), filteredMessages = counters.count(for: .filtered, in: .messages, with: allTags)
            let filteredChats = counters.count(for: .filtered, in: .chats, with: allTags), rawMessages = counters.count(for: .raw, in: .messages, with: allTags)
            let rawChats = counters.count(for: .raw, in: .chats, with: allTags)
            return [ "unreadMessages": project(filteredMessages), "unreadChats": project(filteredChats),
                "totalUnreadMessages": project(rawMessages), "totalUnreadChats": project(rawChats)]
        }
    }
    func peerUnread(_ peer: PeerId) -> AppValueSignal {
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
    func messagesInRange(peerId: PeerId, from: Int32, to: Int32, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        guard from <= to else {
            return .single(.record(["items": .list([]), "from": project(from), "to": project(to), "hasEarlier": false, "hasLater": false, "nextCursor": .null]))
        }
        let anchorIndex: MessageHistoryAnchorIndex, upperCutoff: MessageIndex?
        if let cursor {
            let idx = messageIndex(cursor)
            (anchorIndex, upperCutoff) = (.message(idx), idx)
        } else {
            let idx = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max), timestamp: to)
            (anchorIndex, upperCutoff) = (.message(idx), nil)
        }
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: anchorIndex, count: min(200, max(count * 2, 40)))
        |> map { view, _, _ in projectHistoryRange(view, from: from, to: to, count: count, upperCutoff: upperCutoff) }
    }
    func messagesForDay(peerId: PeerId, date: TelegramReadDayDate, tzOffset: Int32, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        guard let range = date.timestampRange(tzOffset: tzOffset) else { return .single(.null) }
        return messagesInRange(peerId: peerId, from: range.from, to: range.to, count: count, cursor: cursor) |> map { value in
            guard case var .record(fields) = value else { return value }
            fields["date"] = .string(date.string)
            return .record(fields)
        }
    }
    public func messagesAround(peerId: PeerId, messageId: MessageId, count: Int) -> AppValueSignal {
        engine.loomReadStoredMessageIndex(messageId) |> map { $0 ?? MessageIndex(id: messageId, timestamp: 0) } |> mapToSignal { [engine] index in
            engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: .message(index), count: count) |> map { view, _, _ in
                let window = projectHistoryWindow(view, count: count)
                return [ "anchorId": project(messageId), "items": .list(window.items), "hasEarlier": .bool(view.earlierId != nil),
                    "hasLater": .bool(view.laterId != nil), "earlierCursor": window.earlierCursor.map(Value.string) ?? .null,
                    "laterCursor": window.laterCursor.map(Value.string) ?? .null]
            }
        }
    }
    func taggedMessages(peerId: PeerId, tag: MessageTags, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        historyPage(location: .peer(peerId: peerId, threadId: nil), tag: .tag(tag), count: count, cursor: cursor)
    }
    func threadMessages(peerId: PeerId, threadId: Int64, count: Int, cursor: TelegramReadMessageCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        visibleThreadRead(peerId: peerId, threadId: threadId, visibility: visibility) {
            self.historyPage(location: .peer(peerId: peerId, threadId: threadId), tag: nil, count: count, cursor: cursor)
        }
    }
    func threadInfo(peerId: PeerId, threadId: Int64, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        visibleThreadRead(peerId: peerId, threadId: threadId, visibility: visibility) {
            self.engine.data.subscribe(EngineItem.Messages.ThreadInfo(peerId: peerId, threadId: threadId)) |> map { projectOptional($0, projectThreadData) }
        }
    }
    private func visibleThreadRead(peerId: PeerId, threadId: Int64, visibility: LoomTelegramReadVisibility, read: @escaping () -> AppValueSignal) -> AppValueSignal {
        guard !visibility.isVisible(PeerId(threadId)) else { return read() }
        if peerId == engine.account.peerId { return .single(.null) |> then(.never()) }
        return engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)) |> map { $0?._asPeer().isMonoForum == false }
        |> distinctUntilChanged |> mapToSignal { allowed in allowed ? read() : .single(.null) }
    }
    func mediaMessages(peerId: PeerId, filter: String, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        let tag = messageTag(filter) ?? .photoOrVideo
        return historyPage(location: .peer(peerId: peerId, threadId: nil), tag: .tag(tag), count: count, cursor: cursor) |> map { value in
            guard case var .record(fields) = value else { return value }
            fields["filter"] = .string(filter)
            return .record(fields)
        }
    }
    func savedMessagesFiltered(tag: String?, count: Int, cursor: TelegramReadMessageCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let inputTag: HistoryViewInputTag?
        if let tag {
            guard let reaction = parseReactionKey(tag) else { return .single(.null) }
            inputTag = .customTag(ReactionsMessageAttribute.messageTag(reaction: reaction), nil)
        } else { inputTag = nil }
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
                             cursor: TelegramReadMessageCursor?, isVisible: @escaping (Message) -> Bool = { _ in true }) -> AppValueSignal {
        let anchorIndex: MessageHistoryAnchorIndex, cutoff: MessageIndex?
        if let cursor {
            let idx = messageIndex(cursor)
            (anchorIndex, cutoff) = (.message(idx), idx)
        } else { (anchorIndex, cutoff) = (.upperBound, nil) }
        return engine.loomReadHistoryView(location, anchor: anchorIndex, count: cursor == nil ? count : min(200, count + 2), tag: tag)
        |> map { view, _, _ in projectHistoryPage(view, count: count, cutoff: cutoff, isVisible: isVisible) }
    }
    func mediaCounts(_ peerId: PeerId) -> AppValueSignal {
        let categories: [(String, MessageTags)] = [("media", .photoOrVideo), ("photos", .photo), ("videos", .video), ("files", .file), ("music", .music),
            ("links", .webPage), ("voice", .voice), ("roundVideos", .roundVideo), ("voiceOrVideo", .voiceOrInstantVideo), ("gifs", .gif), ("polls", .polls),
            ("pinned", .pinned)]
        return engine.loomReadHistoryTagCounts(peerId: peerId, tags: categories.map { $0.1 }) |> map { counts in
            var dict: [String: Value] = [:]
            for ((name, _), count) in zip(categories, counts) { dict[name] = count.map { .int(Int($0)) } ?? .null }
            return .record(dict)
        }
    }
    func unseenCounters(_ peerId: PeerId) -> AppValueSignal {
        let mentionKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
        let reactionKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: .reaction)
        let pollKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: .pollVote)
        return engine.loomReadMessageCounterStats([mentionKey, reactionKey, pollKey]) |> map { stats in
            let mention = stats[mentionKey], reaction = stats[reactionKey], poll = stats[pollKey]
            return TelegramReadRecords.unseenCounters(
                unreadMentions: Int(mention?.count ?? 0), unreadReactions: Int(reaction?.count ?? 0), unreadPollVotes: Int(poll?.count ?? 0),
                firstMentionId: mention?.lowest.map { project(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null,
                firstReactionId: reaction?.lowest.map { project(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null,
                firstPollVoteId: poll?.lowest.map { project(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0)) } ?? .null)
        }
    }
    func unseenCounterMessages(peerId: PeerId, kind: MessageCounterKind, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        let counterKey = MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
        return engine.loomReadMessageCounterPage(counterKey, cursorId: cursor?.messageId.id, count: count) |> map { messages, hasMore in
            let nextCursor = hasMore ? messages.last.flatMap(makeMessageCursor)?.string : nil
            return TelegramReadRecords.page(items: .list(messages.compactMap { project(EngineMessage($0)) }), hasEarlier: hasMore, hasLater: false, nextCursor: nextCursor)
        }
    }
    func messageByLink(_ link: TelegramReadMessageLink, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let resolvePeer: Signal<EnginePeer?, NoError>
        switch link.target {
        case let .channelId(channelId):
            let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
            resolvePeer = engine.data.get(EngineItem.Peer.Peer(id: peerId))
        case let .username(username):
            resolvePeer = engine.peers.resolvePeerByName(name: username, referrer: nil) |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                if case let .result(peer) = result { return .single(peer) }
                return .complete()
            } |> take(1)
        }
        return resolvePeer |> mapToSignal { [engine] peer -> AppValueSignal in
            guard let peer, visibility.isVisible(peer.id) else { return .single(.null) }
            let targetId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: link.messageId)
            let loadSignal = engine.messages.getMessagesLoadIfNecessary([targetId], strategy: .cloud(skipLocal: false))
            |> `catch` { _ -> Signal<GetMessagesResult, NoError> in .single(.result([])) }
            let mapped: AppValueSignal = loadSignal |> mapToSignal { result -> AppValueSignal in
                guard case let .result(messages) = result else { return .complete() }
                let messageValue: Value = messages.first.map { project($0) } ?? .null
                let threadValue: Value = link.threadId.map { .int(Int($0)) } ?? .null
                return .single(.record(["peer": project(peer), "message": messageValue, "threadId": threadValue]))
            }
            return mapped |> take(1)
        }
    }
    func translationAvailability(peerId: PeerId?) -> AppValueSignal {
        let appConfig = engine.data.subscribe(EngineItem.Configuration.App())
        if let peerId {
            let view = engine.loomReadPeerView(peerId)
            return combineLatest(appConfig, view) |> map { config, peerView in projectTranslationAvailability(config: config, peerView: peerView) }
        }
        return appConfig |> map { config in projectTranslationAvailability(config: config, peerView: nil) }
    }
    func messageSummary(_ messageId: MessageId) -> AppValueSignal {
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
    private func searchWithVisibleTotal(_ results: AppValueSignal, peerId: PeerId?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        guard let peerId, !visibility.hiddenPeerIds.isEmpty else { return results }
        let showTotal = engine.loomReadMigratedPeer(peerId) |> map { $0.map(visibility.isVisible) ?? true }
        return combineLatest(results, showTotal) |> map { value, showTotal in
            guard !showTotal, case var .record(fields) = value else { return value }
            fields["totalCount"] = .null
            return .record(fields)
        }
    }
    private func filteredLocation(_ filter: String, _ peerId: PeerId?, _ from: PeerId?, _ min: Int32?, _ max: Int32?, _ scope: String, _ folder: Int32?) -> SearchMessagesLocation {
        let tags = messageTag(filter)
        if let peerId { return .peer(peerId: peerId, fromId: from, tags: tags, reactions: nil, threadId: nil, minDate: min, maxDate: max) }
        return .general(scope: searchMessagesScope(scope), groupId: nil, tags: tags, minDate: min, maxDate: max, folderId: folder, communityId: nil)
    }
    func searchMessagesFiltered(query: String, filter: String, peerId: PeerId?, fromPeerId: PeerId?, minDate: Int32?, maxDate: Int32?, scope: String, folderId: Int32?,
        count: Int32, cursor: String?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let location = filteredLocation(filter, peerId, fromPeerId, minDate, maxDate, scope, folderId)
        let key = SearchCursorKey.messages(location: location, query: query), state = searchCursors.state(for: cursor, key: key)
        let results = engine.messages.searchMessages(location: location, query: query, state: state, centerId: nil, limit: count)
        |> map { [searchCursors] result, nextState -> Value in
            let token = result.completed ? nil : searchCursors.store(nextState, key: key)
            return [ "messages": projectSearchMessages(result.messages), "totalCount": project(result.totalCount),
                "isComplete": .bool(result.completed), "nextCursor": token.map(Value.string) ?? .null]
        }
        return searchWithVisibleTotal(results, peerId: peerId, visibility: visibility)
    }
    func searchHashtagPaginated(hashtag: String, peerId: PeerId?, count: Int32, cursor: String?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let cleaned = hashtag.hasPrefix("#") ? String(hashtag.dropFirst()) : hashtag
        if let peerId {
            return searchMessagesFiltered(query: "#" + cleaned, filter: "all", peerId: peerId, fromPeerId: nil,
                minDate: nil, maxDate: nil, scope: "everywhere", folderId: nil, count: count, cursor: cursor, visibility: visibility)
        }
        let key = SearchCursorKey.hashtag(cleaned), state = searchCursors.state(for: cursor, key: key)
        return engine.messages.searchHashtagPosts(hashtag: cleaned, state: state, limit: count) |> map { [searchCursors] result, nextState in
            let token = result.completed ? nil : searchCursors.store(nextState, key: key)
            return [ "messages": projectSearchMessages(result.messages), "totalCount": project(result.totalCount),
                "isComplete": .bool(result.completed), "nextCursor": token.map(Value.string) ?? .null]
        }
    }
    func unseenReplyMessages(peerId: PeerId, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        return historyPage(location: .peer(peerId: peerId, threadId: nil), tag: nil, count: count, cursor: cursor) { [selfPeerId = engine.account.peerId] message in
            guard message.flags.contains(.Incoming) else { return false }
            for attribute in message.attributes {
                if let reply = attribute as? ReplyMessageAttribute {
                    if let parent = message.associatedMessages[reply.messageId] { return parent.author?.id == selfPeerId || !parent.flags.contains(.Incoming) }
                    return true
                }
            }
            return false
        }
    }
    func searchMessagesCountFiltered(query: String, filter: String, peerId: PeerId?, fromPeerId: PeerId?,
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
    func peerInfo(_ peerId: PeerId) -> AppValueSignal { engine.loomReadPeerView(peerId) |> map { view in projectPeerInfo(view) } }
    func commonChats(peerId: PeerId, count: Int) -> AppValueSignal {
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
    func peerMembers(peerId: PeerId, filter: String, query: String?, offset: Int32, count: Int32) -> AppValueSignal {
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
            for (participant, rawPeer, rawPresence) in participants {
                let role: String, rank: String?, joinedAt: Int?
                switch participant {
                case let .creator(_, r): (role, rank, joinedAt) = ("creator", r, nil)
                case let .admin(_, _, at, r): (role, rank, joinedAt) = ("admin", r, Int(at))
                case let .member(_, _, at, r): (role, rank, joinedAt) = ("member", r, Int(at))
                }
                if filter == "admins" && role != "creator" && role != "admin" { continue }
                if filter == "bots", let user = rawPeer as? TelegramUser, user.botInfo == nil { continue }
                if filter == "restricted" || filter == "banned" { continue }
                let peerRecord = project(EnginePeer(rawPeer))
                guard peerRecord != .null else { continue }
                if !needle.isEmpty {
                    let title: String = if case let .record(fields) = peerRecord { (fields["title"]?.asString ?? "").lowercased() } else { "" }
                    let username = (EnginePeer(rawPeer).addressName ?? "").lowercased()
                    if !title.contains(needle) && !username.contains(needle) { continue }
                }
                let presence = rawPresence.map(projectRawPresence) ?? .null
                matched.append(TelegramReadRecords.member(peer: peerRecord, role: role, rank: rank, joinedAt: joinedAt, presence: presence))
            }
            let start = min(Int(offset), matched.count), end = min(start + Int(count), matched.count), page = Array(matched[start..<end])
            let hasMore = end < matched.count
            return ["items": .list(page), "hasMore": .bool(hasMore), "nextOffset": hasMore ? .int(end) : .null]
        }
    }
    func orderedMediaList(listId: Int32) -> AppValueSignal {
        engine.loomReadOrderedMedia(listId: listId) |> map { media in
            let items = media.compactMap { mediaItem -> Value? in
                let projected = project(mediaItem.media)
                return projected == .null ? nil : projected
            }
            return .list(items)
        }
    }
    func featuredStickerPacks() -> AppValueSignal {
        engine.loomReadFeaturedStickerPacks() |> map { packs in
            let items: [Value] = packs.map { item in ["pack": project(item.info), "items": projectList(item.topItems, project), "unread": .bool(item.unread)] }
            return .list(items)
        }
    }
    func peerActiveStories(_ peerId: PeerId) -> AppValueSignal {
        engine.loomReadActiveStories(peerId) |> map { items, maxReadId in ["peerId": project(peerId), "maxReadId": project(maxReadId), "items": .list(items.map(project))] }
    }
    func peerStoryList(peerId: PeerId, isArchived: Bool) -> AppValueSignal {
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
    func peerProfileGifts(peerId: PeerId, filter: String, sort: String, count: Int32) -> AppValueSignal {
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
    func peerGiftCount(_ peerId: PeerId) -> Signal<Int?, NoError> {
        engine.loomReadPeerView(peerId) |> map { view in
            if let userData = view.cachedData as? CachedUserData { return userData.starGiftsCount.map(Int.init) }
            if let channelData = view.cachedData as? CachedChannelData { return channelData.starGiftsCount.map(Int.init) }
            return nil
        } |> distinctUntilChanged
    }
    func callHistory(scope: String, count: Int, cursor: TelegramReadMessageCursor?, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
        let engineScope: EngineCallList.Scope = scope == "missed" ? .missed : .all, anchor = cursor.map(messageIndex) ?? MessageIndex.absoluteUpperBound()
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
    func canViewStats(_ peerId: PeerId) -> AppValueSignal {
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
    private func stats(_ id: PeerId, broadcast: Bool? = nil, load: @escaping (TelegramEngine) -> AppValueSignal) -> AppValueSignal {
        engine.loomReadPeerView(id) |> map { view -> Bool in
            guard (view.cachedData as? CachedChannelData)?.flags.contains(.canViewStats) == true else { return false }
            guard let broadcast else { return true }
            guard let channel = view.peers[id] as? TelegramChannel else { return false }
            if case .broadcast = channel.info { return broadcast }
            return !broadcast
        } |> distinctUntilChanged |> mapToSignal { [engine] in $0 ? load(engine) : .single(.null) }
    }
    func channelStats(_ peerId: PeerId) -> AppValueSignal {
        stats(peerId, broadcast: true) { loomContextState($0.loomReadChannelStatsContext(peerId), \.state) |> map { projectOptional($0.stats, projectChannelStats) } }
    }
    func groupStats(_ peerId: PeerId) -> AppValueSignal {
        stats(peerId, broadcast: false) { loomContextState($0.loomReadGroupStatsContext(peerId), \.state) |> map { projectOptional($0.stats, projectGroupStats) } }
    }
    func messageStats(_ messageId: MessageId) -> AppValueSignal {
        stats(messageId.peerId) { loomContextState(MessageStatsContext(account: $0.account, messageId: messageId), \.state) |> map { projectOptional($0.stats, projectMessageStats) } }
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

private enum SearchCursorKey: Equatable { case messages(location: SearchMessagesLocation, query: String), hashtag(String) }

private final class SearchCursorStore {
    private let lock = NSLock()
    private var nextId: UInt64 = 1, order: [String] = [], entries: [String: (key: SearchCursorKey, state: SearchMessagesState)] = [:]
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
public func peerID(_ id: TelegramReadPeerID) -> PeerId { PeerId(namespace: ._internalFromInt32Value(id.namespace), id: ._internalFromInt64Value(id.id)) }
public func messageID(_ id: TelegramReadMessageID) -> MessageId { MessageId(peerId: peerID(id.peer), namespace: id.namespace, id: id.id) }
func loomContextState<Context, T, E>(_ context: Context, _ state: KeyPath<Context, Signal<T, E>>) -> Signal<T, E> {
    context[keyPath: state] |> afterDisposed { withExtendedLifetime(context) {} }
}
func mediaID(_ id: TelegramReadMediaID) -> MediaId { MediaId(namespace: id.namespace, id: id.id) }
func messageIndex(_ cursor: TelegramReadMessageCursor) -> MessageIndex { MessageIndex(id: messageID(cursor.messageId), timestamp: cursor.timestamp) }
func chatListIndex(_ cursor: TelegramReadChatCursor) -> ChatListIndex {
    let peer = peerID(cursor.peer), msgId = MessageId(peerId: peer, namespace: cursor.messageNamespace, id: cursor.messageId)
    let messageIdx = MessageIndex(id: msgId, timestamp: cursor.timestamp)
    return ChatListIndex(pinningIndex: cursor.pinIndex.flatMap(UInt16.init(exactly:)), messageIndex: messageIdx)
}
func makeMessageCursor(_ entry: MessageHistoryEntry) -> TelegramReadMessageCursor? { makeMessageCursor(entry.message) }
func makeMessageCursor(_ message: Message) -> TelegramReadMessageCursor? {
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
func localChannelIds(root: [ChatListEntry], archive: [ChatListEntry]) -> [PeerId] {
    let capacity = root.count + archive.count
    var seen = Set<PeerId>(minimumCapacity: capacity), ids: [PeerId] = []
    ids.reserveCapacity(capacity)
    func append(_ entries: [ChatListEntry]) {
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
func projectUnreadPage(_ collected: [Message], count: Int, hasLater: Bool) -> Value {
    let page = collected.prefix(count), hasMore = collected.count > count, nextCursor = hasMore ? page.last.flatMap(makeMessageCursor)?.string : nil
    return TelegramReadRecords.page(items: projectMessages(page), hasEarlier: hasMore, hasLater: hasLater, nextCursor: nextCursor)
}

private final class RecentTextHistory {
    let peer: PeerId
    let disposable = MetaDisposable()
    var completed = false
    var entries: [MessageHistoryEntry]?
    init(_ peer: PeerId) { self.peer = peer }
    func replace(_ next: [MessageHistoryEntry]) -> Bool {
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
func recentTextPages(_ peers: Signal<[PeerId], NoError>, count: Int, visibility: LoomTelegramReadVisibility,
                     read: @escaping (PeerId) -> Signal<[MessageHistoryEntry], NoError>) -> AppValueSignal {
    Signal { subscriber in
        let lock = NSLock()
        var histories: [RecentTextHistory] = [], selectionCompleted = false, disposed = false, revision: UInt64 = 0
        func publish(_ history: RecentTextHistory? = nil, entries: [MessageHistoryEntry] = []) {
            lock.lock()
            if let history, !histories.contains(where: { $0 === history }) || !history.replace(entries) {
                lock.unlock()
                return
            }
            guard !disposed, histories.allSatisfy({ $0.entries != nil }) else {
                lock.unlock()
                return
            }
            revision &+= 1
            let version = revision, snapshot = histories.map { $0.entries ?? [] }
            lock.unlock()
            let page = recentTextPage(snapshot, count: count, visibility: visibility)
            lock.lock()
            let current = !disposed && revision == version
            lock.unlock()
            if current { subscriber.putNext(page) }
        }
        func finish(_ history: RecentTextHistory?) {
            lock.lock()
            if let history { history.completed = true } else { selectionCompleted = true }
            let done = !disposed && selectionCompleted && histories.allSatisfy { $0.completed }
            lock.unlock()
            if done { subscriber.putCompletion() }
        }
        let selection = (peers |> distinctUntilChanged).start(next: { ids in
            lock.lock()
            guard !disposed else {
                lock.unlock()
                return
            }
            revision &+= 1
            var removed = histories, added: [RecentTextHistory] = []
            histories = ids.map { id in
                if let index = removed.firstIndex(where: { $0.peer == id }) { return removed.remove(at: index) }
                let history = RecentTextHistory(id)
                added.append(history)
                return history
            }
            lock.unlock()
            for history in removed { history.disposable.dispose() }
            if added.isEmpty { publish() }
            for history in added {
                lock.lock()
                let selected = histories.contains { $0 === history }
                lock.unlock()
                guard selected else { continue }
                history.disposable.set(read(history.peer).start(next: { entries in publish(history, entries: entries) }, completed: { finish(history) }))
            }
        }, completed: { finish(nil) })
        return ActionDisposable {
            lock.lock()
            disposed = true
            let removed = histories
            histories.removeAll()
            lock.unlock()
            selection.dispose()
            for history in removed { history.disposable.dispose() }
        }
    }
}
func recentTextPage(_ histories: [[MessageHistoryEntry]], count: Int, visibility: LoomTelegramReadVisibility) -> Value {
    let limit = min(count, 200)
    guard limit > 0 else { return .list([]) }
    var projection = MessagePageProjection(), page: [Value] = []
    page.reserveCapacity(limit)
    let whitespace = CharacterSet.whitespacesAndNewlines
    var entries: [(message: Message, isRead: Bool)] = []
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
func projectHistoryPage(_ view: MessageHistoryView, count: Int, cutoff: MessageIndex?, isVisible: (Message) -> Bool) -> Value {
    let page = historyPageContents(view, count: count, cutoff: cutoff, isVisible: isVisible)
    return historyPageShape.make([.bool(page.hasEarlier), .bool(view.laterId != nil), .list(page.items), page.nextCursor.map(Value.string) ?? .null])
}
func projectHistoryRange(_ view: MessageHistoryView, from: Int32, to: Int32, count: Int, upperCutoff: MessageIndex?) -> Value {
    let page = historyPageContents(view, count: count, cutoff: upperCutoff) { message in message.timestamp >= from && message.timestamp <= to }
    return [ "items": .list(page.items), "from": project(from), "to": project(to), "hasEarlier": .bool(page.hasEarlier),
        "hasLater": .bool(view.laterId != nil), "nextCursor": page.nextCursor.map(Value.string) ?? .null]
}
private func historyPageContents(_ view: MessageHistoryView, count: Int, cutoff: MessageIndex?,
                                 isVisible: (Message) -> Bool) -> (items: [Value], hasEarlier: Bool, nextCursor: String?) {
    var page = MessagePageProjection()
    let readStates = view.transientReadStates ?? view.fixedReadStates
    var items: [Value] = [], hasEarlier = view.earlierId != nil, last: Message?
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
private func appReadEntry(_ entry: MessageHistoryEntry, readStates: MessageHistoryViewReadState?) -> MessageHistoryEntry {
    guard case let .peer(states)? = readStates, entry.message.flags.contains(.Incoming), let state = states[entry.message.id.peerId] else { return entry }
    let isRead = state.isIncomingMessageIndexRead(entry.message.index)
    guard isRead != entry.isRead else { return entry }
    return MessageHistoryEntry(message: entry.message, isRead: isRead, location: entry.location, monthLocation: entry.monthLocation, attributes: entry.attributes)
}
func historyWindowEntries(_ view: MessageHistoryView, count: Int) -> ReversedCollection<ArraySlice<MessageHistoryEntry>> { view.entries.suffix(count).reversed() }
func latestReadEntries(_ view: MessageHistoryView, count: Int) -> [MessageHistoryEntry] {
    let entries = historyWindowEntries(view, count: count)
    guard let readStates = view.transientReadStates ?? view.fixedReadStates else { return Array(entries) }
    return entries.map { appReadEntry($0, readStates: readStates) }
}
func projectHistoryWindow(_ view: MessageHistoryView, count: Int) -> (items: [Value], earlierCursor: String?, laterCursor: String?) {
    let entries = historyWindowEntries(view, count: count), earlier = view.earlierId != nil ? entries.last.flatMap(makeMessageCursor)?.string : nil
    let later = view.laterId != nil ? entries.first.flatMap(makeMessageCursor)?.string : nil, readStates = view.transientReadStates ?? view.fixedReadStates
    var page = MessagePageProjection()
    let items = entries.map { page.value(appReadEntry($0, readStates: readStates)) }
    return (items, earlier, later)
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

struct LoomUnreadChat: Equatable { let peerId: PeerId, topIndex: MessageIndex, unreadCount: Int32, isForum: Bool }
func makeChatCursor(_ data: ChatListEntry.MessageEntryData) -> TelegramReadChatCursor? {
    guard let readPeer = readPeerId(data.index.messageIndex.id.peerId) else { return nil }
    return TelegramReadChatCursor(peer: readPeer, pinIndex: data.index.pinningIndex.map(Int32.init), messageNamespace: data.index.messageIndex.id.namespace,
        messageId: data.index.messageIndex.id.id, timestamp: data.index.messageIndex.timestamp)
}
func chatGroup(_ name: String) -> EngineChatList.Group { name == "archive" ? .archive : .root }
func searchLocation(_ peer: TelegramReadPeerID?) -> SearchMessagesLocation {
    if let peer { return .peer(peerId: peerID(peer), fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil) }
    return .general(scope: .everywhere, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
}
private func matchesRankedSearchTag(_ message: Message, tag: MessageTags) -> Bool {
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
func analyticsSamples(_ messages: [Message], peerId: PeerId) -> [TelegramAnalyticsSample] {
    guard !messages.isEmpty else { return [] }
    let peerKey = telegramReadPeerKey(peerId)
    var samples: [TelegramAnalyticsSample] = []
    samples.reserveCapacity(messages.count)
    var lastAuthor: (peer: Peer, id: String, title: String)?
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
private func scheduleMessageRead(on queue: DispatchQueue, pending: Atomic<(() -> Void)?>, reply: Atomic<((Value) -> Void)?>) -> Disposable {
    queue.async { pending.swap(nil)?() }
    return ActionDisposable {
        _ = reply.swap(nil)
        _ = pending.swap(nil)
    }
}
func analyzeMessages(_ messages: [Message], peerId: PeerId, from: Int32?, to: Int32?, maxMessages: Int, topWordsLimit: Int,
                     queue: DispatchQueue = .global(qos: .userInitiated), completion: @escaping (Value) -> Void) -> Disposable {
    let reply = Atomic<((Value) -> Void)?>(value: completion)
    let pending = Atomic<(() -> Void)?>(value: {
        let samples = analyticsSamples(messages, peerId: peerId)
        guard reply.with({ $0 != nil }) else { return }
        let result = TelegramMessageAnalyticsEngine.computeSync(
            peerId: telegramReadPeerKey(peerId), samples: samples, from: from.map(Int.init), to: to.map(Int.init), maxMessages: maxMessages, topWordsLimit: topWordsLimit)
        reply.swap(nil)?(result)
    })
    return scheduleMessageRead(on: queue, pending: pending, reply: reply)
}
func rankedSearchDocuments(_ messages: [Message], allowedPeers: Set<PeerId>?, filter: String,
                           visibility: LoomTelegramReadVisibility, project: @escaping (Message, Value) -> Value) -> [TelegramSearchDocument] {
    let tag = messageTag(filter)
    var docs: [TelegramSearchDocument] = [], previousPeerId: PeerId?, peerKey = ""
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
func rankMessages(_ messages: [Message], query: String, allowedPeers: Set<PeerId>?, filter: String,
                  minDate: Int32?, maxDate: Int32?, count: Int, offset: Int, visibility: LoomTelegramReadVisibility,
                  queue: DispatchQueue = .global(qos: .userInitiated), completion: @escaping (Value) -> Void) -> Disposable {
    let reply = Atomic<((Value) -> Void)?>(value: completion)
    let pending = Atomic<(() -> Void)?>(value: {
        var projection = MessagePageProjection()
        let docs = rankedSearchDocuments(messages, allowedPeers: allowedPeers, filter: filter, visibility: visibility) { projection.value($0, id: $1) }
        guard reply.with({ $0 != nil }) else { return }
        let page = TelegramRankedSearchEngine.searchSync(
            query: query, documents: docs, minDate: minDate.map(Int.init), maxDate: maxDate.map(Int.init), count: count, offset: offset)
        reply.swap(nil)?(page)
    })
    return scheduleMessageRead(on: queue, pending: pending, reply: reply)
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
    return ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: extraGroups
    ) { peer, isMuted, isUnread, isContact, _ in
        guard peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        switch filter {
        case "unread": return isUnread
        case "muted": return isMuted
        case "unmuted": return !isMuted
        case "bots": if let user = peer as? TelegramUser { return user.botInfo != nil }
            return false
        case "users": if let user = peer as? TelegramUser { return user.botInfo == nil }
            return false
        case "contacts": if let user = peer as? TelegramUser { return user.botInfo == nil && isContact }
            return false
        case "nonContacts": if let user = peer as? TelegramUser { return user.botInfo == nil && !isContact }
            return false
        case "groups":
            if peer is TelegramGroup { return true }
            if let channel = peer as? TelegramChannel, case .group = channel.info { return true }
            return false
        case "channels": if let channel = peer as? TelegramChannel, case .broadcast = channel.info { return true }
            return false
        default: return true
        }
    }
}
func visibleChatPredicate(_ filter: ChatListFilterPredicate?, visibility: LoomTelegramReadVisibility) -> ChatListFilterPredicate? {
    guard var filter, !visibility.hiddenPeerIds.isEmpty else { return filter }
    filter.excludePeerIds.formUnion(visibility.hiddenPeerIds)
    filter.pinnedPeerIds.removeAll { visibility.hiddenPeerIds.contains($0) }
    return filter
}

private final class LoomFolderSelection {
    private let lock = NSLock()
    private var missing = false
    private var previous: ChatListFilterData?
    private var included = Set<PeerId>()
    func update(_ data: ChatListFilterData) -> ChatListFilterPredicate? {
        lock.lock()
        defer { lock.unlock() }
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
    func clear() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if missing { return false }
        (missing, previous, included) = (true, nil, [])
        return true
    }
}
private let chatListPageShape = LoomShape.builder(["hasEarlier", "hasLater", "isLoading", "items", "nextCursor"])
private let emptyChatListPage = chatListPageShape.make([false, false, false, .list([]), .null])
func liveChatListPage(_ entries: [ChatListEntry], count: Int, anchor: ChatListIndex?, hasEarlier: Bool, hasLater: Bool, visibility: LoomTelegramReadVisibility) -> Value {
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
func loomFolderPage(_ filters: Signal<[ChatListFilter], NoError>, folderId: Int32, read: @escaping (ChatListFilterPredicate) -> AppValueSignal) -> AppValueSignal {
    loomFolderRead(filters, folderId: folderId, missing: emptyChatListPage, read: read)
}
func loomUnreadFolderEntries(_ filters: Signal<[ChatListFilter], NoError>, folderId: Int32,
                             read: @escaping (ChatListFilterPredicate) -> Signal<[ChatListEntry], NoError>) -> Signal<[ChatListEntry], NoError> {
    loomFolderRead(filters, folderId: folderId, missing: [], read: read)
}
func loomFolderRead<Result>(_ filters: Signal<[ChatListFilter], NoError>, folderId: Int32,
                                    missing: Result, read: @escaping (ChatListFilterPredicate) -> Signal<Result, NoError>) -> Signal<Result, NoError> {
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
private let folderArchive: [PeerGroupId] = [Namespaces.PeerGroup.archive]
private func folderPredicate(_ data: ChatListFilterData, includePeers: Set<PeerId>) -> ChatListFilterPredicate {
    let excludePeers: Set<PeerId> = data.excludePeers.isEmpty ? [] : Set(data.excludePeers), extraGroups: [PeerGroupId] = data.excludeArchived ? [] : folderArchive
    return ChatListFilterPredicate(includePeerIds: includePeers, excludePeerIds: excludePeers, pinnedPeerIds: data.includePeers.pinnedPeers,
        messageCounterKind: nil, includeAdditionalPeerGroupIds: extraGroups
    ) { [categories = data.categories, excludeMuted = data.excludeMuted, excludeRead = data.excludeRead] peer, isMuted, isUnread, isContact, _ in
        guard peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        if excludeMuted && isMuted { return false }
        if excludeRead && !isUnread { return false }
        if let user = peer as? TelegramUser {
            if user.botInfo != nil { return categories.contains(.bots) }
            return isContact ? categories.contains(.contacts) : categories.contains(.nonContacts)
        }
        if peer is TelegramGroup { return categories.contains(.groups) }
        if let channel = peer as? TelegramChannel {
            switch channel.info {
            case .group: return categories.contains(.groups)
            case .broadcast: return categories.contains(.channels)
            }
        }
        return false
    }
}
func archivedNamespace(_ name: String) -> ArchivedStickerPacksNamespace { LoomAppDataAccountBackend.archivedNamespace(name) ?? .stickers }
func packNamespace(_ name: String) -> ItemCollectionId.Namespace { LoomAppDataAccountBackend.collectionNamespace(archivedNamespace(name)) }
func stickerScope(_ name: String) -> SearchStickersScope {
    switch name {
    case "installed": return [.installed]
    case "remote": return [.remote]
    default: return [.installed, .remote]
    }
}
func loomStoryPostedEvents(_ stories: Signal<([EngineStoryItem], Int32), NoError>, peerId: PeerId) -> AppValueSignal {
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
func chatListEventPeerIds(_ entries: [ChatListEntry], visibility: LoomTelegramReadVisibility) -> [String] {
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
    func eventStream(kind: TelegramEventKind, filter _: String = "all", peerId: PeerId? = nil, messageId _: MessageId? = nil,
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
    func messageAnalytics(peerId: PeerId, from: Int32?, to: Int32?, maxMessages: Int, topWordsLimit: Int) -> AppValueSignal {
        let capped = max(1, min(TelegramMessageAnalyticsEngine.hardMessageCap, maxMessages))
        return engine.loomReadAnalyticsMessages(peerId: peerId, from: from, to: to, limit: capped) |> mapToSignal { messages in
            Signal { subscriber in
                analyzeMessages(messages, peerId: peerId, from: from, to: to, maxMessages: capped, topWordsLimit: topWordsLimit) { result in
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
            }
        }
    }
    func rankedSearch(query: String, peerIds: [PeerId]?, filter: String, minDate: Int32?, maxDate: Int32?, count: Int, cursor: String?, visibility: LoomTelegramReadVisibility
    ) -> AppValueSignal {
        let offset = cursor.flatMap { $0.hasPrefix("r:") ? Int($0.dropFirst(2)) : nil } ?? 0, tags = messageTag(filter)
        let location: SearchMessagesLocation
        if let peerIds, peerIds.count == 1 {
            location = .peer(peerId: peerIds[0], fromId: nil, tags: tags, reactions: nil, threadId: nil, minDate: minDate, maxDate: maxDate)
        } else { location = .general(scope: .everywhere, groupId: nil, tags: tags, minDate: minDate, maxDate: maxDate, folderId: nil, communityId: nil) }
        let allowedPeers = peerIds.map { Set($0) }
        return engine.messages.searchMessages(location: location, query: query, state: nil, centerId: nil, limit: 100) |> mapToSignal { result, _ in
            Signal { subscriber in
                rankMessages(result.messages, query: query, allowedPeers: allowedPeers, filter: filter, minDate: minDate,
                             maxDate: maxDate, count: count, offset: offset, visibility: visibility) { page in
                    subscriber.putNext(page)
                    subscriber.putCompletion()
                }
            }
        }
    }
    func messageContextWindow(peerId: PeerId, messageId: MessageId, before: Int, after: Int) -> AppValueSignal {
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
    public func messageThreadTree(peerId: PeerId, rootMessageId: MessageId, maxDepth: Int, maxNodes: Int) -> AppValueSignal {
        let limit = max(1, min(200, maxNodes))
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: Int64(rootMessageId.id)), anchor: .upperBound, count: limit) |> map { view, _, _ in
            let inputs: [TelegramThreadTreeBuilder.NodeInput] = view.entries.map { entry in
                var replyId: String?
                for attr in entry.message.attributes {
                    if let reply = attr as? ReplyMessageAttribute {
                        replyId = project(reply.messageId).asString
                        break
                    }
                }
                return TelegramThreadTreeBuilder.NodeInput(
                    messageId: project(entry.message.id).text, replyToMessageId: replyId, timestamp: Int(entry.message.timestamp), value: project(entry))
            }
            return TelegramThreadTreeBuilder.build(
                peerId: telegramReadPeerKey(peerId), rootMessageId: project(rootMessageId).text, messages: inputs, maxDepth: maxDepth, maxNodes: limit)
        }
    }
    func messageReactors(messageId: MessageId, reaction: String?, count: Int, cursor _: String?) -> AppValueSignal {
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
    func messageReadReceipts(messageId: MessageId) -> AppValueSignal {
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
    public func messageLinkPreviews(peerId: PeerId, messageId: MessageId?, count: Int, cursor: TelegramReadMessageCursor?) -> AppValueSignal {
        if let messageId {
            return engine.data.subscribe(EngineItem.Messages.Message(id: messageId)) |> map { message in
                let items = message.map { Self.extractLinkPreviews(from: $0._asMessage()) } ?? []
                return TelegramPowerQueryRecords.linkPreviewPage(peerId: telegramReadPeerKey(peerId), items: items, hasEarlier: false)
            }
        }
        let anchorIndex: MessageHistoryAnchorIndex = cursor.map { .message(messageIndex($0)) } ?? .upperBound
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: anchorIndex, count: count, tag: .tag(.webPage)) |> map { view, _, _ in
            let entries = historyWindowEntries(view, count: count), items = entries.flatMap { Self.extractLinkPreviews(from: $0.message) }
            let nextCursor = view.earlierId != nil ? entries.last.flatMap(makeMessageCursor)?.string : nil
            return TelegramPowerQueryRecords.linkPreviewPage(
                peerId: telegramReadPeerKey(peerId), items: Array(items.prefix(count)), hasEarlier: view.earlierId != nil, nextCursor: nextCursor)
        }
    }
    func peerSimilarity(peerId: PeerId, count: Int, visibility: LoomTelegramReadVisibility) -> AppValueSignal {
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
    func peerUsernames(peerId: PeerId) -> AppValueSignal {
        engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)) |> map { peer in
            var list: [Value] = [], primary: String?
            if let peer {
                primary = peer.addressName
                let rawUsernames: [TelegramPeerUsername] = switch peer {
                case let .user(user): user.usernames
                case let .channel(channel): channel.usernames
                default: []
                }
                for item in rawUsernames.prefix(50) {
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
    func chatBoostsAndPremium(peerId: PeerId) -> AppValueSignal {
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
    func translateMessage(messageId: MessageId, toLang: String, tone: String) -> AppValueSignal {
        let parsedTone = TranslationTone(rawValue: tone) ?? .neutral
        return engine.data.get(EngineItem.Messages.Message(id: messageId)) |> mapToSignal { [engine] message -> AppValueSignal in
            guard let message else {
                return .single(TelegramPowerQueryRecords.messageTranslation(messageId: project(messageId).text, toLang: toLang, tone: tone,
                    originalText: "", translatedText: nil, cached: false, available: false))
            }
            for attr in message.attributes {
                if let cached = attr as? TranslationMessageAttribute, cached.toLang == toLang {
                    return .single(TelegramPowerQueryRecords.messageTranslation(messageId: project(messageId).text, toLang: toLang, tone: tone,
                        originalText: message.text, translatedText: cached.text, cached: true, available: true))
                }
            }
            return engine.messages.translate(text: message.text, toLang: toLang, entities: [], tone: parsedTone, messageId: messageId.namespace == Namespaces.Message.Cloud ? messageId : nil)
            |> map { result in
                TelegramPowerQueryRecords.messageTranslation(messageId: project(messageId).text, toLang: toLang, tone: tone,
                    originalText: message.text, translatedText: result?.0, cached: false, available: result != nil)
            } |> `catch` { _ in
                .single(TelegramPowerQueryRecords.messageTranslation(messageId: project(messageId).text, toLang: toLang, tone: tone,
                    originalText: message.text, translatedText: nil, cached: false, available: false))
            }
        }
    }
    func summarizeMessage(messageId: MessageId, toLang: String?) -> AppValueSignal {
        let summarize = engine.messages.summarizeMessage(messageId: messageId, translateToLang: toLang)
        return AppValueSignal { subscriber in summarize.start(error: { _ in subscriber.putCompletion() }, completed: { subscriber.putCompletion() }) } |> then(
            engine.data.get(EngineItem.Messages.Message(id: messageId)) |> map { message in
                var summaryText: String?, fromLang: String?
                if let message {
                    for attr in message.attributes {
                        if let summary = attr as? SummarizationMessageAttribute {
                            (fromLang, summaryText) = (summary.fromLang, summary.summary?.text ?? summary.translated.values.first?.text)
                            break
                        }
                    }
                }
                return TelegramPowerQueryRecords.messageSummarizeResult(messageId: project(messageId).text, toLang: toLang, summaryText: summaryText, fromLang: fromLang,
                    cached: summaryText != nil, available: summaryText != nil)
            })
    }
    public func messagePaginationWindow(peerId: PeerId, anchorId: MessageId?, count: Int, cursor: TelegramReadMessageCursor?, direction _: String
    ) -> AppValueSignal {
        let anchorIndex: MessageHistoryAnchorIndex
        if let cursor { anchorIndex = .message(messageIndex(cursor)) } else if let anchorId {
            anchorIndex = .message(MessageIndex(id: anchorId, timestamp: 0))
        } else { anchorIndex = .upperBound }
        return engine.loomReadHistoryView(.peer(peerId: peerId, threadId: nil), anchor: anchorIndex, count: count) |> map { view, _, _ in
            let window = projectHistoryWindow(view, count: count)
            return TelegramPowerQueryRecords.paginationWindowPage(
                peerId: telegramReadPeerKey(peerId), anchorId: anchorId.map { project($0).text }, items: window.items, windowStart: 0,
                windowEnd: window.items.count, totalKnown: window.items.count + (view.earlierId != nil ? 1 : 0),
                hasEarlier: view.earlierId != nil, hasLater: view.laterId != nil, earlierCursor: window.earlierCursor, laterCursor: window.laterCursor)
        }
    }
    private static func extractLinkPreviews(from message: Message) -> [Value] {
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
