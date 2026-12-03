import AppKit
import Foundation
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import HiddenChats

public final class LocalAgentMessageHooks {
    public static let shared = LocalAgentMessageHooks()
    static let batchDelay: Double = 2
    static let maximumBatch = 20
    static let sweepInterval: Double = 60
    static let sweepChats: Int32 = 50
    static let stateFile = "agent-hook-events.json"

    private let disposable = MetaDisposable()
    private let downloadsDisposable = MetaDisposable()
    private let reactionsDisposable = MetaDisposable()
    private let storiesDisposable = MetaDisposable()
    private let topsDisposable = MetaDisposable()
    private let hookListDisposable = MetaDisposable()
    private let connectionDisposable = MetaDisposable()
    private let sweepDisposable = MetaDisposable()
    private var storyTimestamps: [PeerId: Int32]?
    private var seenDownloads: Set<String>?
    private let queue = Queue(name: "LocalAgentMessageHooks")
    private var pending: [String: (event: LocalAgentAppHook.Event, chat: Int64, kind: String, title: String, messages: [[String: Any]])] = [:]
    private var store: LocalAgentHookStore?
    private var postbox: Postbox?
    private var engine: TelegramEngine?
    private var accountPeerId: PeerId?
    private var scheduled: Set<PeerId> = []
    private var watchedTops: [PeerId: Int32] = [:]
    private var watchedPeers: Set<PeerId> = []
    private var wakeObserver: NSObjectProtocol?
    private var passcodeObserver: NSObjectProtocol?
    private var sweepTimer: SwiftSignalKit.Timer?
    private var draining = false
    private var retryScheduled = false
    private var backoff: Double = 1

    public func start(context: any AccountContextProtocol) {
        let accountPeerId = context.peerId
        let url = URL(fileURLWithPath: context.account.basePath).appendingPathComponent(LocalAgentMessageHooks.stateFile)
        let postbox = context.account.postbox
        let engine = context.engine
        queue.async { [weak self] in
            guard let self else {
                return
            }
            let store = LocalAgentHookStore(url: url)
            self.store = store
            self.publish(store)
            self.postbox = postbox
            self.engine = engine
            self.accountPeerId = accountPeerId
            self.draining = false
            self.watchedTops = [:]
            self.watchedPeers = []
            self.backoff = 1
            self.watch()
            self.catchUpAll(reason: "launch")
            self.sweep(reason: "launch")
            self.drain()
        }
        if passcodeObserver == nil {
            passcodeObserver = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: nil) { [weak self] notification in
                guard let gate = notification.object as? LocalAgentPasscodeGate, gate === LocalAgentPasscodeGate.shared, !gate.isLocked else {
                    return
                }
                self?.queue.async { [weak self] in
                    self?.drain()
                }
            }
        }
        disposable.set((context.account.stateManager.notificationMessages |> deliverOn(queue)).start(next: { [weak self] batches in
            guard let self else {
                return
            }
            var peers: [PeerId] = []
            for (messages, _, _, _) in batches {
                for message in messages where message.flags.contains(.Incoming) {
                    peers.append(message.id.peerId)
                }
            }
            self.schedule(peers)
        }))
        hookListDisposable.set((AIAssistantService.shared.appHookList |> deliverOn(queue)).start(next: { [weak self] hooks in
            self?.hooksChanged(hooks)
        }))
        connectionDisposable.set((AIAssistantService.shared.connection |> map { $0.isOnline } |> distinctUntilChanged |> deliverOn(queue)).start(next: { [weak self] online in
            guard let self, online else {
                return
            }
            self.backoff = 1
            self.catchUpAll(reason: "Dictator connected")
            self.drain()
        }))
        Queue.mainQueue().async { [weak self] in
            guard let self else {
                return
            }
            if let observer = self.wakeObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil, using: { [weak self] _ in
                self?.queue.async {
                    self?.catchUpAll(reason: "wake")
                    self?.sweep(reason: "wake")
                    self?.drain()
                }
            })
        }
        let timer = SwiftSignalKit.Timer(timeout: LocalAgentMessageHooks.sweepInterval, repeat: true, completion: { [weak self] in
            self?.sweep(reason: nil)
            self?.drain()
        }, queue: queue)
        queue.async { [weak self] in
            self?.sweepTimer?.invalidate()
            self?.sweepTimer = timer
            timer.start()
        }
        reactionsDisposable.set((context.account.stateManager.reactionNotifications |> deliverOn(queue)).start(next: { [weak self] reactions in
            guard let self, AIAssistantService.shared.hasAppHooks else {
                return
            }
            for reaction in reactions {
                self.forwardReaction(author: reaction.reactionAuthor, reaction: reaction.reaction, message: reaction.message, accountPeerId: accountPeerId)
            }
        }))
        let stories = AIAssistantService.shared.appHookEvents
            |> map { $0.contains(.storyPosted) }
            |> distinctUntilChanged
            |> mapToSignal { watching -> Signal<[EngineStorySubscriptions.Item]?, NoError> in
                guard watching else {
                    return .single(nil)
                }
                return engine.messages.storySubscriptions(isHidden: false) |> map { Optional($0.items) }
            }
        queue.async { [weak self] in
            self?.storyTimestamps = nil
        }
        storiesDisposable.set((stories |> deliverOn(queue)).start(next: { [weak self] items in
            guard let self else {
                return
            }
            guard let items else {
                self.storyTimestamps = nil
                return
            }
            self.storiesChanged(items, accountPeerId: accountPeerId)
        }))
        let reachable = AIAssistantService.shared.connection
            |> map { connection -> Bool in
                guard let status = connection.status else {
                    return false
                }
                return status.ready && status.paired
            }
        let downloads = combineLatest(AIAssistantService.shared.appHookEvents |> map { $0.contains(.downloadFinished) }, reachable)
            |> map { watching, reachable in watching && reachable }
            |> distinctUntilChanged
            |> mapToSignal { watching -> Signal<[RenderedRecentDownloadItem]?, NoError> in
                guard watching else {
                    return .single(nil)
                }
                return recentDownloadItems(postbox: postbox) |> map { Optional($0) }
            }
        queue.async { [weak self] in
            self?.seenDownloads = nil
        }
        downloadsDisposable.set((downloads |> deliverOn(queue)).start(next: { [weak self] items in
            guard let self else {
                return
            }
            guard let items else {
                self.seenDownloads = nil
                return
            }
            self.downloadsChanged(items)
        }))
    }

    private func downloadsChanged(_ items: [RenderedRecentDownloadItem]) {
        let ids = Set(items.map(\.resourceId))
        guard let seen = seenDownloads else {
            seenDownloads = ids
            return
        }
        seenDownloads = seen.union(ids)
        guard AIAssistantService.shared.hasAppHooks else {
            return
        }
        for item in items where !seen.contains(item.resourceId) {
            let message = item.message
            let peerId = message.id.peerId
            guard peerId.namespace != Namespaces.Peer.SecretChat, let peer = message.peers[peerId] else {
                continue
            }
            let kind = LocalAgentMessageHooks.kind(of: peer)
            let chat = peerId.toInt64()
            guard !AIAssistantService.shared.appHooks(.downloadFinished, chat: chat, kind: kind).isEmpty else {
                continue
            }
            let file = message.effectiveMedia.compactMap { $0 as? TelegramMediaFile }.first
            let name = file?.fileName ?? (message.effectiveMedia.contains { $0 is TelegramMediaImage } ? "photo" : "file")
            let payload: [String: Any] = ["id": Int(message.id.id), "from": peer.debugDisplayTitle, "text": "\(name), \(item.size) bytes"]
            enqueue(.downloadFinished, chat: chat, kind: kind, title: peer.debugDisplayTitle, payload: payload)
        }
    }

    static func joined(_ message: Message) -> Bool {
        for media in message.media {
            guard let action = media as? TelegramMediaAction else {
                continue
            }
            switch action.action {
            case .addedMembers, .joinedByLink, .joinedByRequest:
                return true
            default:
                break
            }
        }
        return false
    }

    public func stop() {
        if let passcodeObserver {
            NotificationCenter.default.removeObserver(passcodeObserver)
            self.passcodeObserver = nil
        }
        disposable.set(nil)
        downloadsDisposable.set(nil)
        reactionsDisposable.set(nil)
        storiesDisposable.set(nil)
        topsDisposable.set(nil)
        hookListDisposable.set(nil)
        connectionDisposable.set(nil)
        sweepDisposable.set(nil)
        Queue.mainQueue().async { [weak self] in
            if let observer = self?.wakeObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
                self?.wakeObserver = nil
            }
        }
        queue.async { [weak self] in
            guard let self else {
                return
            }
            for (key, _) in self.pending {
                self.flush(key)
            }
            self.storyTimestamps = nil
            self.sweepTimer?.invalidate()
            self.sweepTimer = nil
            self.scheduled.removeAll()
            self.store = nil
            self.publish(nil)
            self.postbox = nil
            self.engine = nil
        }
    }

    public func post(_ event: LocalAgentAppHook.Event, chat: Int64, kind: String, title: String, messages: [[String: Any]]) -> Bool {
        guard let store = currentStore() else {
            return false
        }
        let first = (messages.first?["id"] as? Int).map(String.init) ?? ""
        let delivery = LocalAgentHookDelivery(id: "\(event.rawValue):\(chat):\(first):\(UUID().uuidString)", event: event.rawValue, chat: chat, kind: kind, title: title, messages: messages, created: Date())
        store.commit([delivery])
        queue.async { [weak self] in
            self?.drain()
        }
        return true
    }

    private let storeLock = NSLock()
    private var publishedStore: LocalAgentHookStore?

    private func currentStore() -> LocalAgentHookStore? {
        storeLock.lock()
        defer { storeLock.unlock() }
        return publishedStore
    }

    private func publish(_ store: LocalAgentHookStore?) {
        storeLock.lock()
        publishedStore = store
        storeLock.unlock()
    }

    private func hooksChanged(_ hooks: [LocalAgentAppHook]) {
        guard let store, LockdownMode.effectiveRule(for: .assistant) == .allow else {
            return
        }
        let result = store.syncHooks(hooks)
        if !result.added.isEmpty {
            Logger.shared.log("AIAssistant", "hooks: watching \(result.added.map { "#\($0.id) \($0.event)" }.joined(separator: ", "))")
        }
        watch()
        if result.changed {
            catchUpAll(reason: "hooks changed")
            sweep(reason: "hooks changed")
        }
    }

    private func watch() {
        guard let store, let postbox else {
            topsDisposable.set(nil)
            return
        }
        let peers = Set(store.current.hooks.compactMap(\.chats).flatMap { $0 }.map { PeerId($0) })
        guard peers != watchedPeers else {
            return
        }
        watchedPeers = peers
        watchedTops = [:]
        guard !peers.isEmpty else {
            topsDisposable.set(nil)
            return
        }
        let key: PostboxViewKey = .topChatMessage(peerIds: Array(peers))
        topsDisposable.set((postbox.combinedView(keys: [key]) |> deliverOn(queue)).start(next: { [weak self] views in
            guard let self, let view = views.views[key] as? TopChatMessageView else {
                return
            }
            var changed: [PeerId] = []
            for (peerId, message) in view.messages where self.watchedTops[peerId] != message.id.id {
                self.watchedTops[peerId] = message.id.id
                changed.append(peerId)
            }
            self.schedule(changed)
        }))
    }

    private func schedule(_ peers: [PeerId]) {
        guard !peers.isEmpty else {
            return
        }
        let wasEmpty = scheduled.isEmpty
        scheduled.formUnion(peers)
        if wasEmpty {
            queue.after(LocalAgentMessageHooks.batchDelay) { [weak self] in
                guard let self else {
                    return
                }
                let peers = Array(self.scheduled)
                self.scheduled.removeAll()
                self.catchUp(peers, reason: nil)
            }
        }
    }

    private func catchUpAll(reason: String) {
        guard let store else {
            return
        }
        let state = store.current
        var peers = Set(state.hooks.compactMap(\.chats).flatMap { $0 }.map { PeerId($0) })
        peers.formUnion(state.cursors.keys.compactMap { Int64($0) }.map { PeerId($0) })
        catchUp(Array(peers), reason: reason)
    }

    private func sweep(reason: String?) {
        guard let store, let engine, LockdownMode.effectiveRule(for: .assistant) == .allow, store.current.hooks.contains(where: { $0.chats == nil }) else {
            return
        }
        sweepDisposable.set((engine.messages.chatList(group: .root, count: Int(LocalAgentMessageHooks.sweepChats)) |> take(1) |> deliverOn(queue)).start(next: { [weak self] list in
            let peers = list.items.compactMap { $0.renderedPeer.peer?.id }
            self?.catchUp(peers, reason: reason)
        }))
    }

    private struct Scan {
        let chat: Int64
        let kind: String
        let title: String
        let candidates: [LocalAgentHookCandidate]
        let cursor: Int32?
        let top: Int32
        let full: Bool
        let peerId: PeerId
    }

    private func isHiddenChat(_ peerId: PeerId) -> Bool {
        guard let account = self.engine?.account else {
            return false
        }
        return HiddenChatsContext.context(for: account).current.hiddenPeerIds.contains(peerId)
    }

    private func catchUp(_ peers: [PeerId], reason: String?) {
        let peers = peers.filter { !self.isHiddenChat($0) }
        guard let store, let postbox, let accountPeerId, !peers.isEmpty else {
            return
        }
        guard LockdownMode.effectiveRule(for: .assistant) == .allow else {
            return
        }
        let state = store.current
        let watches = state.hooks
        guard !watches.isEmpty else {
            return
        }
        let cursors = state.cursors
        _ = (postbox.transaction { transaction -> [Scan] in
            var scans: [Scan] = []
            for peerId in Set(peers) {
                guard peerId != accountPeerId, peerId.namespace != Namespaces.Peer.SecretChat, !(peerId.namespace == Namespaces.Peer.CloudUser && peerId.id._internalGetInt64Value() == TelegramAgentEnvironment.serviceUserId), let peer = transaction.getPeer(peerId) else {
                    continue
                }
                let kind = LocalAgentMessageHooks.kind(of: peer)
                let chat = peerId.toInt64()
                guard watches.contains(where: { $0.covers(chat: chat, kind: kind) }), let top = transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud), top.id > 0 else {
                    continue
                }
                let cursor = cursors[String(chat)]?.id
                var ids: [MessageId]
                var full = false
                if let cursor {
                    guard top.id > cursor else {
                        continue
                    }
                    ids = transaction.messageIdsInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, range: (cursor + 1) ... top.id, limit: LocalAgentHookCatchUp.scanLimit)
                    full = ids.count >= LocalAgentHookCatchUp.scanLimit
                } else {
                    ids = transaction.messageIdsInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, range: 1 ... top.id, limit: LocalAgentHookCatchUp.firstScanLimit, fromUpperBound: true)
                    ids.reverse()
                }
                let candidates = ids.compactMap { id -> LocalAgentHookCandidate? in
                    guard let message = transaction.getMessage(id) else {
                        return nil
                    }
                    return LocalAgentMessageHooks.candidate(message, peer: peer, kind: kind, accountPeerId: accountPeerId)
                }
                scans.append(Scan(chat: chat, kind: kind, title: peer.debugDisplayTitle, candidates: candidates, cursor: cursor, top: top.id, full: full, peerId: peerId))
            }
            return scans
        } |> deliverOn(queue)).start(next: { [weak self] scans in
            self?.commit(scans, watches: watches, reason: reason)
        })
    }

    private func commit(_ scans: [Scan], watches: [LocalAgentHookWatch], reason: String?) {
        guard let store else {
            return
        }
        let now = Date()
        var deliveries: [LocalAgentHookDelivery] = []
        var cursors: [String: LocalAgentHookCursor] = [:]
        var more: [PeerId] = []
        for scan in scans {
            let planned = LocalAgentHookCatchUp.plan(chat: scan.chat, kind: scan.kind, title: scan.title, candidates: scan.candidates, watches: watches, cursor: scan.cursor, top: scan.top, now: now)
            deliveries.append(contentsOf: planned.deliveries)
            if let cursor = planned.cursor {
                cursors[String(scan.chat)] = LocalAgentHookCursor(id: cursor, kind: scan.kind)
            }
            if scan.full {
                more.append(scan.peerId)
            }
            let fresh = scan.candidates.filter { candidate in scan.cursor.map { candidate.id > $0 } ?? true }.count
            if !planned.deliveries.isEmpty {
                let count = planned.deliveries.reduce(0) { $0 + $1.messageList.count }
                Logger.shared.log("AIAssistant", "hooks: \(scan.chat) (\(scan.kind)) \(count) message event(s) queued as \(planned.deliveries.map(\.event).joined(separator: ", "))\(reason.map { " after \($0)" } ?? "")")
            } else if fresh > 0, scan.cursor != nil {
                Logger.shared.log("AIAssistant", "hooks: \(scan.chat) (\(scan.kind)) \(fresh) new message(s), no hook event (outgoing, service, too old or not covered)")
            }
        }
        guard !deliveries.isEmpty || !cursors.isEmpty else {
            return
        }
        let dropped = store.commit(deliveries, cursors: cursors)
        if dropped > 0 {
            Logger.shared.log("AIAssistant", "hooks: \(dropped) undelivered event(s) dropped, older than 48 h or over the outbox limit")
        }
        if !more.isEmpty {
            catchUp(more, reason: reason)
        }
        drain()
    }

    private func drain() {
        guard !draining, !LocalAgentPasscodeGate.shared.isLocked, let store else {
            return
        }
        guard LockdownMode.effectiveRule(for: .assistant) == .allow else {
            return
        }
        guard AIAssistantService.shared.currentConnection.isOnline else {
            return
        }
        guard let delivery = store.next(), let event = LocalAgentAppHook.Event(rawValue: delivery.event) else {
            return
        }
        draining = true
        let access = LocalAgentOperationAccess(gates: [.shared])
        let messages = delivery.messageList
        let signal = AIAssistantService.shared.perform { client in
            client.postAppHookEvent(event: event, chat: delivery.chat, kind: delivery.kind, title: delivery.title, messages: messages, delivery: delivery.id)
        }
        _ = (signal |> deliverOn(queue)).start(next: { [weak self] matched in
            guard let self, self.store === store else {
                return
            }
            self.draining = false
            self.backoff = 1
            self.store?.acknowledge(delivery.id)
            Logger.shared.log("AIAssistant", "hooks: delivered \(delivery.id) (\(matched) hook(s))")
            self.drain()
        }, error: { [weak self] error in
            guard let self, self.store === store else {
                return
            }
            self.draining = false
            guard access.isValid else {
                self.drain()
                return
            }
            if self.store?.failed(delivery.id) == true {
                Logger.shared.log("AIAssistant", "hooks: gave up on \(delivery.id) after \(LocalAgentHookStore.maximumAttempts) attempts (\(error.text))")
            } else if delivery.attempts == 0 {
                Logger.shared.log("AIAssistant", "hooks: \(delivery.id) not delivered yet (\(error.text)); retrying")
            }
            self.retryLater()
        })
    }

    private func retryLater() {
        guard !retryScheduled else {
            return
        }
        retryScheduled = true
        let delay = backoff
        backoff = min(60, backoff * 2)
        queue.after(delay) { [weak self] in
            self?.retryScheduled = false
            self?.drain()
        }
    }

    static func kind(of peer: Peer) -> String {
        if let user = peer as? TelegramUser {
            return user.botInfo != nil ? "bot" : "private"
        }
        if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
            return "channel"
        }
        return "group"
    }

    static func mentionsUser(_ message: Message, accountPeerId: PeerId) -> Bool {
        if message.attributes.contains(where: { $0 is ConsumablePersonalMentionMessageAttribute }) {
            return true
        }
        for attribute in message.attributes {
            if let reply = attribute as? ReplyMessageAttribute, message.associatedMessages[reply.messageId]?.author?.id == accountPeerId {
                return true
            }
        }
        return false
    }

    static func voiceDuration(_ message: Message) -> Double? {
        for media in message.media {
            if let file = media as? TelegramMediaFile, file.isVoice || file.isInstantVideo {
                return file.duration ?? 0
            }
        }
        return nil
    }

    static func isGift(_ message: Message) -> Bool {
        for media in message.media {
            guard let action = media as? TelegramMediaAction else {
                continue
            }
            switch action.action {
            case .starGift, .starGiftUnique, .giftPremium, .giftStars:
                return true
            default:
                break
            }
        }
        return false
    }

    static func candidate(_ message: Message, peer: Peer, kind: String, accountPeerId: PeerId) -> LocalAgentHookCandidate {
        guard message.flags.contains(.Incoming), message.author?.id != accountPeerId else {
            return LocalAgentHookCandidate(id: message.id.id, date: message.timestamp, events: [], payload: [:])
        }
        var events: [LocalAgentAppHook.Event] = [.messageReceived]
        if kind == "group", LocalAgentMessageHooks.mentionsUser(message, accountPeerId: accountPeerId) {
            events.append(.mentionReceived)
        }
        let duration = LocalAgentMessageHooks.voiceDuration(message)
        if duration != nil {
            events.append(.voiceReceived)
        }
        if LocalAgentMessageHooks.isGift(message) {
            events.append(.giftReceived)
        }
        if kind == "group", LocalAgentMessageHooks.joined(message) {
            events.append(.memberJoined)
        }
        let title = peer.debugDisplayTitle
        var payload: [String: Any] = ["id": Int(message.id.id), "from": message.author?.debugDisplayTitle ?? title, "text": String(TelegramAgentEnvironment.describe(message).prefix(2_000))]
        if let duration {
            payload["seconds"] = Int(duration)
        }
        return LocalAgentHookCandidate(id: message.id.id, date: message.timestamp, events: events, payload: payload)
    }

    static func newStories<Key: Hashable>(previous: [Key: Int32]?, current: [(peerId: Key, lastTimestamp: Int32, hasUnseen: Bool)], now: Int32, accountPeerId: Key) -> (known: [Key: Int32], fresh: [Key]) {
        var known: [Key: Int32] = [:]
        for item in current {
            known[item.peerId] = item.lastTimestamp
        }
        guard let previous else {
            return (known, [])
        }
        let fresh = current.filter { item in
            return item.peerId != accountPeerId && item.hasUnseen && item.lastTimestamp >= now - 60 && item.lastTimestamp > (previous[item.peerId] ?? 0)
        }.map(\.peerId)
        return (known, fresh)
    }

    private func storiesChanged(_ items: [EngineStorySubscriptions.Item], accountPeerId: PeerId) {
        let current = items.map { (peerId: $0.peer.id, lastTimestamp: $0.lastTimestamp, hasUnseen: $0.hasUnseen) }
        let result = LocalAgentMessageHooks.newStories(previous: storyTimestamps, current: current, now: Int32(Date().timeIntervalSince1970), accountPeerId: accountPeerId)
        storyTimestamps = result.known
        guard !result.fresh.isEmpty, AIAssistantService.shared.hasAppHooks else {
            return
        }
        for item in items where result.fresh.contains(item.peer.id) {
            let peer = item.peer._asPeer()
            let peerId = peer.id
            guard !(peerId.namespace == Namespaces.Peer.CloudUser && peerId.id._internalGetInt64Value() == TelegramAgentEnvironment.serviceUserId) else {
                continue
            }
            let kind = LocalAgentMessageHooks.kind(of: peer)
            let chat = peerId.toInt64()
            guard !AIAssistantService.shared.appHooks(.storyPosted, chat: chat, kind: kind).isEmpty else {
                continue
            }
            let unseen = item.unseenCount > 1 ? "posted a new story (\(item.unseenCount) unseen)" : "posted a new story"
            enqueue(.storyPosted, chat: chat, kind: kind, title: peer.debugDisplayTitle, payload: ["from": peer.debugDisplayTitle, "text": unseen])
        }
    }

    static func describe(_ reaction: MessageReaction.Reaction) -> String {
        switch reaction {
        case let .builtin(value):
            return value
        case .custom:
            return "a custom emoji"
        case .stars:
            return "a paid Star reaction"
        }
    }

    static func reactionPayload(author: Peer, reaction: MessageReaction.Reaction, message: Message) -> [String: Any] {
        return ["id": Int(message.id.id), "from": author.debugDisplayTitle, "text": "\(describe(reaction)) on: \(String(TelegramAgentEnvironment.describe(message).prefix(300)))"]
    }

    private func forwardReaction(author: Peer, reaction: MessageReaction.Reaction, message: Message, accountPeerId: PeerId) {
        let peerId = message.id.peerId
        guard author.id != accountPeerId, peerId.namespace != Namespaces.Peer.SecretChat, !(peerId.namespace == Namespaces.Peer.CloudUser && peerId.id._internalGetInt64Value() == TelegramAgentEnvironment.serviceUserId), let peer = message.peers[peerId] else {
            return
        }
        let kind = LocalAgentMessageHooks.kind(of: peer)
        let chat = peerId.toInt64()
        guard !AIAssistantService.shared.appHooks(.reactionReceived, chat: chat, kind: kind).isEmpty else {
            return
        }
        enqueue(.reactionReceived, chat: chat, kind: kind, title: peer.debugDisplayTitle, payload: LocalAgentMessageHooks.reactionPayload(author: author, reaction: reaction, message: message))
    }

    private func enqueue(_ event: LocalAgentAppHook.Event, chat: Int64, kind: String, title: String, payload: [String: Any]) {
        if self.isHiddenChat(PeerId(chat)) {
            return
        }
        let key = "\(event.rawValue)-\(chat)"
        let isNew = pending[key] == nil
        var entry = pending[key] ?? (event, chat, kind, title, [])
        if entry.messages.count < LocalAgentMessageHooks.maximumBatch {
            entry.messages.append(payload)
        }
        pending[key] = entry
        if isNew {
            queue.after(LocalAgentMessageHooks.batchDelay) { [weak self] in
                self?.flush(key)
            }
        }
    }

    private func flush(_ key: String) {
        guard let entry = pending.removeValue(forKey: key) else {
            return
        }
        AIAssistantService.shared.postAppHookEvent(entry.event, chat: entry.chat, kind: entry.kind, title: entry.title, messages: entry.messages)
    }
}
