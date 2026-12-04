import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore

public enum LoomStoreOp: Equatable {
    case set(String, Value)
    case remove(String)
    case clear
}

public struct LoomStoreUsage: Equatable {
    public var bytes: Int
    public var keys: Int
    public var maxBytes: Int
    public var maxKeys: Int
}

public struct LoomStoreRow: Equatable {
    public let id: Data
    public let kind: LoomStoreNamespace.Kind
    public let label: String
    public var bytes: Int
    public var keys: Int
    public var updated: Int
}

public final class LoomStoreObservation {
    private var cancelled: (() -> Void)?

    init(_ cancel: @escaping () -> Void) {
        self.cancelled = cancel
    }

    public func cancel() {
        cancelled?()
        cancelled = nil
    }

    deinit { cancel() }
}

public protocol LoomStoreSpace: AnyObject {
    var isReady: Bool { get }
    func prepare(_ done: @escaping () -> Void)
    func get(_ key: String) -> Value?
    func keys(prefix: String) -> [String]
    func usage() -> LoomStoreUsage
    func apply(_ ops: [LoomStoreOp], failed: @escaping (LoomStoreError, String?) -> Void)
    func flush(_ done: @escaping (Bool) -> Void)
    func observe(_ key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation
}

public final class LoomStore {
    typealias Entry = (value: Value, data: Data)

    private struct Space {
        let kind: LoomStoreNamespace.Kind
        let label: String
        var entries: [String: Entry] = [:]
        var bytes = 0
    }

    private struct Pending {
        let ops: [LoomStoreOp]
        let failed: (LoomStoreError, String?) -> Void
    }

    private struct Observer {
        let key: String?
        let handler: (String?) -> Void
    }

    public let configuration: LoomStoreConfiguration
    private let backend: LoomStoreBackend
    private let assetClient: LoomAssetClient?
    private let persistenceQueue = DispatchQueue(label: "LoomStore.read", qos: .utility)
    private let queue = DispatchQueue(label: "LoomStore.flush", qos: .utility)
    private let lock = NSLock()
    private let now: () -> TimeInterval

    private var spaces: [Data: Space] = [:]
    private var waiters: [Data: [() -> Void]] = [:]
    private var pending: [Data: [Pending]] = [:]
    private var generations: [Data: Int] = [:]
    private var rows: [Data: LoomStoreRow] = [:]
    private var registryLoaded = false
    private var registryLoading = true
    private var registryWaiters: [() -> Void] = []
    private var dirty: Set<Data> = []
    private var removed: Set<Data> = []
    private var flushScheduled = false
    private var committing = false
    private var commitWaiters: [() -> Void] = []
    private var buckets: [Data: LoomStoreBucket] = [:]
    private var untrustedBucket: LoomStoreBucket?
    private var observers: [Data: [Int: Observer]] = [:]
    private var nextToken = 0

    public init(
        backend: LoomStoreBackend,
        configuration: LoomStoreConfiguration = .default,
        isolatesPersistence: Bool = false,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.backend = backend
        self.assetClient = isolatesPersistence ? .shared : nil
        self.configuration = configuration
        self.now = now
        loadRegistry()
    }

    public func session(_ namespace: LoomStoreNamespace) -> LoomStoreSession {
        LoomStoreSession(store: self, namespace: namespace, generation: locked { generations[namespace.id] ?? 0 })
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: Registry

    private func loadRegistry() {
        backend.loadRegistry { [weak self] data in
            guard let self else { return }
            guard let data, let assetClient = self.assetClient else {
                self.registryDidLoad(data.flatMap(LoomStoreCodec.decode), byteCount: data?.count)
                return
            }
            self.persistenceQueue.async {
                do {
                    let value = try assetClient.value(data, operation: .storeRegistry)
                    self.registryDidLoad(value.loomValue, byteCount: data.count)
                } catch LoomAssetClient.Failure.malformed {
                    self.registryDidLoad(nil, byteCount: data.count)
                } catch {
                    self.locked { self.registryLoading = false }
                }
            }
        }
    }

    private func registryDidLoad(_ value: Value?, byteCount: Int?) {
        var decoded: [Data: LoomStoreRow] = [:]
        if let value, let rows = LoomStore.decodeRegistry(value, max: configuration.accountMaxNamespaces * 2) {
            for row in rows { decoded[row.id] = row }
        } else if let byteCount {
            NSLog("LoomStore: the registry is unreadable (%d bytes); starting from an empty one", byteCount)
        }
        let (waiting, preload): ([() -> Void], [Data]) = locked {
            for (id, row) in decoded where rows[id] == nil && !removed.contains(id) { rows[id] = row }
            registryLoaded = true
            registryLoading = false
            let w = registryWaiters
            registryWaiters = []
            var budget = configuration.preloadBytes
            var ids: [Data] = []
            for row in rows.values.sorted(by: { $0.bytes < $1.bytes }) where spaces[row.id] == nil {
                guard row.bytes <= budget else { break }
                budget -= row.bytes
                ids.append(row.id)
            }
            return (w, ids)
        }
        waiting.forEach { $0() }
        for id in preload {
            guard let row = locked({ rows[id] }) else { continue }
            load(LoomStoreNamespace(kind: row.kind, label: row.label, id: id), done: nil)
        }
    }

    public func whenRegistryLoaded(_ done: @escaping () -> Void) {
        let state: (ready: Bool, start: Bool) = locked {
            if registryLoaded { return (true, false) }
            registryWaiters.append(done)
            let start = !registryLoading
            registryLoading = true
            return (false, start)
        }
        if state.ready { done() }
        if state.start { loadRegistry() }
    }

    public var namespaces: [LoomStoreRow] {
        locked { rows.values.sorted { $0.label < $1.label } }
    }

    static func encodeRegistry(_ rows: [LoomStoreRow]) -> Data {
        let list: [Value] = rows.sorted { $0.id.lexicographicallyPrecedes($1.id) }.map {
            .list([.string($0.id.map { String(format: "%02x", $0) }.joined()), .string($0.kind.rawValue), .string($0.label), .int($0.bytes), .int($0.keys), .int($0.updated)])
        }
        return LoomStoreCodec.encode(.list(list)) ?? Data()
    }

    static func decodeRegistry(_ data: Data, max: Int) -> [LoomStoreRow]? {
        guard let value = LoomStoreCodec.decode(data) else { return nil }
        return decodeRegistry(value, max: max)
    }

    private static func decodeRegistry(_ value: Value, max: Int) -> [LoomStoreRow]? {
        guard case let .list(list) = value, list.count <= max else { return nil }
        var out: [LoomStoreRow] = []
        var seen = Set<Data>()
        for item in list {
            guard case let .list(f) = item, f.count == 6, case let .string(hex) = f[0],
                  hex.utf8.count == LoomStoreNamespace.idLength * 2, let id = Data(hex: hex),
                  id.count == LoomStoreNamespace.idLength, seen.insert(id).inserted,
                  case let .string(k) = f[1], let kind = LoomStoreNamespace.Kind(rawValue: k), case let .string(label) = f[2],
                  case let .int(bytes) = f[3], case let .int(keys) = f[4], case let .int(updated) = f[5], bytes >= 0, keys >= 0 else { return nil }
            out.append(LoomStoreRow(id: id, kind: kind, label: label, bytes: bytes, keys: keys, updated: updated))
        }
        return out
    }

    // MARK: Loading

    public func isLoaded(_ namespace: LoomStoreNamespace) -> Bool {
        locked { spaces[namespace.id] != nil }
    }

    public func prepare(_ namespace: LoomStoreNamespace, _ done: (() -> Void)? = nil) {
        load(namespace, done: done)
    }

    private func load(_ namespace: LoomStoreNamespace, done: (() -> Void)?) {
        let id = namespace.id
        let (ready, start, generation): (Bool, Bool, Int) = locked {
            if spaces[id] != nil { return (true, false, 0) }
            let first = waiters[id] == nil
            waiters[id, default: []].append(done ?? {})
            return (false, first, generations[id] ?? 0)
        }
        if ready {
            done?()
            return
        }
        guard start else { return }
        backend.load([id]) { [weak self] blobs in
            guard let self else { return }
            let blob = blobs[id]
            let limits = self.configuration.limits(for: namespace.kind)
            guard let blob, let assetClient = self.assetClient else {
                let entries = blob.flatMap { LoomStoreCodec.decodeBlob($0, limits: limits) }
                self.didLoad(namespace, entries: entries, byteCount: blob?.count, generation: generation)
                return
            }
            self.persistenceQueue.async {
                do {
                    let value = try assetClient.value(blob, operation: .storeBlob)
                    let entries = Self.canonicalEntries(value, limits: limits)
                    self.didLoad(namespace, entries: entries, byteCount: blob.count, generation: generation)
                } catch LoomAssetClient.Failure.malformed {
                    self.didLoad(namespace, entries: nil, byteCount: blob.count, generation: generation)
                } catch {
                    self.didFailLoad(namespace)
                }
            }
        }
    }

    private static func canonicalEntries(_ value: LoomAssetValue, limits: LoomStoreLimits) -> [String: Entry]? {
        guard case let .record(record) = value, record.count <= limits.maxKeys else { return nil }
        var entries: [String: Entry] = [:]
        var remaining = limits.maxBytes
        for (key, entry) in record {
            let keyBytes = key.utf8.count
            guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes), keyBytes <= remaining else { return nil }
            let value = entry.loomValue
            guard let data = LoomStoreCodec.encode(value, limit: remaining - keyBytes) else { return nil }
            entries[key] = (value, data)
            remaining -= keyBytes + data.count
        }
        return entries
    }

    private func didFailLoad(_ namespace: LoomStoreNamespace) {
        let (callbacks, queued): ([() -> Void], [Pending]) = locked {
            let id = namespace.id
            return (waiters.removeValue(forKey: id) ?? [], pending.removeValue(forKey: id) ?? [])
        }
        for batch in queued { batch.failed(.unavailable, nil) }
        callbacks.forEach { $0() }
    }

    private func didLoad(_ namespace: LoomStoreNamespace, entries: [String: Entry]?, byteCount: Int?, generation: Int) {
        let id = namespace.id
        var space = Space(kind: namespace.kind, label: namespace.label)
        if let entries {
            space.entries = entries
            space.bytes = entries.reduce(0) { $0 + $1.key.utf8.count + $1.value.1.count }
        } else if let byteCount {
            NSLog("LoomStore: namespace %@ is unreadable (%d bytes); it loads empty", namespace.description, byteCount)
        }
        let (callbacks, queued): ([() -> Void], [Pending]) = locked {
            if (generations[id] ?? 0) != generation { space = Space(kind: namespace.kind, label: namespace.label) }
            if spaces[id] == nil { spaces[id] = space }
            if var row = rows[id], row.bytes != space.bytes || row.keys != space.entries.count {
                row.bytes = space.bytes
                row.keys = space.entries.count
                rows[id] = row
            }
            let c = waiters.removeValue(forKey: id) ?? []
            let p = pending.removeValue(forKey: id) ?? []
            return (c, p)
        }
        for p in queued { apply(namespace, p.ops, failed: p.failed) }
        callbacks.forEach { $0() }
        notify(id, keys: nil)
    }

    // MARK: Reading

    public func get(_ namespace: LoomStoreNamespace, _ key: String) -> Value? {
        locked { spaces[namespace.id]?.entries[key]?.value }
    }

    public func keys(_ namespace: LoomStoreNamespace, prefix: String = "") -> [String] {
        let all: [String] = locked { spaces[namespace.id].map { Array($0.entries.keys) } ?? [] }
        return (prefix.isEmpty ? all : all.filter { $0.hasPrefix(prefix) }).sorted()
    }

    public func usage(_ namespace: LoomStoreNamespace) -> LoomStoreUsage {
        let limits = configuration.limits(for: namespace.kind)
        return locked {
            let space = spaces[namespace.id]
            return LoomStoreUsage(bytes: space?.bytes ?? rows[namespace.id]?.bytes ?? 0, keys: space?.entries.count ?? rows[namespace.id]?.keys ?? 0, maxBytes: limits.maxBytes, maxKeys: limits.maxKeys)
        }
    }

    // MARK: Writing

    private func registryReadyForWrites() -> Bool {
        guard assetClient != nil else { return true }
        let state: (ready: Bool, start: Bool) = locked {
            if registryLoaded { return (true, false) }
            let start = !registryLoading
            registryLoading = true
            return (false, start)
        }
        if state.start { loadRegistry() }
        return state.ready
    }

    private enum Prepared {
        case set(String, Entry)
        case remove(String)
        case clear
    }

    @discardableResult
    public func apply(_ namespace: LoomStoreNamespace, _ ops: [LoomStoreOp], generation: Int? = nil, failed: @escaping (LoomStoreError, String?) -> Void = { _, _ in }) -> LoomStoreError? {
        guard registryReadyForWrites() else { return fail(.unavailable, nil, failed) }
        let limits = configuration.limits(for: namespace.kind)
        var prepared: [Prepared] = []
        prepared.reserveCapacity(ops.count)
        for op in ops {
            switch op {
            case let .set(key, value):
                guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return fail(.key, key, failed) }
                switch LoomStoreCodec.encodeChecked(value, limit: limits.maxBytes) {
                case let .success(data): prepared.append(.set(key, (LoomStoreCodec.decode(data) ?? value, data)))
                case let .failure(error): return fail(error, key, failed)
                }
            case let .remove(key):
                guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return fail(.key, key, failed) }
                prepared.append(.remove(key))
            case .clear:
                prepared.append(.clear)
            }
        }
        let id = namespace.id
        enum Outcome { case done(Set<String>?, Bool), wait, error(LoomStoreError, String?) }
        let outcome: Outcome = locked {
            if let generation, generation != (generations[id] ?? 0) { return .error(.unavailable, nil) }
            let t = now()
            var bucket = buckets[id] ?? LoomStoreBucket(rate: limits.opsPerSecond, burst: limits.opsBurst, now: t)
            guard bucket.take(Double(max(1, ops.count)), now: t) else {
                buckets[id] = bucket
                return .error(.rate, nil)
            }
            buckets[id] = bucket
            if namespace.isUntrusted {
                var shared = untrustedBucket ?? LoomStoreBucket(rate: configuration.untrustedOpsPerSecond, burst: configuration.untrustedOpsBurst, now: t)
                let ok = shared.take(Double(max(1, ops.count)), now: t)
                untrustedBucket = shared
                guard ok else { return .error(.rate, nil) }
            }
            guard var space = spaces[id] else {
                guard (pending[id]?.count ?? 0) < configuration.maxPendingBatches else { return .error(.rate, nil) }
                pending[id, default: []].append(Pending(ops: ops, failed: failed))
                return .wait
            }
            var overlay: [String: Entry?] = [:]
            var cleared = false
            var changed: Set<String> = []
            for p in prepared {
                switch p {
                case let .set(key, entry):
                    overlay[key] = .some(entry)
                    changed.insert(key)
                case let .remove(key):
                    overlay[key] = .some(nil)
                    changed.insert(key)
                case .clear:
                    cleared = true
                    overlay = [:]
                    changed = []
                }
            }
            var bytes = cleared ? 0 : space.bytes
            var count = cleared ? 0 : space.entries.count
            for (key, entry) in overlay {
                let old = cleared ? nil : space.entries[key]
                if let old {
                    bytes -= key.utf8.count + old.data.count
                    count -= 1
                }
                if let entry {
                    bytes += key.utf8.count + entry.data.count
                    count += 1
                }
            }
            if bytes > limits.maxBytes { return .error(.quota, overlay.keys.sorted().first) }
            if count > limits.maxKeys { return .error(.keys, overlay.keys.sorted().first) }
            let isNew = rows[id] == nil
            if isNew, bytes > 0, rows.count >= configuration.accountMaxNamespaces { return .error(.account, nil) }
            let otherBytes = rows.reduce(0) { $0 + ($1.key == id ? 0 : $1.value.bytes) }
            if bytes > space.bytes, otherBytes + bytes > configuration.accountMaxBytes { return .error(.account, nil) }
            if namespace.isUntrusted {
                let untrusted = rows.values.filter { $0.id != id && ($0.kind == .widget || $0.kind == .document) }
                if isNew, bytes > 0, untrusted.count >= configuration.untrustedMaxNamespaces { return .error(.account, nil) }
                if bytes > space.bytes, untrusted.reduce(0, { $0 + $1.bytes }) + bytes > configuration.untrustedMaxBytes { return .error(.account, nil) }
            }
            let clearedKeys = cleared ? Set(space.entries.keys) : []
            if cleared { space.entries = [:] }
            for (key, entry) in overlay { space.entries[key] = entry }
            space.bytes = bytes
            spaces[id] = space
            if isNew && count == 0 { return .done([], false) }
            rows[id] = LoomStoreRow(id: id, kind: namespace.kind, label: namespace.label, bytes: bytes, keys: count, updated: Int(Date().timeIntervalSince1970))
            removed.remove(id)
            dirty.insert(id)
            return .done(cleared ? nil : changed.union(clearedKeys), true)
        }
        switch outcome {
        case .wait:
            prepare(namespace)
            return nil
        case let .error(error, key):
            return fail(error, key, failed)
        case let .done(changed, wrote):
            if wrote { scheduleFlush(namespace.isUntrusted ? configuration.untrustedFlushDelay : configuration.flushDelay) }
            if let changed {
                if !changed.isEmpty { notify(id, keys: changed) }
            } else {
                notify(id, keys: nil)
            }
            return nil
        }
    }

    private func fail(_ error: LoomStoreError, _ key: String?, _ failed: (LoomStoreError, String?) -> Void) -> LoomStoreError {
        failed(error, key)
        return error
    }

    public func generation(_ namespace: LoomStoreNamespace) -> Int {
        locked { generations[namespace.id] ?? 0 }
    }

    public func remove(namespace: LoomStoreNamespace) {
        remove(ids: [namespace.id])
    }

    private func remove(ids: [Data]) {
        guard !ids.isEmpty else { return }
        locked {
            for id in ids {
                spaces[id] = nil
                rows[id] = nil
                pending[id] = nil
                buckets[id] = nil
                dirty.remove(id)
                removed.insert(id)
                generations[id, default: 0] += 1
            }
        }
        for id in ids { notify(id, keys: nil) }
        scheduleFlush(configuration.flushDelay)
    }

    public func sweep(kinds: Set<LoomStoreNamespace.Kind>, keeping: Set<LoomStoreNamespace>) {
        whenRegistryLoaded { [weak self] in
            guard let self else { return }
            let keep = Set(keeping.map { $0.id })
            let ids: [Data] = self.locked { self.rows.values.filter { kinds.contains($0.kind) && !keep.contains($0.id) }.map { $0.id } }
            self.remove(ids: ids)
        }
    }

    // MARK: Flushing

    private func scheduleFlush(_ delay: TimeInterval) {
        let schedule: Bool = locked {
            guard !flushScheduled else { return false }
            flushScheduled = true
            return true
        }
        guard schedule else { return }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.flush() }
    }

    private func flush() {
        whenRegistryLoaded { [weak self] in self?.queue.async { self?.commit() } }
    }

    private func commit() {
        let work: (blobs: [Data: Data?], registry: Data)? = locked {
            flushScheduled = false
            guard !committing, !dirty.isEmpty || !removed.isEmpty else { return nil }
            committing = true
            var blobs: [Data: Data?] = [:]
            for id in removed { blobs[id] = .some(nil) }
            for id in dirty {
                guard let space = spaces[id] else { continue }
                let entries = space.entries.sorted { $0.key < $1.key }.map { ($0.key, $0.value.data) }
                blobs[id] = entries.isEmpty ? .some(nil) : .some(LoomStoreCodec.encodeBlob(entries))
            }
            dirty = []
            removed = []
            return (blobs, LoomStore.encodeRegistry(Array(rows.values)))
        }
        guard let work else {
            let waiting: [() -> Void] = locked {
                if committing { return [] }
                let w = commitWaiters
                commitWaiters = []
                return w
            }
            waiting.forEach { $0() }
            return
        }
        backend.commit(work.blobs, registry: work.registry) { [weak self] in
            guard let self else { return }
            self.locked { self.committing = false }
            self.queue.async { self.commit() }
        }
    }

    public func flushNow(_ done: @escaping () -> Void) {
        locked { commitWaiters.append(done) }
        whenRegistryLoaded { [weak self] in self?.queue.async { self?.commit() } }
    }

    @discardableResult
    public func flushAndWait(timeout: TimeInterval) -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        flushNow { semaphore.signal() }
        return semaphore.wait(timeout: .now() + timeout) == .success
    }

    // MARK: Observing

    public func observe(_ namespace: LoomStoreNamespace, key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation {
        let id = namespace.id
        let token: Int = locked {
            nextToken += 1
            observers[id, default: [:]][nextToken] = Observer(key: key, handler: handler)
            return nextToken
        }
        return LoomStoreObservation { [weak self] in
            self?.locked { _ = self?.observers[id]?.removeValue(forKey: token) }
        }
    }

    private func notify(_ id: Data, keys: Set<String>?) {
        let targets: [(Observer, String?)] = locked {
            guard let list = observers[id]?.values else { return [] }
            var out: [(Observer, String?)] = []
            for o in list {
                if let key = o.key {
                    if keys == nil || keys!.contains(key) { out.append((o, key)) }
                } else {
                    out.append((o, nil))
                }
            }
            return out
        }
        guard !targets.isEmpty else { return }
        DispatchQueue.main.async { for (o, key) in targets { o.handler(key) } }
    }
}

public final class LoomStoreSession: LoomStoreSpace {
    public let store: LoomStore
    public let namespace: LoomStoreNamespace

    public let generation: Int

    init(store: LoomStore, namespace: LoomStoreNamespace, generation: Int) {
        self.store = store
        self.namespace = namespace
        self.generation = generation
    }

    public var isRevoked: Bool { store.generation(namespace) != generation }

    public var isReady: Bool { store.isLoaded(namespace) }
    public func prepare(_ done: @escaping () -> Void) { store.prepare(namespace, done) }
    public func get(_ key: String) -> Value? { isRevoked ? nil : store.get(namespace, key) }
    public func keys(prefix: String) -> [String] { store.keys(namespace, prefix: prefix) }
    public func usage() -> LoomStoreUsage { store.usage(namespace) }
    public func apply(_ ops: [LoomStoreOp], failed: @escaping (LoomStoreError, String?) -> Void) { store.apply(namespace, ops, generation: generation, failed: failed) }
    public func flush(_ done: @escaping (Bool) -> Void) {
        guard !isRevoked else { return done(false) }
        store.flushNow { [weak self] in
            done(self.map { !$0.isRevoked } ?? false)
        }
    }
    public func observe(_ key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation { store.observe(namespace, key: key, handler) }
}

extension Data {
    init?(hex: String) {
        guard hex.utf8.count % 2 == 0 else { return nil }
        var out = Data(capacity: hex.utf8.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        self = out
    }
}
