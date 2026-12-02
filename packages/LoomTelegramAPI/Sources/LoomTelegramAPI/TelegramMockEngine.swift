import Foundation
import LoomCore

public enum TelegramMockScenario: String, CaseIterable {
    case newMessageBurst
    case editAndReact
    case typingAndRead
    case callRinging
    case storyPosted
    case writeConfirmAccept
    case writeConfirmCancel
    case adminPinDenied
}

public final class TelegramMockConfirmer: TelegramWriteConfirmer {
    public var decision: (TelegramWriteProposal) -> Bool
    public private(set) var proposals: [TelegramWriteProposal] = []
    private let lock = NSLock()

    public init(approve: Bool = true) {
        self.decision = { _ in approve }
    }

    public init(decision: @escaping (TelegramWriteProposal) -> Bool) {
        self.decision = decision
    }

    public func confirmWrite(
        _ proposal: TelegramWriteProposal,
        authority: TelegramWriteHostAuthority,
        completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void
    ) {
        lock.lock()
        proposals.append(proposal)
        let decide = decision
        lock.unlock()
        if decide(proposal) {
            completion(proposal.approve(hostAuthority: authority))
        } else {
            completion(nil)
        }
    }
}

public enum TelegramMockFixtures {
    public static func standard() -> TelegramMockEngine {
        TelegramMockEngine(preset: .standard)
    }

    public static func empty() -> TelegramMockEngine {
        TelegramMockEngine(preset: .empty)
    }

    public static func highVolume(messageCount: Int = 10_000) -> TelegramMockEngine {
        TelegramMockEngine(preset: .highVolume(messageCount))
    }

    public static func withHiddenChats(_ hiddenPeerIds: Set<String>, isPrivate: Bool = false) -> TelegramMockEngine {
        let engine = TelegramMockEngine(preset: .standard)
        engine.updateVisibility(TelegramReadVisibility(hiddenPeerIds: hiddenPeerIds, isPrivate: isPrivate))
        return engine
    }

    public static func scenario(_ scenario: TelegramMockScenario) -> (engine: TelegramMockEngine, confirmer: TelegramMockConfirmer) {
        let engine = TelegramMockEngine(preset: .standard)
        switch scenario {
        case .writeConfirmCancel:
            return (engine, TelegramMockConfirmer(approve: false))
        case .adminPinDenied:
            engine.adminPeers.removeAll()
            return (engine, TelegramMockConfirmer(approve: true))
        default:
            return (engine, TelegramMockConfirmer(approve: true))
        }
    }
}

public final class TelegramMockEngine: TelegramIncrementalBackend, TelegramWriteBackend {
    public enum Preset {
        case standard
        case empty
        case highVolume(Int)
    }

    public struct StoredMessage {
        public var id: String
        public var peerId: String
        public var authorId: String?
        public var author: Value
        public var text: String
        public var timestamp: Int
        public var isIncoming: Bool
        public var isRead: Bool
        public var isEdited: Bool
        public var editedAt: Int?
        public var isPinned: Bool
        public var replyToMessageId: String?
        public var threadId: String?
        public var reactions: [String: (count: Int, selected: Bool)]
        public var mediaKinds: [String]
        public var linkUrl: String?
        public var linkTitle: String?
        public var linkSite: String?
        public var replyToAuthorId: String? = nil
        public var entities: [Value] = []

        public var value: Value {
            let reactionValues: [Value] = reactions.keys.sorted().compactMap { key in
                guard let info = reactions[key], info.count > 0 else { return nil }
                let reactionVal: Value = key == "stars"
                    ? TelegramReadRecords.reaction(kind: "stars")
                    : (key.hasPrefix("custom:")
                       ? TelegramReadRecords.reaction(kind: "custom", value: .string(String(key.dropFirst(7))))
                       : TelegramReadRecords.reaction(kind: "emoji", value: .string(key)))
                return TelegramReadRecords.reactionCount(reaction: reactionVal, count: info.count, isSelected: info.selected)
            }
            let mediaValues: [Value] = mediaKinds.enumerated().map { idx, kind in
                TelegramReadRecords.media(kind: kind, id: .string("media:0:\(1000 + idx)"), resourceId: "res:\(1000 + idx)", image: kind == "photo" ? "photo:mock" : nil)
            }
            var entityList = entities
            if entityList.isEmpty, let url = linkUrl {
                let offset = text.range(of: url).map { text.utf16.distance(from: text.startIndex, to: $0.lowerBound) } ?? 0
                entityList.append(TelegramReadRecords.messageEntity(
                    kind: text.contains(url) ? "url" : "textUrl",
                    offset: offset,
                    length: url.utf16.count,
                    url: url
                ))
            }
            let webPageVal: Value = linkUrl.map { url in
                TelegramReadRecords.webPage(
                    url: url,
                    siteName: linkSite,
                    title: linkTitle,
                    description: text,
                    hasImage: mediaKinds.contains("photo")
                )
            } ?? .null
            return TelegramReadRecords.message(
                id: .string(id),
                peerId: .string(peerId),
                author: author,
                text: text,
                timestamp: timestamp,
                isIncoming: isIncoming,
                media: .list(mediaValues),
                isRead: isRead,
                isEdited: isEdited,
                editedAt: editedAt,
                isPinned: isPinned,
                replyToMessageId: replyToMessageId.map(Value.string) ?? .null,
                threadId: threadId.map(Value.string) ?? .null,
                reactions: .list(reactionValues),
                entities: .list(entityList),
                webPage: webPageVal,
                replyToAuthorId: replyToAuthorId.map(Value.string) ?? .null
            )
        }
    }

    private final class IncrementalSlot {
        let source: TelegramReadSource
        let peerId: String?
        let emitSnapshot: (Value) -> Void
        let emitDelta: (TelegramListDelta) -> Void
        var active = true

        init(source: TelegramReadSource, peerId: String?, emitSnapshot: @escaping (Value) -> Void, emitDelta: @escaping (TelegramListDelta) -> Void) {
            self.source = source
            self.peerId = peerId
            self.emitSnapshot = emitSnapshot
            self.emitDelta = emitDelta
        }
    }

    public let eventBus: TelegramEventBus
    public let sharedHub = TelegramSharedSubscriptionHub()
    public let journal = TelegramWriteJournal()
    public var adminPeers: Set<String> = ["peer:2:42", "peer:2:88"]
    public var peerTitles: [String: String] = [:]
    public var drafts: [String: String] = [:]
    public var mutedUntil: [String: Int?] = [:]
    public var folderPeers: [Int32: Set<String>] = [2: ["peer:2:42", "peer:2:88"]]
    public var scheduledMessages: [String: [StoredMessage]] = [:]
    public var archivedPeers: Set<String> = []
    public var pinnedChats: Set<String> = []
    public var unreadMarkedPeers: Set<String> = []
    public var contacts: [String: String] = [:]
    public var chatTitles: [String: String] = [:]
    public var chatDescriptions: [String: String] = [:]
    public var closedPolls: Set<String> = []
    public var topics: [String: [String: (title: String, isClosed: Bool)]] = [:]
    public private(set) var generatedWrites: [(operation: TelegramWriteOperation, arguments: [Value])] = []

    private let lock = NSRecursiveLock()
    private let fallbackMock: TelegramReadMockBackend
    private var visibility: TelegramReadVisibility
    private var messagesByPeer: [String: [StoredMessage]] = [:]
    private var nextMessageNumericId: Int32 = 50_000
    private var slots: [IncrementalSlot] = []
    public private(set) var upstreamStartCount = 0

    public init(preset: Preset = .standard, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        let initialVisibility = TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false)
        self.visibility = initialVisibility
        self.eventBus = TelegramEventBus(visibility: initialVisibility, now: now)
        switch preset {
        case .empty:
            self.fallbackMock = TelegramReadMockBackend(mode: .empty)
        case .standard:
            self.fallbackMock = TelegramReadMockBackend(mode: .populated)
            seedStandard()
        case let .highVolume(count):
            self.fallbackMock = TelegramReadMockBackend(mode: .populated)
            seedHighVolume(count: count)
        }
    }

    public func updateVisibility(_ visibility: TelegramReadVisibility) {
        lock.lock()
        self.visibility = visibility
        lock.unlock()
        eventBus.updateVisibility(visibility)
    }

    public func currentVisibility() -> TelegramReadVisibility {
        lock.lock()
        defer { lock.unlock() }
        return visibility
    }

    public func messages(in peerId: String) -> [StoredMessage] {
        lock.lock()
        defer { lock.unlock() }
        return messagesByPeer[peerId] ?? []
    }

    public func makeLibraries(
        pluginId: String = "app.test",
        pluginName: String = "Test Plugin",
        confirmer: TelegramWriteConfirmer? = nil,
        grants: Set<TelegramReadPermission> = Set(TelegramReadSource.allCases.map(\.permission)).union(TelegramWritePermission.all),
        limits: TelegramReadLimits = TelegramReadLimits(),
        eventLimits: TelegramEventLimits = TelegramEventLimits(),
        writeLimits: TelegramWriteLimits = TelegramWriteLimits(),
        memoryTracker: TelegramPluginMemoryTracker? = nil,
        isBackground: Bool = false,
        useSharedHub: Bool = true,
        scheduledMutePolicy: ((TelegramReadPeerID, TelegramWriteOperation, Int?) -> Bool)? = nil,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) -> LoomLibraries {
        TelegramReadLibrary.make(
            backend: self,
            writeBackend: self,
            confirmer: confirmer,
            eventBus: eventBus,
            sharedHub: useSharedHub ? sharedHub : nil,
            memoryTracker: memoryTracker,
            journal: journal,
            pluginId: pluginId,
            pluginName: pluginName,
            isBackground: isBackground,
            visibility: { [weak self] in self?.currentVisibility() ?? TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) },
            scheduledMutePolicy: scheduledMutePolicy,
            grants: grants,
            limits: limits,
            eventLimits: eventLimits,
            writeLimits: writeLimits,
            now: now
        )
    }

    public func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                      emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        startIncremental(source, arguments: arguments, emitSnapshot: emit, emitDelta: { delta in
            if let fallback = delta.fallbackSnapshot { emit(fallback()) }
        }, complete: complete)
    }

    public func startIncremental(
        _ source: TelegramReadSource,
        arguments: TelegramReadArguments,
        emitSnapshot: @escaping (Value) -> Void,
        emitDelta: @escaping (TelegramListDelta) -> Void,
        complete: @escaping () -> Void
    ) -> () -> Void {
        lock.lock()
        upstreamStartCount += 1
        let vis = visibility
        lock.unlock()

        return vis.start(source, arguments: arguments, emit: emitSnapshot, complete: complete) { filteredArgs, emit, done in
            self.startVisible(source, arguments: filteredArgs, emitSnapshot: emit, emitDelta: emitDelta, complete: done)
        }
    }

    private func startVisible(
        _ source: TelegramReadSource,
        arguments: TelegramReadArguments,
        emitSnapshot: @escaping (Value) -> Void,
        emitDelta: @escaping (TelegramListDelta) -> Void,
        complete: @escaping () -> Void
    ) -> () -> Void {
        switch source {
        case .chatsLastMessages:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let count = arguments.integer(1) ?? 30
            let slot = IncrementalSlot(source: source, peerId: peerId, emitSnapshot: emitSnapshot, emitDelta: emitDelta)
            lock.lock()
            slots.append(slot)
            let list = Array((messagesByPeer[peerId] ?? []).prefix(count)).map(\.value)
            lock.unlock()
            emitSnapshot(.list(list))
            return removeSlot(slot)

        case .analyticsMessageStats:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let from = arguments.int32(1).map(Int.init)
            let to = arguments.int32(2).map(Int.init)
            let maxMessages = arguments.integer(3) ?? 2_000
            let topWords = arguments.integer(4) ?? 20
            lock.lock()
            let samples = (messagesByPeer[peerId] ?? []).map { msg -> TelegramAnalyticsSample in
                let authorTitle: String
                if case let .record(authorRec) = msg.author, let title = authorRec["title"]?.asString {
                    authorTitle = title
                } else {
                    authorTitle = "Member"
                }
                return TelegramAnalyticsSample(
                    id: msg.id, peerId: msg.peerId, authorId: msg.authorId,
                    authorTitle: authorTitle,
                    text: msg.text, timestamp: msg.timestamp,
                    mediaKinds: msg.mediaKinds, hasLink: msg.linkUrl != nil,
                    replyToMessageId: msg.replyToMessageId
                )
            }
            lock.unlock()
            let cancelled = CancelledFlag()
            TelegramMessageAnalyticsEngine.computeAsync(
                peerId: peerId, samples: samples, from: from, to: to,
                maxMessages: maxMessages, topWordsLimit: topWords
            ) { result in
                guard !cancelled.isCancelled else { return }
                emitSnapshot(result)
                complete()
            }
            return { cancelled.cancel() }

        case .searchRanked:
            let query = arguments.string(0) ?? ""
            let peerIds = arguments.peerIds(1).map { Set($0.map(\.string)) }
            let filter = arguments.string(2) ?? "all"
            let minDate = arguments.int32(3).map(Int.init)
            let maxDate = arguments.int32(4).map(Int.init)
            let count = arguments.integer(5) ?? 30
            let offset = arguments.string(6).flatMap { $0.hasPrefix("r:") ? Int($0.dropFirst(2)) : nil } ?? 0
            lock.lock()
            let vis = visibility
            var docs: [TelegramSearchDocument] = []
            for (peer, list) in messagesByPeer {
                if vis.hidesPeer(peer) { continue }
                let title = peerTitles[peer] ?? peer
                for msg in list {
                    docs.append(TelegramSearchDocument(
                        peerId: peer, chatTitle: title, messageId: msg.id, text: msg.text,
                        timestamp: msg.timestamp, mediaKinds: msg.mediaKinds, hasLink: msg.linkUrl != nil,
                        messageValue: msg.value
                    ))
                }
            }
            lock.unlock()
            let cancelled = CancelledFlag()
            TelegramRankedSearchEngine.searchAsync(
                query: query, documents: docs, peerIds: peerIds, filter: filter,
                minDate: minDate, maxDate: maxDate, count: count, offset: offset
            ) { result in
                guard !cancelled.isCancelled else { return }
                emitSnapshot(result)
                complete()
            }
            return { cancelled.cancel() }

        case .messagesContext:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let anchorId = arguments.messageId(1)?.string ?? "message:2:42:0:7"
            let beforeCount = arguments.integer(2) ?? 10
            let afterCount = arguments.integer(3) ?? 10
            lock.lock()
            let list = messagesByPeer[peerId] ?? []
            lock.unlock()
            let idx = list.firstIndex { $0.id == anchorId }
            let anchor = idx.map { list[$0].value } ?? .null
            let after: [Value]
            let before: [Value]
            let hasEarlier: Bool
            let hasLater: Bool
            if let idx {
                let afterStart = max(0, idx - afterCount)
                after = Array(list[afterStart..<idx]).map(\.value)
                let beforeEnd = min(list.count, idx + 1 + beforeCount)
                before = Array(list[(idx + 1)..<beforeEnd]).map(\.value)
                hasLater = afterStart > 0
                hasEarlier = beforeEnd < list.count
            } else {
                after = []
                before = []
                hasEarlier = false
                hasLater = false
            }
            emitSnapshot(TelegramPowerQueryRecords.messageContextWindow(
                peerId: peerId, anchorId: anchorId, anchor: anchor,
                before: before, after: after, hasEarlier: hasEarlier, hasLater: hasLater,
                earlierCursor: hasEarlier ? "m:2:42:0:5:1795252800" : nil,
                laterCursor: hasLater ? "m:2:42:0:8:1795350000" : nil
            ))
            return {}

        case .messagesThreadTree:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let rootId = arguments.messageId(1)?.string ?? "message:2:42:0:7"
            let maxDepth = arguments.integer(2) ?? 4
            let maxNodes = arguments.integer(3) ?? 100
            lock.lock()
            let inputs = (messagesByPeer[peerId] ?? []).map {
                TelegramThreadTreeBuilder.NodeInput(messageId: $0.id, replyToMessageId: $0.replyToMessageId, timestamp: $0.timestamp, value: $0.value)
            }
            lock.unlock()
            emitSnapshot(TelegramThreadTreeBuilder.build(peerId: peerId, rootMessageId: rootId, messages: inputs, maxDepth: maxDepth, maxNodes: maxNodes))
            return {}

        case .messagesWindow:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let anchorId = arguments.messageId(1)?.string
            let count = arguments.integer(2) ?? 50
            let cursor = arguments.messageCursor(3)
            let direction = arguments.string(4) ?? "around"
            lock.lock()
            let all = messagesByPeer[peerId] ?? []
            lock.unlock()
            var start = 0
            if let cursor, let pos = all.firstIndex(where: { $0.id == cursor.messageId.string }) {
                start = direction == "later" ? max(0, pos - count) : min(all.count, pos + 1)
            } else if let anchorId, let pos = all.firstIndex(where: { $0.id == anchorId }) {
                start = max(0, pos - count / 2)
            }
            let end = min(all.count, start + count)
            let slice = start < end ? Array(all[start..<end]) : []
            let earlierCursor: String? = end < all.count ? slice.last.flatMap { msg in
                TelegramReadMessageID(msg.id).map { TelegramReadMessageCursor(messageId: $0, timestamp: Int32(msg.timestamp)).string }
            } : nil
            let laterCursor: String? = start > 0 ? slice.first.flatMap { msg in
                TelegramReadMessageID(msg.id).map { TelegramReadMessageCursor(messageId: $0, timestamp: Int32(msg.timestamp)).string }
            } : nil
            emitSnapshot(TelegramPowerQueryRecords.paginationWindowPage(
                peerId: peerId, anchorId: anchorId, items: slice.map(\.value),
                windowStart: start, windowEnd: end, totalKnown: all.count,
                hasEarlier: end < all.count, hasLater: start > 0,
                earlierCursor: earlierCursor, laterCursor: laterCursor
            ))
            return {}

        case .messagesLinkPreviews:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let filterMsgId = arguments.messageId(1)?.string
            let count = arguments.integer(2) ?? 30
            lock.lock()
            let previews = (messagesByPeer[peerId] ?? []).compactMap { msg -> Value? in
                if let filterMsgId, msg.id != filterMsgId { return nil }
                guard let url = msg.linkUrl else { return nil }
                return TelegramPowerQueryRecords.linkPreviewItem(
                    messageId: msg.id, timestamp: msg.timestamp, url: url,
                    displayUrl: url.replacingOccurrences(of: "https://", with: ""),
                    siteName: msg.linkSite ?? "Telegram", title: msg.linkTitle ?? msg.text,
                    description: msg.text, type: "article", hasImage: true, image: "photo:preview_\(msg.id)"
                )
            }
            lock.unlock()
            emitSnapshot(TelegramPowerQueryRecords.linkPreviewPage(peerId: peerId, items: Array(previews.prefix(count)), hasEarlier: false))
            return {}

        case .messagesUnseenReplies:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let count = arguments.integer(1) ?? 30
            lock.lock()
            let all = messagesByPeer[peerId] ?? []
            lock.unlock()
            let replies = all.filter { $0.isIncoming && !$0.isRead && $0.replyToMessageId != nil }
            let chosen = replies.isEmpty ? all.filter { $0.replyToMessageId != nil } : replies
            emitSnapshot(TelegramReadRecords.page(items: .list(Array(chosen.prefix(count)).map(\.value)), hasEarlier: false))
            return {}

        default:
            return fallbackMock.start(source, arguments: arguments, emit: emitSnapshot, complete: complete)
        }
    }

    public func pushIncrementalInsert(peerId: String, message: StoredMessage, at index: Int = 0) {
        lock.lock()
        var list = messagesByPeer[peerId] ?? []
        let clamped = max(0, min(list.count, index))
        list.insert(message, at: clamped)
        messagesByPeer[peerId] = list
        let targets = slots.filter { $0.active && $0.source == .chatsLastMessages && $0.peerId == peerId }
        lock.unlock()
        let delta = TelegramListDelta(field: nil, ops: [.insert(at: clamped, record: message.value)], fallbackSnapshot: {
            .list(self.messages(in: peerId).map(\.value))
        })
        for slot in targets {
            slot.emitDelta(delta)
        }
    }

    public func pushIncrementalPatch(peerId: String, messageId: String, fields: [String: Value]) {
        lock.lock()
        guard var list = messagesByPeer[peerId], let idx = list.firstIndex(where: { $0.id == messageId }) else {
            lock.unlock()
            return
        }
        if let text = fields["text"]?.asString { list[idx].text = text }
        if case let .bool(edited)? = fields["isEdited"] { list[idx].isEdited = edited }
        if let editedAt = fields["editedAt"]?.asInt { list[idx].editedAt = editedAt }
        if case let .bool(isRead)? = fields["isRead"] { list[idx].isRead = isRead }
        if case let .bool(isPinned)? = fields["isPinned"] { list[idx].isPinned = isPinned }
        messagesByPeer[peerId] = list
        let targets = slots.filter { $0.active && $0.source == .chatsLastMessages && $0.peerId == peerId }
        lock.unlock()
        let delta = TelegramListDelta(field: nil, ops: [.patch(key: .string(messageId), fields: fields, at: idx)], fallbackSnapshot: {
            .list(self.messages(in: peerId).map(\.value))
        })
        for slot in targets {
            slot.emitDelta(delta)
        }
    }

    public func pushIncrementalRemove(peerId: String, messageId: String) {
        lock.lock()
        guard var list = messagesByPeer[peerId], let idx = list.firstIndex(where: { $0.id == messageId }) else {
            lock.unlock()
            return
        }
        list.remove(at: idx)
        messagesByPeer[peerId] = list
        let targets = slots.filter { $0.active && $0.source == .chatsLastMessages && $0.peerId == peerId }
        lock.unlock()
        let delta = TelegramListDelta(field: nil, ops: [.remove(key: .string(messageId), at: idx)], fallbackSnapshot: {
            .list(self.messages(in: peerId).map(\.value))
        })
        for slot in targets {
            slot.emitDelta(delta)
        }
    }

    public func pushIncrementalMove(peerId: String, messageId: String, to destination: Int) {
        lock.lock()
        guard var list = messagesByPeer[peerId], let src = list.firstIndex(where: { $0.id == messageId }), list.count > 1 else {
            lock.unlock()
            return
        }
        let dst = max(0, min(list.count - 1, destination))
        let moved = list.remove(at: src)
        list.insert(moved, at: dst)
        messagesByPeer[peerId] = list
        let targets = slots.filter { $0.active && $0.source == .chatsLastMessages && $0.peerId == peerId }
        lock.unlock()
        let delta = TelegramListDelta(field: nil, ops: [.move(key: .string(messageId), to: dst, from: src)], fallbackSnapshot: {
            .list(self.messages(in: peerId).map(\.value))
        })
        for slot in targets {
            slot.emitDelta(delta)
        }
    }

    public func resolvePeerTitle(_ peerId: TelegramReadPeerID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return peerTitles[peerId.string]
    }

    public func canPinMessages(in peerId: TelegramReadPeerID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return adminPeers.contains(peerId.string)
    }

    public func hasAdminRight(_ right: TelegramWriteAdminRight, in peerId: TelegramReadPeerID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return adminPeers.contains(peerId.string)
    }

    public func ownMessageTexts(_ ids: [TelegramReadMessageID]) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        let texts = ids.compactMap { id -> String? in
            guard let message = messagesByPeer[id.peer.string]?.first(where: { $0.id == id.string }), !message.isIncoming else { return nil }
            return message.text
        }
        return texts.count == ids.count ? texts : nil
    }

    public func forwardPreview(_ ids: [TelegramReadMessageID]) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        let texts = ids.compactMap { id in messagesByPeer[id.peer.string]?.first { $0.id == id.string }?.text }
        return texts.count == ids.count ? texts : nil
    }

    public func executeWrite(
        _ operation: TelegramWriteOperation,
        arguments: TelegramReadArguments,
        completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void
    ) {
        lock.lock()
        defer { lock.unlock() }
        let ts = 1_795_400_000

        switch operation {
        case .sendText:
            guard let peer = arguments.peerId(0), let text = arguments.string(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            nextMessageNumericId += 1
            let msgId = TelegramReadMessageID(peer: peer, namespace: 0, id: nextMessageNumericId).string
            let stored = StoredMessage(
                id: msgId, peerId: peer.string, authorId: "peer:0:1",
                author: TelegramReadRecords.peer(id: "peer:0:1", kind: "user", title: "Demo Account"),
                text: text, timestamp: ts, isIncoming: false, isRead: false, isEdited: false,
                editedAt: nil, isPinned: false, replyToMessageId: arguments.messageId(2)?.string,
                threadId: arguments.int64(3).map(String.init), reactions: [:], mediaKinds: [],
                linkUrl: nil, linkTitle: nil, linkSite: nil
            )
            messagesByPeer[peer.string, default: []].insert(stored, at: 0)
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["messageId": .string(msgId), "peerId": .string(peer.string), "text": .string(text)]),
                undoPayload: .record(["peerId": .string(peer.string), "messageIds": .list([.string(msgId)])])
            )))

        case .reply:
            guard let peer = arguments.peerId(0), let replyTo = arguments.messageId(1), let text = arguments.string(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            nextMessageNumericId += 1
            let msgId = TelegramReadMessageID(peer: peer, namespace: 0, id: nextMessageNumericId).string
            let stored = StoredMessage(
                id: msgId, peerId: peer.string, authorId: "peer:0:1",
                author: TelegramReadRecords.peer(id: "peer:0:1", kind: "user", title: "Demo Account"),
                text: text, timestamp: ts, isIncoming: false, isRead: false, isEdited: false,
                editedAt: nil, isPinned: false, replyToMessageId: replyTo.string,
                threadId: arguments.int64(3).map(String.init), reactions: [:], mediaKinds: [],
                linkUrl: nil, linkTitle: nil, linkSite: nil
            )
            messagesByPeer[peer.string, default: []].insert(stored, at: 0)
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["messageId": .string(msgId), "peerId": .string(peer.string), "replyToMessageId": .string(replyTo.string)]),
                undoPayload: .record(["peerId": .string(peer.string), "messageIds": .list([.string(msgId)])])
            )))

        case .forward:
            guard let fromPeer = arguments.peerId(0), let ids = arguments.messageIds(1), let toPeer = arguments.peerId(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            var createdIds: [String] = []
            for sourceId in ids {
                nextMessageNumericId += 1
                let newId = TelegramReadMessageID(peer: toPeer, namespace: 0, id: nextMessageNumericId).string
                let originalText = messagesByPeer[fromPeer.string]?.first(where: { $0.id == sourceId.string })?.text ?? "Forwarded message"
                let stored = StoredMessage(
                    id: newId, peerId: toPeer.string, authorId: "peer:0:1",
                    author: TelegramReadRecords.peer(id: "peer:0:1", kind: "user", title: "Demo Account"),
                    text: originalText, timestamp: ts, isIncoming: false, isRead: false, isEdited: false,
                    editedAt: nil, isPinned: false, replyToMessageId: nil, threadId: nil,
                    reactions: [:], mediaKinds: [], linkUrl: nil, linkTitle: nil, linkSite: nil
                )
                messagesByPeer[toPeer.string, default: []].insert(stored, at: 0)
                createdIds.append(newId)
            }
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["peerId": .string(toPeer.string), "forwardedMessageIds": .list(createdIds.map(Value.string))]),
                undoPayload: .record(["peerId": .string(toPeer.string), "messageIds": .list(createdIds.map(Value.string))])
            )))

        case .react:
            guard let msgId = arguments.messageId(0), let reaction = arguments.string(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let remove = arguments.bool(2) == true
            var list = messagesByPeer[msgId.peer.string] ?? []
            var hadSelected = false
            if let idx = list.firstIndex(where: { $0.id == msgId.string }) {
                let prev = list[idx].reactions[reaction] ?? (0, false)
                hadSelected = prev.selected
                if remove {
                    list[idx].reactions[reaction] = (max(0, prev.count - (prev.selected ? 1 : 0)), false)
                } else {
                    list[idx].reactions[reaction] = (prev.count + (prev.selected ? 0 : 1), true)
                }
                messagesByPeer[msgId.peer.string] = list
            }
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["messageId": .string(msgId.string), "reaction": .string(reaction), "removed": .bool(remove)]),
                undoPayload: .record(["messageId": .string(msgId.string), "reaction": .string(reaction), "restoreSelected": .bool(hadSelected)])
            )))

        case .markRead:
            guard let peer = arguments.peerId(0) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            if var list = messagesByPeer[peer.string] {
                for i in list.indices { list[i].isRead = true }
                messagesByPeer[peer.string] = list
            }
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["peerId": .string(peer.string), "markedRead": .bool(true)]),
                undoPayload: nil
            )))

        case .saveDraft:
            guard let peer = arguments.peerId(0), let text = arguments.string(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let previous = drafts[peer.string] ?? ""
            drafts[peer.string] = text
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["peerId": .string(peer.string), "text": .string(text)]),
                undoPayload: .record(["peerId": .string(peer.string), "previousDraft": .string(previous)])
            )))

        case .pin, .unpin:
            guard let peer = arguments.peerId(0), let msgId = arguments.messageId(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let pinState = operation == .pin
            var previousPin = !pinState
            if var list = messagesByPeer[peer.string], let idx = list.firstIndex(where: { $0.id == msgId.string }) {
                previousPin = list[idx].isPinned
                list[idx].isPinned = pinState
                messagesByPeer[peer.string] = list
            }
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["peerId": .string(peer.string), "messageId": .string(msgId.string), "isPinned": .bool(pinState)]),
                undoPayload: .record(["peerId": .string(peer.string), "messageId": .string(msgId.string), "previousPinned": .bool(previousPin)])
            )))

        case .addToFolder:
            guard let folderId = arguments.int32(0), let peer = arguments.peerId(1) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let already = folderPeers[folderId]?.contains(peer.string) == true
            folderPeers[folderId, default: []].insert(peer.string)
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["folderId": .int(Int(folderId)), "peerId": .string(peer.string)]),
                undoPayload: .record(["folderId": .int(Int(folderId)), "peerId": .string(peer.string), "wasPresent": .bool(already)])
            )))

        case .mute, .unmute:
            guard let peer = arguments.peerId(0) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            let prev = mutedUntil[peer.string] ?? nil
            if operation == .mute {
                let dur = arguments.integer(1) ?? Int(Int32.max)
                mutedUntil[peer.string] = dur == 0 ? nil : (ts + dur)
            } else {
                mutedUntil[peer.string] = nil
            }
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["peerId": .string(peer.string), "isMuted": .bool(operation == .mute)]),
                undoPayload: .record(["peerId": .string(peer.string), "previousMutedUntil": prev.map(Value.int) ?? .null])
            )))

        case .scheduleMessage:
            guard let peer = arguments.peerId(0), let text = arguments.string(1), let scheduleAt = arguments.integer(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            nextMessageNumericId += 1
            let msgId = TelegramReadMessageID(peer: peer, namespace: 4, id: nextMessageNumericId).string
            let stored = StoredMessage(
                id: msgId, peerId: peer.string, authorId: "peer:0:1",
                author: TelegramReadRecords.peer(id: "peer:0:1", kind: "user", title: "Demo Account"),
                text: text, timestamp: scheduleAt, isIncoming: false, isRead: false, isEdited: false,
                editedAt: nil, isPinned: false, replyToMessageId: arguments.messageId(3)?.string,
                threadId: arguments.int64(4).map(String.init), reactions: [:], mediaKinds: [],
                linkUrl: nil, linkTitle: nil, linkSite: nil
            )
            scheduledMessages[peer.string, default: []].append(stored)
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["messageId": .string(msgId), "peerId": .string(peer.string), "scheduleAt": .int(scheduleAt)]),
                undoPayload: .record(["peerId": .string(peer.string), "messageId": .string(msgId)])
            )))

        case .createPoll:
            guard let peer = arguments.peerId(0), let question = arguments.string(1), let options = arguments.strings(2) else {
                completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
                return
            }
            nextMessageNumericId += 1
            let msgId = TelegramReadMessageID(peer: peer, namespace: 0, id: nextMessageNumericId).string
            let stored = StoredMessage(
                id: msgId, peerId: peer.string, authorId: "peer:0:1",
                author: TelegramReadRecords.peer(id: "peer:0:1", kind: "user", title: "Demo Account"),
                text: question, timestamp: ts, isIncoming: false, isRead: false, isEdited: false,
                editedAt: nil, isPinned: false, replyToMessageId: nil,
                threadId: arguments.int64(6).map(String.init), reactions: [:], mediaKinds: ["poll"],
                linkUrl: nil, linkTitle: nil, linkSite: nil
            )
            messagesByPeer[peer.string, default: []].insert(stored, at: 0)
            completion(.success(TelegramWriteExecutionResult(
                result: .record(["messageId": .string(msgId), "peerId": .string(peer.string), "question": .string(question), "optionCount": .int(options.count)]),
                undoPayload: .record(["peerId": .string(peer.string), "messageIds": .list([.string(msgId)])])
            )))

        case .undo:
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))

        default:
            generatedWrites.append((operation, arguments.rawValues))
            let outcome = applyGeneratedWrite(operation, arguments: arguments)
            let undo = operation.isUndoable
                ? TelegramWriteUndoPayload.make(operation, arguments: arguments, previous: outcome.previous)
                : nil
            completion(.success(TelegramWriteExecutionResult(
                result: TelegramWriteUndoPayload.result(operation, arguments: arguments, extra: outcome.extra),
                undoPayload: undo
            )))
        }
    }

    private func toggle(_ set: inout Set<String>, _ key: String, _ included: Bool) -> Value {
        let previous = set.contains(key)
        if included { set.insert(key) } else { set.remove(key) }
        return .bool(previous)
    }

    private func applyGeneratedWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments) -> (previous: Value, extra: [String: Value]) {
        let peer = arguments.peerId(0)?.string ?? ""
        switch operation {
        case .editMessage:
            guard let id = arguments.messageId(0), let text = arguments.string(1),
                  var list = messagesByPeer[id.peer.string], let index = list.firstIndex(where: { $0.id == id.string }) else { return (.null, [:]) }
            let previous = list[index].text
            list[index].text = text
            list[index].isEdited = true
            messagesByPeer[id.peer.string] = list
            return (.string(previous), [:])
        case .deleteMessages:
            let ids = Set((arguments.messageIds(1) ?? []).map(\.string))
            messagesByPeer[peer]?.removeAll { ids.contains($0.id) }
            return (.null, [:])
        case .closePoll:
            if let id = arguments.messageId(0) { closedPolls.insert(id.string) }
            return (.null, [:])
        case .archiveChat:
            return (toggle(&archivedPeers, peer, true), [:])
        case .unarchiveChat:
            return (toggle(&archivedPeers, peer, false), [:])
        case .pinChat:
            return (toggle(&pinnedChats, peer, true), [:])
        case .unpinChat:
            return (toggle(&pinnedChats, peer, false), [:])
        case .markChatUnread:
            return (toggle(&unreadMarkedPeers, peer, true), [:])
        case .removeFromFolder:
            let target = arguments.peerId(1)?.string ?? ""
            let folder = arguments.int32(0) ?? 0
            let previous = folderPeers[folder]?.remove(target) != nil
            return (.bool(previous), [:])
        case .setChatTitle:
            let previous = chatTitles[peer] ?? peerTitles[peer] ?? ""
            chatTitles[peer] = arguments.string(1)
            return (.string(previous), [:])
        case .setChatDescription:
            let previous = chatDescriptions[peer].map(Value.string) ?? .null
            chatDescriptions[peer] = arguments.string(1)
            return (previous, [:])
        case .createTopic:
            nextMessageNumericId += 1
            let threadId = String(nextMessageNumericId)
            topics[peer, default: [:]][threadId] = (arguments.string(1) ?? "", false)
            return (.string(threadId), ["threadId": .string(threadId)])
        case .closeTopic, .reopenTopic:
            let threadId = arguments.int64(1).map(String.init) ?? ""
            if let topic = topics[peer]?[threadId] {
                topics[peer]?[threadId] = (topic.title, operation == .closeTopic)
            }
            return (.null, [:])
        case .addContact:
            let previous = contacts[peer].map(Value.string) ?? .null
            let name = [arguments.string(1) ?? "", arguments.string(2) ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            contacts[peer] = name
            return (previous, [:])
        default:
            return (.null, [:])
        }
    }

    private func revertGeneratedWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value) -> Bool {
        let peer = arguments.peerId(0)?.string ?? ""
        switch operation {
        case .editMessage:
            guard let id = arguments.messageId(0), var list = messagesByPeer[id.peer.string],
                  let index = list.firstIndex(where: { $0.id == id.string }), let text = previous.asString else { return false }
            list[index].text = text
            messagesByPeer[id.peer.string] = list
        case .archiveChat, .unarchiveChat:
            _ = toggle(&archivedPeers, peer, operation == .unarchiveChat)
        case .pinChat, .unpinChat:
            _ = toggle(&pinnedChats, peer, previous == .bool(true))
        case .markChatUnread:
            _ = toggle(&unreadMarkedPeers, peer, false)
        case .removeFromFolder:
            if previous == .bool(true), let folder = arguments.int32(0), let target = arguments.peerId(1) {
                folderPeers[folder, default: []].insert(target.string)
            }
        case .setChatTitle:
            chatTitles[peer] = previous.asString
        case .setChatDescription:
            chatDescriptions[peer] = previous.asString
        case .createTopic:
            guard let threadId = previous.asString else { return false }
            topics[peer]?[threadId] = nil
        case .closeTopic, .reopenTopic:
            let threadId = arguments.int64(1).map(String.init) ?? ""
            if let topic = topics[peer]?[threadId] {
                topics[peer]?[threadId] = (topic.title, operation == .reopenTopic)
            }
        case .addContact:
            contacts[peer] = previous.asString
        default:
            return false
        }
        return true
    }

    public func executeUndo(
        originalOperation: TelegramWriteOperation,
        undoPayload: Value,
        completion: @escaping (Result<Value, TelegramAPIError>) -> Void
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard case let .record(payload) = undoPayload else {
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
            return
        }
        if originalOperation.isGenerated {
            guard let restored = TelegramWriteUndoPayload.restore(originalOperation, from: undoPayload),
                  revertGeneratedWrite(originalOperation, arguments: restored.arguments, previous: restored.previous) else {
                completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
                return
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
            return
        }
        switch originalOperation {
        case .sendText, .reply, .forward, .createPoll:
            if let peer = payload["peerId"]?.asString, case let .list(ids)? = payload["messageIds"] {
                let idSet = Set(ids.compactMap(\.asString))
                messagesByPeer[peer]?.removeAll { idSet.contains($0.id) }
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        case .react:
            if let msgId = payload["messageId"]?.asString,
               let parsed = TelegramReadMessageID(msgId),
               let reaction = payload["reaction"]?.asString,
               case let .bool(restore)? = payload["restoreSelected"],
               var list = messagesByPeer[parsed.peer.string],
               let idx = list.firstIndex(where: { $0.id == msgId }) {
                let prev = list[idx].reactions[reaction] ?? (0, false)
                if prev.selected != restore {
                    let nextCount = max(0, prev.count + (restore ? 1 : -1))
                    list[idx].reactions[reaction] = (nextCount, restore)
                    messagesByPeer[parsed.peer.string] = list
                }
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        case .saveDraft:
            if let peer = payload["peerId"]?.asString {
                drafts[peer] = payload["previousDraft"]?.asString ?? ""
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        case .pin, .unpin:
            if let peer = payload["peerId"]?.asString,
               let msgId = payload["messageId"]?.asString,
               case let .bool(prev)? = payload["previousPinned"],
               var list = messagesByPeer[peer],
               let idx = list.firstIndex(where: { $0.id == msgId }) {
                list[idx].isPinned = prev
                messagesByPeer[peer] = list
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        case .addToFolder:
            if let folderId = payload["folderId"]?.asInt,
               let peer = payload["peerId"]?.asString,
               payload["wasPresent"] != .bool(true) {
                folderPeers[Int32(folderId)]?.remove(peer)
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        case .mute, .unmute:
            if let peer = payload["peerId"]?.asString {
                mutedUntil[peer] = payload["previousMutedUntil"]?.asInt
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        case .scheduleMessage:
            if let peer = payload["peerId"]?.asString, let msgId = payload["messageId"]?.asString {
                scheduledMessages[peer]?.removeAll { $0.id == msgId }
            }
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        default:
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
        }
    }

    private func removeSlot(_ slot: IncrementalSlot) -> () -> Void {
        return { [weak self, weak slot] in
            guard let self, let slot else { return }
            self.lock.lock()
            slot.active = false
            self.slots.removeAll { !$0.active }
            self.lock.unlock()
        }
    }

    private func seedStandard() {
        peerTitles = [
            "peer:2:42": "Design Systems",
            "peer:2:88": "Loom Releases",
            "peer:0:9": "Avery Chen",
            "peer:0:12": "Sam Patel",
            "peer:0:500": "Loom Helper Bot",
        ]
        let avery = TelegramReadRecords.peer(id: "peer:0:9", kind: "user", title: "Avery Chen", username: .string("avery"))
        let sam = TelegramReadRecords.peer(id: "peer:0:12", kind: "user", title: "Sam Patel", username: .string("sampatel"))
        messagesByPeer["peer:2:42"] = [
            StoredMessage(
                id: "message:2:42:0:9", peerId: "peer:2:42", authorId: "peer:0:12", author: sam,
                text: "Confirmed write sheets render in the host app so plugins never auto-confirm.",
                timestamp: 1_795_346_400, isIncoming: true, isRead: true, isEdited: false, editedAt: nil,
                isPinned: false, replyToMessageId: "message:2:42:0:8", threadId: "7",
                reactions: ["🔥": (2, false)], mediaKinds: [], linkUrl: nil, linkTitle: nil, linkSite: nil,
                replyToAuthorId: "peer:0:9"
            ),
            StoredMessage(
                id: "message:2:42:0:8", peerId: "peer:2:42", authorId: "peer:0:9", author: avery,
                text: "Follow-up on Loom incremental keyed list ops benchmark https://telegram.org/blog/loom",
                timestamp: 1_795_344_600, isIncoming: true, isRead: true, isEdited: false, editedAt: nil,
                isPinned: false, replyToMessageId: "message:2:42:0:7", threadId: "7",
                reactions: ["👍": (4, true)], mediaKinds: ["photo"],
                linkUrl: "https://telegram.org/blog/loom", linkTitle: "Loom Declarative UI Engine", linkSite: "Telegram Blog"
            ),
            StoredMessage(
                id: "message:2:42:0:7", peerId: "peer:2:42", authorId: "peer:0:9", author: avery,
                text: "Shipped the Loom TelegramEngine Round 3 release with events, power queries, and confirmed writes.",
                timestamp: 1_795_342_800, isIncoming: true, isRead: true, isEdited: true, editedAt: 1_795_343_100,
                isPinned: true, replyToMessageId: nil, threadId: "7",
                reactions: ["🔥": (5, true), "⭐": (3, false)], mediaKinds: ["photo"],
                linkUrl: "https://t.me/loom_releases/7", linkTitle: "Loom Releases #7", linkSite: "Telegram"
            ),
            StoredMessage(
                id: "message:2:42:0:6", peerId: "peer:2:42", authorId: "peer:0:12", author: sam,
                text: "Verified 0 px diff on PieChart and LazyGrid release notes.",
                timestamp: 1_795_339_200, isIncoming: false, isRead: true, isEdited: false, editedAt: nil,
                isPinned: false, replyToMessageId: "message:2:42:0:7", threadId: "7",
                reactions: ["⭐": (3, false)], mediaKinds: ["file"], linkUrl: nil, linkTitle: nil, linkSite: nil
            ),
            StoredMessage(
                id: "message:2:42:0:5", peerId: "peer:2:42", authorId: "peer:0:9", author: avery,
                text: "Kickoff notes and cursor pagination checklist #loom #swift",
                timestamp: 1_795_252_800, isIncoming: true, isRead: true, isEdited: false, editedAt: nil,
                isPinned: false, replyToMessageId: nil, threadId: nil,
                reactions: [:], mediaKinds: [], linkUrl: nil, linkTitle: nil, linkSite: nil
            ),
        ]
        messagesByPeer["peer:2:88"] = [
            StoredMessage(
                id: "message:2:88:0:22", peerId: "peer:2:88", authorId: "peer:2:88",
                author: TelegramReadRecords.peer(id: "peer:2:88", kind: "channel", title: "Loom Releases", username: .string("loom_releases")),
                text: "Loom 3.0 release candidate: ranked search across chats and off-main analytics.",
                timestamp: 1_795_335_000, isIncoming: true, isRead: false, isEdited: false, editedAt: nil,
                isPinned: true, replyToMessageId: nil, threadId: nil,
                reactions: ["🔥": (12, false)], mediaKinds: ["video"],
                linkUrl: "https://t.me/loom_releases/22", linkTitle: "Loom 3.0 Release Candidate", linkSite: "Telegram"
            ),
        ]
    }

    private func seedHighVolume(count: Int) {
        seedStandard()
        let avery = TelegramReadRecords.peer(id: "peer:0:9", kind: "user", title: "Avery Chen", username: .string("avery"))
        let sam = TelegramReadRecords.peer(id: "peer:0:12", kind: "user", title: "Sam Patel", username: .string("sampatel"))
        var list: [StoredMessage] = []
        list.reserveCapacity(count)
        for i in 0..<count {
            let num = count - i
            let isAvery = (num & 1) == 0
            list.append(StoredMessage(
                id: "message:2:42:0:\(num)",
                peerId: "peer:2:42",
                authorId: isAvery ? "peer:0:9" : "peer:0:12",
                author: isAvery ? avery : sam,
                text: "Loom high-volume benchmark message #\(num) release swift performance",
                timestamp: 1_795_000_000 + num * 10,
                isIncoming: isAvery,
                isRead: true,
                isEdited: false,
                editedAt: nil,
                isPinned: false,
                replyToMessageId: nil,
                threadId: nil,
                reactions: [:],
                mediaKinds: num % 7 == 0 ? ["photo"] : (num % 11 == 0 ? ["file"] : []),
                linkUrl: num % 23 == 0 ? "https://t.me/design_loom/\(num)" : nil,
                linkTitle: nil,
                linkSite: nil
            ))
        }
        messagesByPeer["peer:2:42"] = list
    }

    private final class CancelledFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }
}
