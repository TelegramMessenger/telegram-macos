import Foundation
import LoomCore

extension NSLocking {
    @discardableResult
    func sync<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

struct TelegramTokenBucket {
    var credits: Double
    var lastRefill: TimeInterval

    init(burst: Int, now: TimeInterval) {
        credits = Double(burst)
        lastRefill = now
    }

    @discardableResult
    mutating func refill(now: TimeInterval, burst: Int, rate: Double) -> Double {
        credits = min(Double(burst), credits + max(0, now - lastRefill) * rate)
        lastRefill = now
        return credits
    }

    mutating func consume(now: TimeInterval, burst: Int, rate: Double) -> Bool {
        guard refill(now: now, burst: burst, rate: rate) >= 1 else { return false }
        credits -= 1
        return true
    }

    func retryDelay(rate: Double) -> TimeInterval {
        max(0.001, (1.0 - min(credits, 0.999)) / rate)
    }
}

enum TelegramValueSizer {
    static func estimateBytes(_ value: Value, limit: Int) -> Int? {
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
                let keys = fields.keys
                let values = fields.values
                for index in values.indices {
                    remaining -= keys[index].utf8.count
                    if !walk(values[index], depth: depth + 1) { return false }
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

struct TelegramMemoryStats: Equatable {
    let retainedBytes: Int
    let peakBytes: Int
    let maxRetainedBytes: Int
    let maxPayloadBytes: Int
    let rejections: Int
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
        lock.sync {
            if let removed = slotBytes.removeValue(forKey: slotId) {
                retainedBytes = max(0, retainedBytes - removed)
            }
        }
    }

    var stats: TelegramMemoryStats {
        lock.sync {
            TelegramMemoryStats(
                retainedBytes: retainedBytes,
                peakBytes: peakBytes,
                maxRetainedBytes: maxRetainedBytes,
                maxPayloadBytes: maxPayloadBytes,
                rejections: rejections
            )
        }
    }

    private func reject(operation: String?, detail: String) -> Bool {
        let cb: ((TelegramAPIError) -> Void)? = lock.sync {
            rejections += 1
            return onExceeded
        }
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

struct TelegramSharedHubMetrics: Equatable {
    let activeUpstreamCount: Int
    let activeSubscriberCount: Int
    let totalSubscribes: Int
    let dedupeHits: Int
    let incrementalOpsDelivered: Int
    let fullSnapshotsDelivered: Int
}

public final class TelegramSharedSubscriptionHub {
    private struct UpstreamKey: Hashable {
        let source: TelegramReadSource
        let args: [Value]
        let visibilityScope: String
    }

    private final class Subscriber {
        let onSnapshot: (Value) -> Void
        let onDelta: (TelegramListDelta) -> Void
        let onComplete: () -> Void
        let automaticDeltas: Bool
        var receivedInitial = false

        init(automaticDeltas: Bool, onSnapshot: @escaping (Value) -> Void, onDelta: @escaping (TelegramListDelta) -> Void, onComplete: @escaping () -> Void) {
            self.automaticDeltas = automaticDeltas
            self.onSnapshot = onSnapshot
            self.onDelta = onDelta
            self.onComplete = onComplete
        }
    }

    private struct ReplayDelta {
        let field: String?
        let ops: [LoomListOp]
    }

    private final class Upstream {
        let key: UpstreamKey
        var subscribers: [Int: Subscriber] = [:]
        var latestValue: Value?
        var latestListHasUniqueKeys = false
        var replayDeltas: [ReplayDelta] = []
        var cancelUpstream: (() -> Void)?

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

    deinit {
        for upstream in upstreams.values { upstream.cancelUpstream?() }
    }

    var metrics: TelegramSharedHubMetrics {
        lock.sync {
            TelegramSharedHubMetrics(
                activeUpstreamCount: upstreams.count,
                activeSubscriberCount: upstreams.values.reduce(0) { $0 + $1.subscribers.count },
                totalSubscribes: totalSubscribes,
                dedupeHits: dedupeHits,
                incrementalOpsDelivered: incrementalOpsDelivered,
                fullSnapshotsDelivered: fullSnapshotsDelivered
            )
        }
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
        subscribe(source: source, rawArgs: rawArgs, arguments: arguments, visibilityScope: visibilityScope,
                  backend: backend, automaticDeltas: true, onSnapshot: onSnapshot, onDelta: onDelta, onComplete: onComplete)
    }

    func subscribe(
        source: TelegramReadSource,
        rawArgs: [Value],
        arguments: TelegramReadArguments,
        visibilityScope: String,
        backend: any TelegramReadBackend,
        automaticDeltas: Bool,
        onSnapshot: @escaping (Value) -> Void,
        onDelta: @escaping (TelegramListDelta) -> Void,
        onComplete: @escaping () -> Void
    ) -> () -> Void {
        let key = UpstreamKey(source: source, args: rawArgs, visibilityScope: visibilityScope)
        let subscriber = Subscriber(automaticDeltas: automaticDeltas, onSnapshot: onSnapshot, onDelta: onDelta, onComplete: onComplete)

        lock.lock()
        totalSubscribes += 1
        let subscriberId = totalSubscribes
        if let existing = upstreams[key] {
            dedupeHits += 1
            existing.subscribers[subscriberId] = subscriber
            let replay = Self.materializeReplay(existing)
            if replay != nil {
                subscriber.receivedInitial = true
                fullSnapshotsDelivered += 1
            }
            lock.unlock()
            if let replay {
                onSnapshot(replay)
            }
            return makeCancel(key: key, subscriberId: subscriberId)
        }

        let upstream = Upstream(key: key)
        upstream.subscribers[subscriberId] = subscriber
        upstreams[key] = upstream
        lock.unlock()

        let snapshot: (Value) -> Void = { [weak self, weak upstream] value in
            if let upstream { self?.deliverSnapshot(upstream: upstream, value: value) }
        }
        let complete = { [weak self, weak upstream] in
            if let upstream { self?.completeUpstream(upstream) }
        }
        let cancel: () -> Void
        if let incremental = backend as? TelegramIncrementalBackend {
            cancel = incremental.startIncremental(
                source,
                arguments: arguments,
                emitSnapshot: snapshot,
                emitDelta: { [weak self, weak upstream] delta in
                    if let upstream { self?.deliverDelta(upstream: upstream, delta: delta) }
                },
                complete: complete
            )
        } else {
            cancel = backend.start(source, arguments: arguments, emit: snapshot, complete: complete)
        }

        lock.lock()
        if upstreams[key] !== upstream {
            lock.unlock()
            cancel()
            return {}
        }
        upstream.cancelUpstream = cancel
        lock.unlock()
        return makeCancel(key: key, subscriberId: subscriberId)
    }

    private func deliverSnapshot(upstream: Upstream, value: Value) {
        lock.lock()
        guard upstreams[upstream.key] === upstream else {
            lock.unlock()
            return
        }
        let needsDiff = upstream.subscribers.values.contains { $0.automaticDeltas && $0.receivedInitial }
        let previousValue = needsDiff ? Self.materializeReplay(upstream) : nil
        upstream.latestValue = value
        upstream.replayDeltas.removeAll(keepingCapacity: true)
        var keysValidated = upstream.latestListHasUniqueKeys
        let autoDelta = Self.computeAutoDelta(old: previousValue, new: value, keysValidated: &keysValidated)
        upstream.latestListHasUniqueKeys = keysValidated
        if upstream.subscribers.count == 1, let sub = upstream.subscribers.values.first {
            if let autoDelta {
                incrementalOpsDelivered += autoDelta.ops.count
                lock.unlock()
                sub.onDelta(autoDelta)
            } else {
                sub.receivedInitial = true
                fullSnapshotsDelivered += 1
                lock.unlock()
                sub.onSnapshot(value)
            }
            return
        }
        guard let autoDelta else {
            let targets = upstream.subscribers.keys
            for sub in upstream.subscribers.values { sub.receivedInitial = true }
            lock.unlock()
            deliver(targets, on: upstream) { $0.onSnapshot(value) }
            return
        }
        var snapshotTargets: [Int] = []
        var deltaTargets: [Int] = []
        for (id, sub) in upstream.subscribers {
            if sub.automaticDeltas, sub.receivedInitial {
                deltaTargets.append(id)
            } else {
                sub.receivedInitial = true
                snapshotTargets.append(id)
            }
        }
        lock.unlock()

        deliver(snapshotTargets, on: upstream) { $0.onSnapshot(value) }
        deliver(deltaTargets, on: upstream, operations: autoDelta.ops.count) { $0.onDelta(autoDelta) }
    }

    private func deliverDelta(upstream: Upstream, delta: TelegramListDelta) {
        lock.lock()
        guard upstreams[upstream.key] === upstream else {
            lock.unlock()
            return
        }
        upstream.latestListHasUniqueKeys = false
        if upstream.latestValue != nil {
            upstream.replayDeltas.append(ReplayDelta(field: delta.field, ops: delta.ops))
            if upstream.replayDeltas.count >= 256 {
                _ = Self.materializeReplay(upstream)
            }
        } else if let fallback = delta.fallbackSnapshot {
            upstream.latestValue = fallback()
        }
        if upstream.subscribers.count == 1, let sub = upstream.subscribers.values.first, sub.receivedInitial {
            incrementalOpsDelivered += delta.ops.count
            lock.unlock()
            sub.onDelta(delta)
            return
        }
        var deltaTargets: [Int] = []
        var snapshotTargets: [Int] = []
        for (id, sub) in upstream.subscribers {
            if sub.receivedInitial {
                deltaTargets.append(id)
            } else {
                snapshotTargets.append(id)
            }
        }
        let cached = snapshotTargets.isEmpty ? nil : Self.materializeReplay(upstream)
        if cached != nil {
            for id in snapshotTargets { upstream.subscribers[id]?.receivedInitial = true }
        }
        lock.unlock()

        deliver(deltaTargets, on: upstream, operations: delta.ops.count) { $0.onDelta(delta) }
        if let cached {
            deliver(snapshotTargets, on: upstream) { $0.onSnapshot(cached) }
        }
    }

    private func deliver(_ targets: some Sequence<Int>, on upstream: Upstream, operations: Int? = nil, send: (Subscriber) -> Void) {
        for id in targets {
            let subscriber: Subscriber? = lock.sync {
                guard let subscriber = upstream.subscribers[id] else { return nil }
                if let operations { incrementalOpsDelivered += operations } else { fullSnapshotsDelivered += 1 }
                return subscriber
            }
            if let subscriber { send(subscriber) }
        }
    }

    private static func materializeReplay(_ upstream: Upstream) -> Value? {
        guard !upstream.replayDeltas.isEmpty else { return upstream.latestValue }
        guard var current = upstream.latestValue else {
            upstream.replayDeltas.removeAll(keepingCapacity: true)
            return nil
        }
        upstream.latestValue = nil
        var start = 0
        while start < upstream.replayDeltas.count {
            let field = upstream.replayDeltas[start].field
            var end = start + 1
            while end < upstream.replayDeltas.count, upstream.replayDeltas[end].field == field {
                end += 1
            }
            current = applyToCached(current, field: field, deltas: upstream.replayDeltas[start..<end])
            start = end
        }
        upstream.replayDeltas.removeAll(keepingCapacity: true)
        upstream.latestValue = current
        return current
    }

    private func completeUpstream(_ upstream: Upstream) {
        let removed: (subs: [Subscriber], cancel: (() -> Void)?)? = lock.sync {
            guard upstreams[upstream.key] === upstream else { return nil }
            let subs = Array(upstream.subscribers.values)
            upstream.subscribers = [:]
            let cancel = upstream.cancelUpstream
            upstream.cancelUpstream = nil
            upstreams.removeValue(forKey: upstream.key)
            return (subs, cancel)
        }
        guard let removed else { return }
        removed.cancel?()
        for sub in removed.subs { sub.onComplete() }
    }

    private func makeCancel(key: UpstreamKey, subscriberId: Int) -> () -> Void {
        { [weak self] in
            guard let self else { return }
            let cancelAction: (() -> Void)? = self.lock.sync {
                guard let upstream = self.upstreams[key] else { return nil }
                upstream.subscribers.removeValue(forKey: subscriberId)
                guard upstream.subscribers.isEmpty else { return nil }
                self.upstreams.removeValue(forKey: key)
                defer { upstream.cancelUpstream = nil }
                return upstream.cancelUpstream
            }
            cancelAction?()
        }
    }

    private static func computeAutoDelta(old: Value?, new: Value, keysValidated: inout Bool) -> TelegramListDelta? {
        let oldKeysValidated = keysValidated
        keysValidated = false
        guard let old else { return nil }
        func delta(_ left: [Value], _ right: [Value], field: String?) -> TelegramListDelta? {
            guard oldKeysValidated || keyOf(left[0]) != nil else { return nil }
            if left == right {
                keysValidated = oldKeysValidated
                return nil
            }
            guard let ops = diffKeyedList(old: left, new: right, oldKeysValidated: oldKeysValidated) else { return nil }
            keysValidated = true
            guard !ops.isEmpty, ops.count * 2 <= max(left.count, right.count) else { return nil }
            return TelegramListDelta(field: field, ops: ops, fallbackSnapshot: { new })
        }
        if case let .list(oldList) = old, case let .list(newList) = new,
           !oldList.isEmpty, !newList.isEmpty {
            return delta(oldList, newList, field: nil)
        }
        if case let .record(oldRec) = old, case let .record(newRec) = new,
           case let .list(oldItems)? = oldRec["items"], case let .list(newItems)? = newRec["items"],
           !oldItems.isEmpty, !newItems.isEmpty, oldRec.count == newRec.count {
            for (key, value) in newRec where key != "items" {
                if oldRec[key] != value { return nil }
            }
            return delta(oldItems, newItems, field: "items")
        }
        return nil
    }

    private static func keyOf(_ item: Value) -> Value? {
        guard case let .record(rec) = item, let id = rec["id"], id != .null else { return nil }
        return id
    }

    private static func diffKeyedList(old: [Value], new: [Value], oldKeysValidated: Bool) -> [LoomListOp]? {
        var seen = Set<Value>()
        if !oldKeysValidated {
            seen.reserveCapacity(old.count)
            for item in old {
                guard let key = keyOf(item), seen.insert(key).inserted else { return nil }
            }
        }
        if old.count == new.count {
            var sameOrder = true
            var edits: [LoomListOp] = []
            for i in old.indices where old[i] != new[i] {
                guard let key = keyOf(old[i]), keyOf(new[i]) == key else {
                    sameOrder = false
                    break
                }
                if let op = LoomListMerge.diffUpdateOp(key: key, old: old[i], new: new[i], at: i) {
                    edits.append(op)
                }
            }
            if sameOrder {
                return edits
            }
        }
        seen.removeAll(keepingCapacity: true)
        seen.reserveCapacity(new.count)
        for item in new {
            guard let key = keyOf(item), seen.insert(key).inserted else { return nil }
        }
        return LoomListMerge.diff(
            left: old,
            right: new,
            id: { keyOf($0) ?? .null },
            isEqual: { $0 == $1 },
            key: { keyOf($0) ?? .null },
            record: { $0 }
        )
    }

    private static func applyToCached(_ current: Value, field: String?, deltas: ArraySlice<ReplayDelta>) -> Value {
        if let field {
            guard case var .record(rec) = current, case var .list(items) = rec[field] else { return current }
            for delta in deltas { applyOps(&items, delta.ops) }
            rec[field] = .list(items)
            return .record(rec)
        }
        guard case var .list(items) = current else { return current }
        for delta in deltas { applyOps(&items, delta.ops) }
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
