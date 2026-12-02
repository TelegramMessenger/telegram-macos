import Foundation
import LoomCore

public enum TelegramValueSizer {
    public static func estimateBytes(_ value: Value, limit: Int) -> Int? {
        var remaining = limit
        func walk(_ node: Value, depth: Int) -> Bool {
            remaining -= 32
            guard remaining >= 0, depth <= 24 else { return false }
            switch node {
            case let .string(text):
                remaining -= text.utf8.count
            case let .list(items):
                for item in items {
                    if !walk(item, depth: depth + 1) { return false }
                }
            case let .record(fields):
                for (key, item) in fields {
                    remaining -= key.utf8.count
                    if !walk(item, depth: depth + 1) { return false }
                }
            default:
                break
            }
            return remaining >= 0
        }
        guard walk(value, depth: 0) else { return nil }
        return limit - remaining
    }
}

public struct TelegramMemoryStats: Equatable {
    public let retainedBytes: Int
    public let peakBytes: Int
    public let maxRetainedBytes: Int
    public let maxPayloadBytes: Int
    public let rejections: Int
}

public final class TelegramPluginMemoryTracker {
    private let lock = NSLock()
    public let maxPayloadBytes: Int
    public let maxRetainedBytes: Int
    private var slotBytes: [UUID: Int] = [:]
    private var retainedBytes = 0
    private var peakBytes = 0
    private var rejections = 0
    public var onExceeded: ((TelegramAPIError) -> Void)?

    public init(maxPayloadBytes: Int = 256 * 1024, maxRetainedBytes: Int = 512 * 1024) {
        precondition(maxPayloadBytes > 0 && maxRetainedBytes >= maxPayloadBytes)
        self.maxPayloadBytes = maxPayloadBytes
        self.maxRetainedBytes = maxRetainedBytes
    }

    public func admit(slotId: UUID, value: Value, operation: String? = nil) -> Bool {
        guard let bytes = TelegramValueSizer.estimateBytes(value, limit: maxPayloadBytes) else {
            return reject(operation: operation, detail: "Payload exceeds \(maxPayloadBytes) bytes")
        }
        lock.lock()
        let previous = slotBytes[slotId] ?? 0
        let projected = retainedBytes - previous + bytes
        if projected > maxRetainedBytes {
            rejections += 1
            let cb = onExceeded
            lock.unlock()
            cb?(TelegramAPIError(.memoryCapExceeded, message: "Retained memory (\(projected) B) exceeds cap (\(maxRetainedBytes) B).", operation: operation))
            return false
        }
        slotBytes[slotId] = bytes
        retainedBytes = projected
        if retainedBytes > peakBytes { peakBytes = retainedBytes }
        lock.unlock()
        return true
    }

    public func release(slotId: UUID) {
        lock.lock()
        if let removed = slotBytes.removeValue(forKey: slotId) {
            retainedBytes = max(0, retainedBytes - removed)
        }
        lock.unlock()
    }

    public var stats: TelegramMemoryStats {
        lock.lock()
        defer { lock.unlock() }
        return TelegramMemoryStats(
            retainedBytes: retainedBytes,
            peakBytes: peakBytes,
            maxRetainedBytes: maxRetainedBytes,
            maxPayloadBytes: maxPayloadBytes,
            rejections: rejections
        )
    }

    private func reject(operation: String?, detail: String) -> Bool {
        lock.lock()
        rejections += 1
        let cb = onExceeded
        lock.unlock()
        cb?(TelegramAPIError(.memoryCapExceeded, message: detail, operation: operation))
        return false
    }
}

public struct TelegramListDelta {
    public let field: String?
    public let ops: [LoomListOp]
    public let fallbackSnapshot: (() -> Value)?

    public init(field: String? = nil, ops: [LoomListOp], fallbackSnapshot: (() -> Value)? = nil) {
        self.field = field
        self.ops = ops
        self.fallbackSnapshot = fallbackSnapshot
    }
}

public protocol TelegramIncrementalBackend: TelegramReadBackend {
    func startIncremental(
        _ source: TelegramReadSource,
        arguments: TelegramReadArguments,
        emitSnapshot: @escaping (Value) -> Void,
        emitDelta: @escaping (TelegramListDelta) -> Void,
        complete: @escaping () -> Void
    ) -> () -> Void
}

public struct TelegramSharedHubMetrics: Equatable {
    public let activeUpstreamCount: Int
    public let activeSubscriberCount: Int
    public let totalSubscribes: Int
    public let dedupeHits: Int
    public let incrementalOpsDelivered: Int
    public let fullSnapshotsDelivered: Int
}

public final class TelegramSharedSubscriptionHub {
    private struct UpstreamKey: Hashable {
        let source: TelegramReadSource
        let args: [Value]
        let visibilityScope: String
    }

    private final class Subscriber {
        let id = UUID()
        let onSnapshot: (Value) -> Void
        let onDelta: (TelegramListDelta) -> Void
        let onComplete: () -> Void
        var active = true
        var receivedInitial = false

        init(onSnapshot: @escaping (Value) -> Void, onDelta: @escaping (TelegramListDelta) -> Void, onComplete: @escaping () -> Void) {
            self.onSnapshot = onSnapshot
            self.onDelta = onDelta
            self.onComplete = onComplete
        }
    }

    private final class Upstream {
        let key: UpstreamKey
        var subscribers: [UUID: Subscriber] = [:]
        var latestValue: Value?
        var replayDeltas: [TelegramListDelta] = []
        var cancelUpstream: (() -> Void)?
        var completed = false

        init(key: UpstreamKey) {
            self.key = key
        }
    }

    private let lock = NSRecursiveLock()
    private var upstreams: [UpstreamKey: Upstream] = [:]
    private var totalSubscribes = 0
    private var dedupeHits = 0
    private var incrementalOpsDelivered = 0
    private var fullSnapshotsDelivered = 0

    public init() {}

    public var metrics: TelegramSharedHubMetrics {
        lock.lock()
        defer { lock.unlock() }
        let subscriberCount = upstreams.values.reduce(0) { $0 + $1.subscribers.count }
        return TelegramSharedHubMetrics(
            activeUpstreamCount: upstreams.count,
            activeSubscriberCount: subscriberCount,
            totalSubscribes: totalSubscribes,
            dedupeHits: dedupeHits,
            incrementalOpsDelivered: incrementalOpsDelivered,
            fullSnapshotsDelivered: fullSnapshotsDelivered
        )
    }

    public func subscribe(
        source: TelegramReadSource,
        rawArgs: [Value],
        arguments: TelegramReadArguments,
        visibilityScope: String = "default",
        backend: any TelegramReadBackend,
        onSnapshot: @escaping (Value) -> Void,
        onDelta: @escaping (TelegramListDelta) -> Void,
        onComplete: @escaping () -> Void
    ) -> () -> Void {
        let key = UpstreamKey(source: source, args: rawArgs, visibilityScope: visibilityScope)
        let subscriber = Subscriber(onSnapshot: onSnapshot, onDelta: onDelta, onComplete: onComplete)

        lock.lock()
        totalSubscribes += 1
        if let existing = upstreams[key], !existing.completed {
            dedupeHits += 1
            existing.subscribers[subscriber.id] = subscriber
            let replay = Self.materializeReplay(existing)
            if replay != nil {
                subscriber.receivedInitial = true
                fullSnapshotsDelivered += 1
            }
            lock.unlock()
            if let replay {
                onSnapshot(replay)
            }
            return makeCancel(key: key, subscriberId: subscriber.id)
        }

        let upstream = Upstream(key: key)
        upstream.subscribers[subscriber.id] = subscriber
        upstreams[key] = upstream
        lock.unlock()

        let cancel: () -> Void
        if let incremental = backend as? TelegramIncrementalBackend {
            cancel = incremental.startIncremental(
                source,
                arguments: arguments,
                emitSnapshot: { [weak self] value in self?.deliverSnapshot(key: key, upstream: upstream, value: value) },
                emitDelta: { [weak self] delta in self?.deliverDelta(key: key, upstream: upstream, delta: delta) },
                complete: { [weak self] in self?.completeUpstream(key: key, upstream: upstream) }
            )
        } else {
            cancel = backend.start(
                source,
                arguments: arguments,
                emit: { [weak self] value in self?.deliverSnapshot(key: key, upstream: upstream, value: value) },
                complete: { [weak self] in self?.completeUpstream(key: key, upstream: upstream) }
            )
        }

        lock.lock()
        if upstream.subscribers.isEmpty {
            lock.unlock()
            cancel()
            return {}
        }
        upstream.cancelUpstream = cancel
        lock.unlock()
        return makeCancel(key: key, subscriberId: subscriber.id)
    }

    private func deliverSnapshot(key: UpstreamKey, upstream: Upstream, value: Value) {
        lock.lock()
        guard upstreams[key] === upstream else {
            lock.unlock()
            return
        }
        let previousValue = Self.materializeReplay(upstream)
        upstream.latestValue = value
        upstream.replayDeltas.removeAll(keepingCapacity: true)
        let autoDelta = Self.computeAutoDelta(old: previousValue, new: value)
        let activeSubs = Array(upstream.subscribers.values).filter(\.active)
        var snapshotTargets: [Subscriber] = []
        var deltaTargets: [Subscriber] = []
        for sub in activeSubs {
            if sub.receivedInitial, let autoDelta {
                deltaTargets.append(sub)
                incrementalOpsDelivered += autoDelta.ops.count
            } else {
                sub.receivedInitial = true
                snapshotTargets.append(sub)
                fullSnapshotsDelivered += 1
            }
        }
        lock.unlock()

        for sub in snapshotTargets {
            sub.onSnapshot(value)
        }
        if let autoDelta {
            for sub in deltaTargets {
                sub.onDelta(autoDelta)
            }
        }
    }

    private func deliverDelta(key: UpstreamKey, upstream: Upstream, delta: TelegramListDelta) {
        lock.lock()
        guard upstreams[key] === upstream else {
            lock.unlock()
            return
        }
        if upstream.latestValue != nil {
            upstream.replayDeltas.append(delta)
            if upstream.replayDeltas.count >= 256 {
                _ = Self.materializeReplay(upstream)
            }
        } else if let fallback = delta.fallbackSnapshot {
            upstream.latestValue = fallback()
        }
        let activeSubs = Array(upstream.subscribers.values).filter(\.active)
        var deltaTargets: [Subscriber] = []
        var snapshotTargets: [Subscriber] = []
        for sub in activeSubs {
            if sub.receivedInitial {
                deltaTargets.append(sub)
                incrementalOpsDelivered += delta.ops.count
            } else {
                snapshotTargets.append(sub)
            }
        }
        var cached: Value? = nil
        if !snapshotTargets.isEmpty {
            cached = Self.materializeReplay(upstream)
            if cached != nil {
                for sub in snapshotTargets {
                    sub.receivedInitial = true
                    fullSnapshotsDelivered += 1
                }
            }
        }
        lock.unlock()

        for sub in deltaTargets {
            sub.onDelta(delta)
        }
        if let cached {
            for sub in snapshotTargets {
                sub.onSnapshot(cached)
            }
        }
    }

    private static func materializeReplay(_ upstream: Upstream) -> Value? {
        guard !upstream.replayDeltas.isEmpty else { return upstream.latestValue }
        guard var current = upstream.latestValue else {
            upstream.replayDeltas.removeAll(keepingCapacity: true)
            return nil
        }
        upstream.latestValue = nil
        let pending = upstream.replayDeltas
        upstream.replayDeltas.removeAll(keepingCapacity: true)
        for delta in pending {
            current = applyDeltaToCached(current, delta: delta)
        }
        upstream.latestValue = current
        return current
    }

    private func completeUpstream(key: UpstreamKey, upstream: Upstream) {
        lock.lock()
        guard upstreams[key] === upstream else {
            lock.unlock()
            return
        }
        upstream.completed = true
        let subs = Array(upstream.subscribers.values).filter(\.active)
        upstreams.removeValue(forKey: key)
        lock.unlock()
        for sub in subs {
            sub.onComplete()
        }
    }

    private func makeCancel(key: UpstreamKey, subscriberId: UUID) -> () -> Void {
        return { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let upstream = self.upstreams[key] else {
                self.lock.unlock()
                return
            }
            if let removed = upstream.subscribers.removeValue(forKey: subscriberId) {
                removed.active = false
            }
            var cancelAction: (() -> Void)?
            if upstream.subscribers.isEmpty {
                self.upstreams.removeValue(forKey: key)
                cancelAction = upstream.cancelUpstream
                upstream.cancelUpstream = nil
            }
            self.lock.unlock()
            cancelAction?()
        }
    }

    private static func computeAutoDelta(old: Value?, new: Value) -> TelegramListDelta? {
        guard let old else { return nil }
        if case let .list(oldList) = old, case let .list(newList) = new,
           !oldList.isEmpty, !newList.isEmpty {
            guard let ops = diffKeyedList(old: oldList, new: newList) else { return nil }
            return TelegramListDelta(field: nil, ops: ops, fallbackSnapshot: { new })
        }
        if case let .record(oldRec) = old, case let .record(newRec) = new,
           case let .list(oldItems)? = oldRec["items"], case let .list(newItems)? = newRec["items"],
           !oldItems.isEmpty, !newItems.isEmpty, oldRec.count == newRec.count {
            var otherChanged = false
            for (k, v) in newRec where k != "items" {
                if oldRec[k] != v { otherChanged = true; break }
            }
            guard !otherChanged, let ops = diffKeyedList(old: oldItems, new: newItems) else { return nil }
            return TelegramListDelta(field: "items", ops: ops, fallbackSnapshot: { new })
        }
        return nil
    }

    private static func keyOf(_ item: Value) -> Value? {
        guard case let .record(rec) = item, let id = rec["id"], id != .null else { return nil }
        return id
    }

    private static func diffKeyedList(old: [Value], new: [Value]) -> [LoomListOp]? {
        var oldKeys: [Value] = []
        oldKeys.reserveCapacity(old.count)
        var oldSeen = Set<Value>(minimumCapacity: old.count)
        for item in old {
            guard let k = keyOf(item), oldSeen.insert(k).inserted else { return nil }
            oldKeys.append(k)
        }
        var newKeys: [Value] = []
        newKeys.reserveCapacity(new.count)
        var newSeen = Set<Value>(minimumCapacity: new.count)
        for item in new {
            guard let k = keyOf(item), newSeen.insert(k).inserted else { return nil }
            newKeys.append(k)
        }
        let ops = LoomListMerge.diff(
            left: old,
            right: new,
            id: { keyOf($0) ?? .null },
            isEqual: { $0 == $1 },
            key: { keyOf($0) ?? .null },
            record: { $0 }
        )
        guard !ops.isEmpty, ops.count * 2 <= max(old.count, new.count) else { return nil }
        return ops
    }

    private static func applyDeltaToCached(_ current: Value, delta: TelegramListDelta) -> Value {
        if let field = delta.field {
            guard case var .record(rec) = current, case var .list(items) = rec[field] else { return current }
            applyOps(&items, delta.ops)
            rec[field] = .list(items)
            return .record(rec)
        }
        guard case var .list(items) = current else { return current }
        applyOps(&items, delta.ops)
        return .list(items)
    }

    private static func applyOps(_ items: inout [Value], _ ops: [LoomListOp]) {
        func find(_ key: Value, hint: Int?) -> Int? {
            if let h = hint, h >= 0, h < items.count, keyOf(items[h]) == key { return h }
            return items.firstIndex { keyOf($0) == key }
        }
        for op in ops {
            switch op {
            case let .insert(at, record):
                let idx = max(0, min(items.count, at))
                items.insert(record, at: idx)
            case let .remove(key, at):
                if let idx = find(key, hint: at) { items.remove(at: idx) }
            case let .move(key, to, from):
                if let src = find(key, hint: from), items.count > 1 {
                    let dst = max(0, min(items.count - 1, to))
                    if src != dst {
                        let moved = items.remove(at: src)
                        items.insert(moved, at: dst)
                    }
                }
            case let .update(key, record, at):
                if let idx = find(key, hint: at) { items[idx] = record }
            case let .patch(key, fields, at):
                if let idx = find(key, hint: at), case var .record(rec) = items[idx] {
                    for (k, v) in fields { rec[k] = v }
                    items[idx] = .record(rec)
                }
            }
        }
    }
}

public final class TelegramPaginationWindow {
    public let windowSize: Int
    public let maxRetained: Int
    private var items: [Value] = []
    private var windowStartIndex = 0
    private var totalKnownCount = 0

    public init(windowSize: Int = 50, maxRetained: Int = 200) {
        precondition(windowSize > 0 && maxRetained >= windowSize)
        self.windowSize = windowSize
        self.maxRetained = maxRetained
    }

    public var currentItems: [Value] { items }
    public var windowStart: Int { windowStartIndex }
    public var windowEnd: Int { windowStartIndex + items.count }
    public var totalKnown: Int { max(totalKnownCount, windowEnd) }

    public func reset(with page: [Value], startIndex: Int = 0, totalKnown: Int? = nil) {
        self.items = Array(page.prefix(maxRetained))
        self.windowStartIndex = max(0, startIndex)
        self.totalKnownCount = totalKnown ?? (windowStartIndex + items.count)
    }

    public func appendOlder(_ older: [Value], totalKnown: Int? = nil) -> [LoomListOp] {
        var ops: [LoomListOp] = []
        for item in older {
            let insertAt = items.count
            items.append(item)
            ops.append(.insert(at: insertAt, record: item))
        }
        if items.count > maxRetained {
            let overflow = items.count - maxRetained
            for _ in 0..<overflow {
                let removed = items.removeFirst()
                let key = Self.idOf(removed)
                ops.append(.remove(key: key, at: 0))
            }
            windowStartIndex += overflow
        }
        if let totalKnown { self.totalKnownCount = totalKnown }
        return ops
    }

    public func prependNewer(_ newer: [Value], totalKnown: Int? = nil) -> [LoomListOp] {
        var ops: [LoomListOp] = []
        for (offset, item) in newer.enumerated() {
            items.insert(item, at: offset)
            ops.append(.insert(at: offset, record: item))
        }
        windowStartIndex = max(0, windowStartIndex - newer.count)
        if items.count > maxRetained {
            let overflow = items.count - maxRetained
            for _ in 0..<overflow {
                let idx = items.count - 1
                let removed = items.removeLast()
                ops.append(.remove(key: Self.idOf(removed), at: idx))
            }
        }
        if let totalKnown { self.totalKnownCount = totalKnown }
        return ops
    }

    private static func idOf(_ item: Value) -> Value {
        if case let .record(rec) = item, let id = rec["id"] { return id }
        return item
    }
}
