import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore

@objc public protocol LoomStoreXPC {
    func store(_ request: Data, reply: @escaping (Data) -> Void)
}

public enum LoomStoreWire {
    public static func interface() -> NSXPCInterface {
        NSXPCInterface(with: LoomStoreXPC.self)
    }

    static func encode(_ value: Value) -> Data? {
        guard let value = LoomAssetValue(value, limits: .storeBroker) else { return nil }
        return try? LoomAssetValuePayload.encode(value, limits: .storeBroker)
    }

    static func decode(_ data: Data) -> Value? {
        (try? LoomAssetValuePayload.decode(data, limits: .storeBroker))?.loomValue
    }

    static func isSuccess(_ parts: [Value]) -> Bool {
        guard parts.count == 5, parts[0] == .string("ok"),
              case let .int(bytes) = parts[1], case let .int(keys) = parts[2],
              case let .int(maxBytes) = parts[3], case let .int(maxKeys) = parts[4] else { return false }
        return bytes >= 0 && bytes <= maxBytes && keys >= 0 && keys <= maxKeys
    }

    static func load() -> Data {
        encode(.list([.string("load")])) ?? Data()
    }

    static func flush() -> Data {
        encode(.list([.string("flush")])) ?? Data()
    }

    static func apply(_ ops: [LoomStoreOp]) -> Data? {
        let list: [Value] = ops.map {
            switch $0 {
            case let .set(key, value): return .list([.string("set"), .string(key), value])
            case let .remove(key): return .list([.string("remove"), .string(key)])
            case .clear: return .list([.string("clear")])
            }
        }
        return encode(.list([.string("apply"), .list(list)]))
    }

    static func ok(_ usage: LoomStoreUsage, entries: [(String, Value)]? = nil) -> Data {
        var reply: [Value] = [.string("ok"), .int(usage.bytes), .int(usage.keys), .int(usage.maxBytes), .int(usage.maxKeys)]
        if let entries { reply.append(.list(entries.map { .list([.string($0.0), $0.1]) })) }
        return encode(.list(reply)) ?? Data()
    }

    static func error(_ error: LoomStoreError, _ key: String?) -> Data {
        encode(.list([.string("error"), .string(error.rawValue), key.map { .string($0) } ?? .null])) ?? Data()
    }

    static let violation = encode(.list([.string("error"), .string("protocol"), .null])) ?? Data()
}

public final class LoomStoreBrokerSession: NSObject, LoomStoreXPC {
    public let namespace: LoomStoreNamespace
    private let store: LoomStore
    private let session: LoomStoreSession
    private let lock = NSLock()
    private var bucket: LoomStoreBucket
    private var violations = 0
    private let onViolation: () -> Void
    public private(set) var closed = false

    public init(store: LoomStore, namespace: LoomStoreNamespace, onViolation: @escaping () -> Void = {}) {
        self.store = store
        self.namespace = namespace
        self.session = store.session(namespace)
        self.onViolation = onViolation
        let c = store.configuration
        self.bucket = LoomStoreBucket(rate: c.xpcRequestsPerSecond, burst: c.xpcRequestsBurst, now: ProcessInfo.processInfo.systemUptime)
    }

    public func store(_ request: Data, reply: @escaping (Data) -> Void) {
        handle(request, reply: reply)
    }

    private func violate(_ reply: (Data) -> Void) {
        let close: Bool = {
            lock.lock()
            defer { lock.unlock() }
            violations += 1
            if violations >= store.configuration.xpcMaxProtocolErrors, !closed {
                closed = true
                return true
            }
            return false
        }()
        reply(LoomStoreWire.violation)
        if close { onViolation() }
    }

    public func handle(_ request: Data, reply: @escaping (Data) -> Void) {
        let c = store.configuration
        let admitted: Bool = {
            lock.lock()
            defer { lock.unlock() }
            return !closed && bucket.take(1, now: ProcessInfo.processInfo.systemUptime)
        }()
        guard admitted else { return reply(LoomStoreWire.error(closed ? .unavailable : .rate, nil)) }
        guard request.count <= c.xpcMaxRequestBytes, case let .list(parts)? = LoomStoreWire.decode(request), case let .string(verb)? = parts.first else { return violate(reply) }
        let namespace = self.namespace
        let store = self.store
        let session = self.session
        guard !session.isRevoked else { return reply(LoomStoreWire.error(.unavailable, nil)) }
        switch verb {
        case "load" where parts.count == 1:
            store.prepare(namespace) {
                guard store.isLoaded(namespace) else { return reply(LoomStoreWire.error(.unavailable, nil)) }
                let entries = store.keys(namespace).compactMap { key in store.get(namespace, key).map { (key, $0) } }
                reply(LoomStoreWire.ok(store.usage(namespace), entries: entries))
            }
        case "apply" where parts.count == 2:
            guard case let .list(raw) = parts[1], !raw.isEmpty, raw.count <= c.xpcMaxOps else { return violate(reply) }
            var ops: [LoomStoreOp] = []
            for item in raw {
                guard case let .list(f) = item, case let .string(op)? = f.first else { return violate(reply) }
                switch (op, f.count) {
                case ("set", 3):
                    guard case let .string(key) = f[1] else { return violate(reply) }
                    ops.append(.set(key, f[2]))
                case ("remove", 2):
                    guard case let .string(key) = f[1] else { return violate(reply) }
                    ops.append(.remove(key))
                case ("clear", 1):
                    ops.append(.clear)
                default:
                    return violate(reply)
                }
            }
            store.prepare(namespace) {
                guard store.isLoaded(namespace) else { return reply(LoomStoreWire.error(.unavailable, nil)) }
                var failure: (LoomStoreError, String?)?
                store.apply(namespace, ops, generation: session.generation) { failure = ($0, $1) }
                if let failure {
                    reply(LoomStoreWire.error(failure.0, failure.1))
                } else {
                    reply(LoomStoreWire.ok(store.usage(namespace)))
                }
            }
        case "flush" where parts.count == 1:
            store.flushNow {
                if session.isRevoked {
                    reply(LoomStoreWire.error(.unavailable, nil))
                } else {
                    reply(LoomStoreWire.ok(store.usage(namespace)))
                }
            }
        default:
            violate(reply)
        }
    }
}

public final class LoomStoreBroker {
    public let store: LoomStore

    public init(store: LoomStore) {
        self.store = store
    }

    public func session(_ namespace: LoomStoreNamespace, onViolation: @escaping () -> Void = {}) -> LoomStoreBrokerSession {
        LoomStoreBrokerSession(store: store, namespace: namespace, onViolation: onViolation)
    }

    @discardableResult
    public func export(_ connection: NSXPCConnection, namespace: LoomStoreNamespace) -> LoomStoreBrokerSession {
        let session = self.session(namespace) { [weak connection] in connection?.invalidate() }
        connection.exportedInterface = LoomStoreWire.interface()
        connection.exportedObject = session
        return session
    }
}

public final class LoomStoreRemote: LoomStoreSpace {
    private let send: (Data, @escaping (Data) -> Void) -> Void
    private let limits: LoomStoreLimits
    private var entries: [String: (value: Value, bytes: Int)] = [:]
    private var bytes = 0
    private var maxBytes: Int
    private var maxKeys: Int
    private var ready = false
    private var waiters: [() -> Void] = []
    private struct PendingFlush {
        let through: Int
        let done: (Bool) -> Void
    }

    private var outbox: [(op: LoomStoreOp, failed: (LoomStoreError, String?) -> Void)] = []
    private var pendingFlushes: [PendingFlush] = []
    private var inFlight = false
    private var sentWrites = 0
    private var unreportedWriteFailure = false
    private var scheduled = false
    private var loading = false
    private var reloadRequested = false
    private var observers: [Int: (key: String?, handler: (String?) -> Void)] = [:]
    private var nextToken = 0
    public var batchDelay: TimeInterval = 0.1

    public init(limits: LoomStoreLimits = LoomStoreLimits(), send: @escaping (Data, @escaping (Data) -> Void) -> Void) {
        self.limits = limits
        self.send = send
        self.maxBytes = limits.maxBytes
        self.maxKeys = limits.maxKeys
    }

    public convenience init(proxy: LoomStoreXPC, limits: LoomStoreLimits = LoomStoreLimits()) {
        self.init(limits: limits) { request, reply in proxy.store(request, reply: reply) }
    }

    public var isReady: Bool { ready }

    public func prepare(_ done: @escaping () -> Void) {
        if ready { return done() }
        waiters.append(done)
        reload()
    }

    private func reload() {
        guard !loading else { return }
        guard !inFlight, outbox.isEmpty else {
            reloadRequested = true
            return
        }
        reloadRequested = false
        loading = true
        let revision = sentWrites
        send(LoomStoreWire.load()) { [weak self] data in
            DispatchQueue.main.async { self?.didLoad(data, at: revision) }
        }
    }

    private func didLoad(_ data: Data, at revision: Int) {
        loading = false
        guard revision == sentWrites, outbox.isEmpty else {
            reload()
            return
        }
        guard case let .list(parts)? = LoomStoreWire.decode(data), parts.count == 6, case .string("ok") = parts[0],
              case let .int(declaredBytes) = parts[1], case let .int(declaredKeys) = parts[2],
              case let .int(max) = parts[3], case let .int(keys) = parts[4], case let .list(list) = parts[5],
              max >= 0, max <= limits.maxBytes, keys >= 0, keys <= limits.maxKeys,
              declaredBytes >= 0, declaredBytes <= max, declaredKeys == list.count, declaredKeys <= keys else { return }
        var fresh: [String: (Value, Int)] = [:]
        var total = 0
        for item in list {
            guard case let .list(pair) = item, pair.count == 2, case let .string(key) = pair[0],
                  LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes), fresh[key] == nil,
                  let encoded = LoomStoreCodec.encode(pair[1], limit: max - total) else { return }
            let size = key.utf8.count + encoded.count
            guard size <= max - total else { return }
            fresh[key] = (pair[1], size)
            total += size
        }
        guard total == declaredBytes else { return }
        entries = fresh.mapValues { (value: $0.0, bytes: $0.1) }
        bytes = total
        maxBytes = max
        maxKeys = keys
        ready = true
        let w = waiters
        waiters = []
        w.forEach { $0() }
        notify(nil)
    }

    public func get(_ key: String) -> Value? { entries[key]?.value }

    public func keys(prefix: String) -> [String] {
        entries.keys.filter { prefix.isEmpty || $0.hasPrefix(prefix) }.sorted()
    }

    public func usage() -> LoomStoreUsage {
        LoomStoreUsage(bytes: bytes, keys: entries.count, maxBytes: maxBytes, maxKeys: maxKeys)
    }

    public func apply(_ ops: [LoomStoreOp], failed: @escaping (LoomStoreError, String?) -> Void) {
        guard !ops.isEmpty else { return }
        var changed: Set<String>? = []
        var cleared = false
        var updates: [String: (value: Value, bytes: Int)?] = [:]
        var nextBytes = bytes
        var nextCount = entries.count
        func current(_ key: String) -> (value: Value, bytes: Int)? {
            if let update = updates[key] { return update }
            return cleared ? nil : entries[key]
        }
        for op in ops {
            switch op {
            case let .set(key, value):
                guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return failed(.key, key) }
                guard let encoded = LoomStoreCodec.encode(value, limit: maxBytes), let normal = LoomStoreCodec.decode(encoded) else { return failed(.value, key) }
                let size = key.utf8.count + encoded.count
                let old = current(key)
                guard size <= maxBytes - (nextBytes - (old?.bytes ?? 0)) else { return failed(.quota, key) }
                if old == nil {
                    guard nextCount < maxKeys else { return failed(.keys, key) }
                    nextCount += 1
                }
                nextBytes += size - (old?.bytes ?? 0)
                updates[key] = (normal, size)
                changed?.insert(key)
            case let .remove(key):
                guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return failed(.key, key) }
                if let old = current(key) {
                    nextBytes -= old.bytes
                    nextCount -= 1
                }
                updates[key] = .some(nil)
                changed?.insert(key)
            case .clear:
                cleared = true
                updates.removeAll(keepingCapacity: true)
                nextBytes = 0
                nextCount = 0
                changed = nil
            }
        }
        if cleared { entries.removeAll(keepingCapacity: true) }
        for (key, entry) in updates { entries[key] = entry }
        bytes = nextBytes
        var reportFailure: ((LoomStoreError, String?) -> Void)? = failed
        let failOnce: (LoomStoreError, String?) -> Void = { error, key in
            let report = reportFailure
            reportFailure = nil
            report?(error, key)
        }
        for op in ops { outbox.append((op, failOnce)) }
        notify(changed)
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + batchDelay) { [weak self] in self?.flush() }
    }

    public func flush() {
        scheduled = false
        drainOutbox()
    }

    public func flush(_ done: @escaping (Bool) -> Void) {
        if unreportedWriteFailure {
            unreportedWriteFailure = false
            done(false)
        } else {
            pendingFlushes.append(PendingFlush(through: sentWrites + outbox.count, done: done))
        }
        flush()
    }

    private func drainOutbox() {
        guard !inFlight else { return }
        let through = pendingFlushes.first?.through ?? sentWrites + outbox.count
        if through == sentWrites {
            guard !pendingFlushes.isEmpty else {
                if reloadRequested { reload() }
                return
            }
            inFlight = true
            send(LoomStoreWire.flush()) { [weak self] data in
                DispatchQueue.main.async { self?.didPersist(through: through, reply: data) }
            }
            return
        }
        let count = min(256, through - sentWrites)
        let batch = Array(outbox.prefix(count))
        outbox.removeFirst(count)
        sentWrites += count
        inFlight = true
        let receive: (Data) -> Void = { [weak self] data in
            DispatchQueue.main.async {
                guard let self else { return }
                let parts = LoomStoreWire.decode(data)?.asList ?? []
                if !LoomStoreWire.isSuccess(parts) {
                    let waiters = self.pendingFlushes
                    self.pendingFlushes = []
                    self.unreportedWriteFailure = waiters.isEmpty
                    self.ready = false
                    self.reload()
                    let error = parts.count > 1 ? parts[1].asString.flatMap(LoomStoreError.init(rawValue:)) : nil
                    let key = parts.count > 2 ? parts[2].asString : nil
                    for write in batch { write.failed(error ?? .unavailable, key) }
                    for waiter in waiters { waiter.done(false) }
                }
                self.inFlight = false
                self.drainOutbox()
            }
        }
        if let request = LoomStoreWire.apply(batch.map { $0.op }) {
            send(request, receive)
        } else {
            receive(LoomStoreWire.error(.value, nil))
        }
    }

    private func didPersist(through: Int, reply: Data) {
        let persisted = LoomStoreWire.decode(reply)?.asList.map(LoomStoreWire.isSuccess) ?? false
        let waiters = Array(pendingFlushes.prefix { $0.through == through })
        pendingFlushes.removeFirst(waiters.count)
        for waiter in waiters { waiter.done(persisted) }
        inFlight = false
        drainOutbox()
    }

    deinit {
        let waiters = pendingFlushes
        if !waiters.isEmpty {
            DispatchQueue.main.async { waiters.forEach { $0.done(false) } }
        }
    }

    public func observe(_ key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation {
        nextToken += 1
        let token = nextToken
        observers[token] = (key, handler)
        return LoomStoreObservation { [weak self] in self?.observers[token] = nil }
    }

    private func notify(_ keys: Set<String>?) {
        let targets = observers.values.filter { o in o.key == nil || keys == nil || keys!.contains(o.key!) }
        guard !targets.isEmpty else { return }
        DispatchQueue.main.async { for o in targets { o.handler(o.key) } }
    }
}
