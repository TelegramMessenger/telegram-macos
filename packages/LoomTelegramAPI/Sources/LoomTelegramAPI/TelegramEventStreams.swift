import Foundation
import LoomCore

public enum TelegramEventKind: String, CaseIterable, Equatable, Hashable {
    case newMessage
    case edit
    case delete
    case reaction
    case readState
    case typing
    case chatListChange
    case call
    case storyPosted

    public var sourceName: String {
        "telegram.events.on" + rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    public var permission: TelegramReadPermission {
        switch self {
        case .newMessage, .edit, .delete, .reaction:
            return TelegramReadPermission(rawValue: "messages.read")
        case .readState, .typing, .chatListChange:
            return TelegramReadPermission(rawValue: "chats.read")
        case .call:
            return TelegramReadPermission(rawValue: "calls.read")
        case .storyPosted:
            return TelegramReadPermission(rawValue: "stories.read")
        }
    }

    public init?(source: TelegramReadSource) {
        self.init(sourceName: source.rawValue)
    }

    public init?(sourceName: String) {
        guard let found = Self.allCases.first(where: { $0.sourceName == sourceName }) else { return nil }
        self = found
    }
}

public struct TelegramEventMetadata: Equatable {
    public let isIncoming: Bool
    public let isMention: Bool
    public let isReply: Bool
    public let hasMedia: Bool
    public let chatKind: String?
    public let text: String?
    public let folder: String?
    public let callScope: String?

    public init(
        isIncoming: Bool = true,
        isMention: Bool = false,
        isReply: Bool = false,
        hasMedia: Bool = false,
        chatKind: String? = nil,
        text: String? = nil,
        folder: String? = nil,
        callScope: String? = nil
    ) {
        self.isIncoming = isIncoming
        self.isMention = isMention
        self.isReply = isReply
        self.hasMedia = hasMedia
        self.chatKind = chatKind
        self.text = text
        self.folder = folder
        self.callScope = callScope
    }
}

public struct TelegramEvent: Equatable {
    public let kind: TelegramEventKind
    public let timestamp: Int
    public let peerId: TelegramReadPeerID?
    public let messageId: TelegramReadMessageID?
    public let payload: Value
    public let metadata: TelegramEventMetadata

    public init(
        kind: TelegramEventKind,
        timestamp: Int,
        peerId: TelegramReadPeerID? = nil,
        messageId: TelegramReadMessageID? = nil,
        payload: Value,
        metadata: TelegramEventMetadata = TelegramEventMetadata()
    ) {
        self.kind = kind
        self.timestamp = timestamp
        self.peerId = peerId
        self.messageId = messageId
        self.payload = payload
        self.metadata = metadata
    }

    public static func incomingCall(
        timestamp: Int, peerId: String, callId: String, state: String, isVideo: Bool, isGroup: Bool = false
    ) -> TelegramEvent {
        TelegramEvent(
            kind: .call, timestamp: timestamp, peerId: TelegramReadPeerID(peerId),
            payload: TelegramEventRecords.call(timestamp: timestamp, peerId: peerId, callId: callId,
                state: state, isIncoming: true, isVideo: isVideo, isGroup: isGroup),
            metadata: TelegramEventMetadata(callScope: state == "missed" ? "missed" : isGroup ? "group" : "incoming")
        )
    }
}

public struct TelegramEventFilter: Equatable {
    public static let messageFilters: Set<String> = [
        "all", "incoming", "outgoing", "mentions", "replies", "media", "text",
        "private", "groups", "channels", "bots"
    ]
    public static let callScopes: Set<String> = ["all", "incoming", "missed", "group"]

    public let filter: String
    public let peerId: TelegramReadPeerID?
    public let messageId: TelegramReadMessageID?
    public let incomingOnly: Bool?
    public let hasMedia: Bool?
    public let query: String?
    public let minLength: Int?
    public let folder: String?
    public let scope: String?

    public init(
        filter: String = "all",
        peerId: TelegramReadPeerID? = nil,
        messageId: TelegramReadMessageID? = nil,
        incomingOnly: Bool? = nil,
        hasMedia: Bool? = nil,
        query: String? = nil,
        minLength: Int? = nil,
        folder: String? = nil,
        scope: String? = nil
    ) {
        self.filter = filter
        self.peerId = peerId
        self.messageId = messageId
        self.incomingOnly = incomingOnly
        self.hasMedia = hasMedia
        self.query = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.minLength = minLength
        self.folder = folder
        self.scope = scope
    }

    public static func from(kind: TelegramEventKind, arguments: TelegramReadArguments) -> TelegramEventFilter {
        switch kind {
        case .newMessage:
            return TelegramEventFilter(
                filter: arguments.string(0) ?? "all",
                peerId: arguments.peerId(1),
                incomingOnly: arguments.bool(2),
                hasMedia: arguments.bool(3),
                query: arguments.string(4),
                minLength: arguments.integer(5)
            )
        case .edit, .delete, .readState, .typing, .storyPosted:
            return TelegramEventFilter(peerId: arguments.peerId(0))
        case .reaction:
            return TelegramEventFilter(peerId: arguments.peerId(0), messageId: arguments.messageId(1))
        case .chatListChange:
            return TelegramEventFilter(folder: arguments.string(0))
        case .call:
            return TelegramEventFilter(scope: arguments.string(0) ?? "all")
        }
    }

    public func matches(_ event: TelegramEvent) -> Bool {
        if let requiredPeer = peerId, event.peerId != requiredPeer {
            return false
        }
        if let requiredMessage = messageId, event.messageId != requiredMessage {
            return false
        }
        switch event.kind {
        case .newMessage:
            let meta = event.metadata
            switch filter {
            case "all": break
            case "incoming": guard meta.isIncoming else { return false }
            case "outgoing": guard !meta.isIncoming else { return false }
            case "mentions": guard meta.isMention else { return false }
            case "replies": guard meta.isReply else { return false }
            case "media": guard meta.hasMedia else { return false }
            case "text": guard !(meta.text ?? "").isEmpty else { return false }
            case "private": guard meta.chatKind == "user" else { return false }
            case "groups": guard meta.chatKind == "group" else { return false }
            case "channels": guard meta.chatKind == "channel" else { return false }
            case "bots": guard meta.chatKind == "bot" else { return false }
            default: return false
            }
            if let incomingOnly, incomingOnly && !meta.isIncoming { return false }
            if let hasMedia, meta.hasMedia != hasMedia { return false }
            if let query, !query.isEmpty {
                guard let text = meta.text, text.localizedCaseInsensitiveContains(query) else { return false }
            }
            if let minLength, minLength > 0 {
                guard (meta.text ?? "").count >= minLength else { return false }
            }
            return true
        case .chatListChange:
            if let folder, let eventFolder = event.metadata.folder, folder != eventFolder {
                return false
            }
            return true
        case .call:
            guard let scope, scope != "all" else { return true }
            return event.metadata.callScope == scope
        default:
            return true
        }
    }
}

public struct TelegramEventLimits: Equatable {
    public let maxActiveStreams: Int
    public let maxEventsPerMinute: Int
    public let burst: Int
    public let eventsPerSecond: Double
    public let coalesceWindow: TimeInterval
    public let maxPayloadBytes: Int

    public init(
        maxActiveStreams: Int = 6,
        maxEventsPerMinute: Int = 120,
        burst: Int = 8,
        eventsPerSecond: Double = 4,
        coalesceWindow: TimeInterval = 0.25,
        maxPayloadBytes: Int = 64 * 1024
    ) {
        precondition(maxActiveStreams > 0 && maxEventsPerMinute > 0 && burst > 0
                     && eventsPerSecond.isFinite && eventsPerSecond > 0
                     && coalesceWindow >= 0 && maxPayloadBytes > 0)
        self.maxActiveStreams = maxActiveStreams
        self.maxEventsPerMinute = maxEventsPerMinute
        self.burst = burst
        self.eventsPerSecond = eventsPerSecond
        self.coalesceWindow = coalesceWindow
        self.maxPayloadBytes = maxPayloadBytes
    }

    public static let appDefault = TelegramEventLimits(
        maxActiveStreams: 12,
        maxEventsPerMinute: 600,
        burst: 24,
        eventsPerSecond: 20,
        coalesceWindow: 0.1,
        maxPayloadBytes: 256 * 1024
    )
}

public enum TelegramEventRecords {
    public static func newMessage(
        seq: Int = 0, timestamp: Int, peerId: String, messageId: String, message: Value,
        threadId: Value = .null, isIncoming: Bool = true, isMention: Bool = false,
        isReply: Bool = false, hasMedia: Bool = false, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("newMessage"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "messageId": .string(messageId),
            "message": message,
            "threadId": threadId,
            "isIncoming": .bool(isIncoming),
            "isMention": .bool(isMention),
            "isReply": .bool(isReply),
            "hasMedia": .bool(hasMedia),
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func edit(
        seq: Int = 0, timestamp: Int, peerId: String, messageId: String, message: Value,
        previousText: String? = nil, editedAt: Int, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("edit"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "messageId": .string(messageId),
            "message": message,
            "previousText": previousText.map(Value.string) ?? .null,
            "editedAt": .int(editedAt),
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func delete(
        seq: Int = 0, timestamp: Int, peerId: String, messageIds: [String],
        isLocal: Bool = false, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("delete"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "messageIds": .list(messageIds.prefix(200).map(Value.string)),
            "isLocal": .bool(isLocal),
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func reaction(
        seq: Int = 0, timestamp: Int, peerId: String, messageId: String, reactions: Value,
        added: Value = .list([]), removed: Value = .list([]), actorPeerId: String? = nil,
        coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("reaction"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "messageId": .string(messageId),
            "reactions": reactions,
            "added": added,
            "removed": removed,
            "actorPeerId": actorPeerId.map(Value.string) ?? .null,
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func readState(
        seq: Int = 0, timestamp: Int, peerId: String, maxIncomingReadId: Int, maxOutgoingReadId: Int,
        unreadCount: Int, isMarkedUnread: Bool = false, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("readState"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "maxIncomingReadId": .int(maxIncomingReadId),
            "maxOutgoingReadId": .int(maxOutgoingReadId),
            "unreadCount": .int(unreadCount),
            "isMarkedUnread": .bool(isMarkedUnread),
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func typingActivity(peerId: String, peer: Value = .null, activity: String, progress: Int? = nil) -> Value {
        .record([
            "peerId": .string(peerId),
            "peer": peer,
            "activity": .string(activity),
            "progress": progress.map(Value.int) ?? .null,
        ])
    }

    public static func typing(
        seq: Int = 0, timestamp: Int, peerId: String, activities: [Value], coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("typing"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "activities": .list(Array(activities.prefix(50))),
            "activeCount": .int(min(activities.count, 50)),
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func chatListChange(
        seq: Int = 0, timestamp: Int, folder: String, changeKind: String, peerIds: [String],
        unreadSummary: Value = .null, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("chatListChange"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "folder": .string(folder),
            "changeKind": .string(changeKind),
            "peerIds": .list(peerIds.prefix(200).map(Value.string)),
            "unreadSummary": unreadSummary,
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func call(
        seq: Int = 0, timestamp: Int, peerId: String, callId: String, state: String,
        isIncoming: Bool, isVideo: Bool, isGroup: Bool = false, duration: Int? = nil,
        participantCount: Int? = nil, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("call"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "callId": .string(callId),
            "state": .string(state),
            "isIncoming": .bool(isIncoming),
            "isVideo": .bool(isVideo),
            "isGroup": .bool(isGroup),
            "duration": duration.map(Value.int) ?? .null,
            "participantCount": participantCount.map(Value.int) ?? .null,
            "coalescedCount": .int(coalescedCount),
        ])
    }

    public static func storyPosted(
        seq: Int = 0, timestamp: Int, peerId: String, peer: Value = .null, storyId: Int,
        story: Value, isCloseFriends: Bool = false, isPinned: Bool = false, coalescedCount: Int = 1
    ) -> Value {
        .record([
            "kind": .string("storyPosted"),
            "seq": .int(seq),
            "timestamp": .int(timestamp),
            "peerId": .string(peerId),
            "peer": peer,
            "storyId": .int(storyId),
            "story": story,
            "isCloseFriends": .bool(isCloseFriends),
            "isPinned": .bool(isPinned),
            "coalescedCount": .int(coalescedCount),
        ])
    }
}

struct TelegramEventBusStats: Equatable {
    let publishedCount: Int
    let deliveredCount: Int
    let coalescedCount: Int
    let droppedHiddenCount: Int
    let droppedRateLimitCount: Int
    let droppedBudgetCount: Int
    let droppedMemoryCapCount: Int
    let activeStreams: Int
}

public final class TelegramEventBus {
    private final class PluginQuota {
        let limits: TelegramEventLimits
        var activeStreams = 0
        var credits: Double
        var lastRefill: TimeInterval
        var minuteTimestamps: [TimeInterval] = []

        init(limits: TelegramEventLimits, now: TimeInterval) {
            self.limits = limits
            self.credits = Double(limits.burst)
            self.lastRefill = now
        }

        func consumeToken(now: TimeInterval) -> (allowed: Bool, budgetExceeded: Bool, retryDelay: TimeInterval) {
            minuteTimestamps.removeAll { now - $0 >= 60 }
            if minuteTimestamps.count >= limits.maxEventsPerMinute {
                return (false, true, 60 - (now - (minuteTimestamps.first ?? now)))
            }
            credits = min(Double(limits.burst), credits + max(0, now - lastRefill) * limits.eventsPerSecond)
            lastRefill = now
            if credits >= 1 {
                credits -= 1
                minuteTimestamps.append(now)
                return (true, false, 0)
            }
            let delay = max(0.001, (1.0 - min(credits, 0.999)) / limits.eventsPerSecond)
            return (false, false, delay)
        }
    }

    private final class Subscription {
        let id = UUID()
        let pluginId: String
        let kind: TelegramEventKind
        let filter: TelegramEventFilter
        let limits: TelegramEventLimits
        let emit: (Value) -> Void
        var stopUpstream: (() -> Void)?
        var active = true
        var nextSeq = 1
        var pendingPayload: Value?
        var pendingCount = 0
        var pendingWork: DispatchWorkItem?
        var generation: UInt64 = 0

        init(pluginId: String, kind: TelegramEventKind, filter: TelegramEventFilter,
             limits: TelegramEventLimits, emit: @escaping (Value) -> Void) {
            self.pluginId = pluginId
            self.kind = kind
            self.filter = filter
            self.limits = limits
            self.emit = emit
        }
    }

    private let lock = NSRecursiveLock()
    private let now: () -> TimeInterval
    private var visibility: TelegramReadVisibility
    private var visibilityRevision: UInt64 = 0
    private var subscriptions: [UUID: Subscription] = [:]
    private var quotas: [String: PluginQuota] = [:]
    private var publishedCount = 0
    private var deliveredCount = 0
    private var coalescedCount = 0
    private var droppedHiddenCount = 0
    private var droppedRateLimitCount = 0
    private var droppedBudgetCount = 0
    private var droppedMemoryCapCount = 0
    private static let coalesceQueue = DispatchQueue(label: "org.telegram.loom.telegram-events.coalesce", qos: .userInitiated)

    public init(
        visibility: TelegramReadVisibility = TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false),
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.visibility = visibility
        self.now = now
    }

    deinit {
        for sub in subscriptions.values {
            sub.pendingWork?.cancel()
            sub.stopUpstream?()
        }
    }

    public func updateVisibility(_ visibility: TelegramReadVisibility) {
        lock.lock()
        guard visibility != self.visibility else {
            lock.unlock()
            return
        }
        let becamePrivate = visibility.isPrivate && !self.visibility.isPrivate
        self.visibility = visibility
        visibilityRevision &+= 1
        let revision = visibilityRevision
        let subs = subscriptions.values
        for sub in subs { discardPending(sub) }
        lock.unlock()
        if becamePrivate {
            for sub in subs {
                lock.lock()
                let suspend = sub.active && revision == visibilityRevision
                lock.unlock()
                if suspend { sub.emit(TelegramReadVisibility.suspended) }
            }
        }
    }

    var stats: TelegramEventBusStats {
        lock.lock()
        defer { lock.unlock() }
        return TelegramEventBusStats(
            publishedCount: publishedCount,
            deliveredCount: deliveredCount,
            coalescedCount: coalescedCount,
            droppedHiddenCount: droppedHiddenCount,
            droppedRateLimitCount: droppedRateLimitCount,
            droppedBudgetCount: droppedBudgetCount,
            droppedMemoryCapCount: droppedMemoryCapCount,
            activeStreams: subscriptions.count
        )
    }

    public func removeQuota(for pluginId: String) {
        lock.lock()
        defer { lock.unlock() }
        if quotas[pluginId]?.activeStreams == 0 { quotas[pluginId] = nil }
    }

    public func subscribe(
        pluginId: String,
        kind: TelegramEventKind,
        filter: TelegramEventFilter = TelegramEventFilter(),
        limits: TelegramEventLimits = TelegramEventLimits(),
        upstream: ((@escaping (TelegramEvent) -> Void) -> () -> Void)? = nil,
        emit: @escaping (Value) -> Void
    ) -> (() -> Void)? {
        lock.lock()
        let quota = quotas[pluginId] ?? {
            let created = PluginQuota(limits: limits, now: now())
            quotas[pluginId] = created
            return created
        }()
        if quota.activeStreams >= quota.limits.maxActiveStreams {
            droppedBudgetCount += 1
            lock.unlock()
            return nil
        }
        let currentVisibility = visibility
        if filter.peerId.map({ currentVisibility.hidesPeer($0.string) }) == true
            || filter.messageId.map({ currentVisibility.hidesPeer($0.peer.string) }) == true {
            droppedHiddenCount += 1
            lock.unlock()
            emit(.null)
            return {}
        }
        quota.activeStreams += 1
        let sub = Subscription(pluginId: pluginId, kind: kind, filter: filter, limits: limits, emit: emit)
        subscriptions[sub.id] = sub
        let isPrivate = currentVisibility.isPrivate
        lock.unlock()

        if isPrivate {
            emit(TelegramReadVisibility.suspended)
        }
        let id = sub.id
        sub.stopUpstream = isPrivate ? nil : upstream? { [weak self] event in self?.publish(event, subscriptionId: id) }

        return { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let existing = self.subscriptions.removeValue(forKey: id)
            if let existing {
                existing.active = false
                self.discardPending(existing)
                if let quota = self.quotas[existing.pluginId] {
                    quota.activeStreams = max(0, quota.activeStreams - 1)
                }
            }
            self.lock.unlock()
            existing?.stopUpstream?()
        }
    }

    public func publish(_ event: TelegramEvent) {
        publish(event, subscriptionId: nil)
    }

    private func publish(_ event: TelegramEvent, subscriptionId: UUID?) {
        lock.lock()
        publishedCount += 1
        let currentVisibility = visibility
        guard !currentVisibility.isPrivate,
              event.peerId.map({ $0.namespace == 3 || currentVisibility.hidesPeer($0.string) }) != true,
              event.messageId.map({ $0.peer.namespace == 3 || $0.namespace == 2 || currentVisibility.hidesPeer($0.peer.string) }) != true,
              let sanitized = currentVisibility.filterEventPayload(event.payload, kind: event.kind) else {
            droppedHiddenCount += 1
            lock.unlock()
            return
        }
        let targets: [Subscription]
        if let subscriptionId {
            guard let sub = subscriptions[subscriptionId], sub.active, sub.kind == event.kind, sub.filter.matches(event) else {
                lock.unlock()
                return
            }
            targets = [sub]
        } else {
            targets = subscriptions.values.filter { $0.active && $0.kind == event.kind && $0.filter.matches(event) }
        }
        guard let limit = targets.lazy.map({ $0.limits.maxPayloadBytes }).max(),
              let bytes = TelegramValueSizer.estimateBytes(sanitized, limit: limit) else {
            droppedMemoryCapCount += targets.count
            lock.unlock()
            return
        }
        let revision = visibilityRevision
        var immediate: [Subscription] = []
        let time = now()

        for sub in targets {
            guard bytes <= sub.limits.maxPayloadBytes else {
                droppedMemoryCapCount += 1
                continue
            }
            guard let quota = quotas[sub.pluginId] else { continue }
            if sub.pendingWork != nil {
                sub.pendingPayload = Self.mergePayload(kind: event.kind, existing: sub.pendingPayload, incoming: sanitized)
                if sub.pendingCount < sub.limits.maxEventsPerMinute { sub.pendingCount += 1 }
                coalescedCount += 1
                continue
            }
            let decision = quota.consumeToken(now: time)
            if decision.allowed {
                if immediate.isEmpty { immediate.reserveCapacity(targets.count) }
                immediate.append(sub)
            } else if decision.budgetExceeded {
                droppedBudgetCount += 1
            } else {
                droppedRateLimitCount += 1
                sub.pendingPayload = sanitized
                sub.pendingCount = 1
                sub.generation &+= 1
                let generation = sub.generation
                let delay = max(sub.limits.coalesceWindow, decision.retryDelay)
                let work = DispatchWorkItem { [weak self, id = sub.id] in
                    self?.flushCoalesced(id: id, generation: generation)
                }
                sub.pendingWork = work
                Self.coalesceQueue.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
        lock.unlock()

        var cached: (seq: Int, value: Value)?
        for sub in immediate {
            lock.lock()
            guard sub.active, revision == visibilityRevision else {
                lock.unlock()
                continue
            }
            let seq = sub.nextSeq
            sub.nextSeq += 1
            deliveredCount += 1
            lock.unlock()
            let value: Value
            if let cached, cached.seq == seq {
                value = cached.value
            } else {
                value = Self.stamp(sanitized, seq: seq, coalescedCount: 1)
                cached = (seq, value)
            }
            sub.emit(value)
        }
    }

    func flushPendingForTesting() {
        lock.lock()
        let ids = Array(subscriptions.keys)
        lock.unlock()
        for id in ids {
            flushCoalesced(id: id, generation: nil)
        }
    }

    private func flushCoalesced(id: UUID, generation: UInt64?) {
        lock.lock()
        guard let sub = subscriptions[id], sub.active,
              generation == nil || sub.generation == generation,
              let payload = sub.pendingPayload else {
            lock.unlock()
            return
        }
        let count = max(1, sub.pendingCount)
        discardPending(sub)
        guard !visibility.isPrivate else {
            lock.unlock()
            return
        }
        let time = now()
        guard let quota = quotas[sub.pluginId] else {
            lock.unlock()
            return
        }
        let decision = quota.consumeToken(now: time)
        if !decision.allowed {
            if decision.budgetExceeded { droppedBudgetCount += 1 }
            else { droppedRateLimitCount += 1 }
            lock.unlock()
            return
        }
        let seq = sub.nextSeq
        sub.nextSeq += 1
        let stamped = Self.stamp(payload, seq: seq, coalescedCount: count)
        let emit = sub.emit
        deliveredCount += 1
        lock.unlock()
        emit(stamped)
    }

    private func discardPending(_ sub: Subscription) {
        sub.pendingWork?.cancel()
        sub.pendingWork = nil
        sub.pendingPayload = nil
        sub.pendingCount = 0
    }

    private static func stamp(_ payload: Value, seq: Int, coalescedCount: Int) -> Value {
        guard case var .record(fields) = payload else { return payload }
        fields["seq"] = .int(seq)
        fields["coalescedCount"] = .int(coalescedCount)
        return .record(fields)
    }

    private static func mergePayload(kind: TelegramEventKind, existing: Value?, incoming: Value) -> Value {
        guard let existing, case let .record(old) = existing, case var .record(next) = incoming else {
            return incoming
        }
        switch kind {
        case .delete:
            if case let .list(oldIds) = old["messageIds"], case let .list(newIds) = next["messageIds"] {
                var seen = Set<String>()
                var merged: [Value] = []
                for item in oldIds + newIds {
                    if let s = item.asString, seen.insert(s).inserted, merged.count < 200 {
                        merged.append(.string(s))
                    }
                }
                next["messageIds"] = .list(merged)
            }
            return .record(next)
        case .chatListChange:
            if case let .list(oldPeers) = old["peerIds"], case let .list(newPeers) = next["peerIds"] {
                var seen = Set<String>()
                var merged: [Value] = []
                for item in oldPeers + newPeers {
                    if let s = item.asString, seen.insert(s).inserted, merged.count < 200 {
                        merged.append(.string(s))
                    }
                }
                next["peerIds"] = .list(merged)
            }
            return .record(next)
        default:
            return .record(next)
        }
    }
}
