import Foundation
import LoomApp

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
        lock.withLock {
            if let removed = slotBytes.removeValue(forKey: slotId) {
                retainedBytes = max(0, retainedBytes - removed)
            }
        }
    }

    var stats: TelegramMemoryStats {
        lock.withLock {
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
        let cb: ((TelegramAPIError) -> Void)? = lock.withLock {
            rejections += 1
            return onExceeded
        }
        cb?(TelegramAPIError(.memoryCapExceeded, message: detail, operation: operation))
        return false
    }
}

struct TelegramSharedHubMetrics: Equatable {
    let activeUpstreamCount: Int
    let activeSubscriberCount: Int
    let totalSubscribes: Int
    let dedupeHits: Int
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
        let onComplete: () -> Void

        init(onSnapshot: @escaping (Value) -> Void, onComplete: @escaping () -> Void) {
            self.onSnapshot = onSnapshot
            self.onComplete = onComplete
        }
    }

    private final class Upstream {
        let key: UpstreamKey
        var subscribers: [Int: Subscriber] = [:]
        var latestValue: Value?
        var cancelUpstream: (() -> Void)?

        init(key: UpstreamKey) {
            self.key = key
        }
    }

    private let lock = NSRecursiveLock()
    private var upstreams: [UpstreamKey: Upstream] = [:]
    private var totalSubscribes = 0
    private var dedupeHits = 0
    private var fullSnapshotsDelivered = 0

    public init() {}

    deinit {
        for upstream in upstreams.values { upstream.cancelUpstream?() }
    }

    var metrics: TelegramSharedHubMetrics {
        lock.withLock {
            TelegramSharedHubMetrics(
                activeUpstreamCount: upstreams.count,
                activeSubscriberCount: upstreams.values.reduce(0) { $0 + $1.subscribers.count },
                totalSubscribes: totalSubscribes,
                dedupeHits: dedupeHits,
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
        onComplete: @escaping () -> Void
    ) -> () -> Void {
        let key = UpstreamKey(source: source, args: rawArgs, visibilityScope: visibilityScope)
        let subscriber = Subscriber(onSnapshot: onSnapshot, onComplete: onComplete)

        lock.lock()
        totalSubscribes += 1
        let subscriberId = totalSubscribes
        if let existing = upstreams[key] {
            dedupeHits += 1
            existing.subscribers[subscriberId] = subscriber
            let replay = existing.latestValue
            if replay != nil { fullSnapshotsDelivered += 1 }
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
        let cancel = backend.start(source, arguments: arguments, emit: snapshot, complete: complete)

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
        upstream.latestValue = value
        let targets = upstream.subscribers.keys
        lock.unlock()
        for id in targets {
            let subscriber: Subscriber? = lock.withLock {
                guard let subscriber = upstream.subscribers[id] else { return nil }
                fullSnapshotsDelivered += 1
                return subscriber
            }
            subscriber?.onSnapshot(value)
        }
    }

    private func completeUpstream(_ upstream: Upstream) {
        let removed: (subs: [Subscriber], cancel: (() -> Void)?)? = lock.withLock {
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
            let cancelAction: (() -> Void)? = self.lock.withLock {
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
}
