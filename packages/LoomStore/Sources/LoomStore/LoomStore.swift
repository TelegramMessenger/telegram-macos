import ContentDigest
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

public struct LoomStoreReview: Equatable {
    private static let maximumConfirmDelaySeconds = 10
    public let title: String?
    public let action: String?
    public let preview: String?
    public let confirmDelaySeconds: Int?

    public init(title: String? = nil, action: String? = nil, preview: String? = nil, confirmDelaySeconds: Int? = nil) {
        self.title = title
        self.action = action
        self.preview = preview
        self.confirmDelaySeconds = confirmDelaySeconds
    }

    public init?(value: Value) {
        guard case let .record(fields) = value else { return nil }

        func text(_ key: String, limit: Int) -> String? {
            guard case let .string(value)? = fields[key], !value.isEmpty, value.utf8.count <= limit else { return nil }
            return value
        }

        let title = text("title", limit: 120)
        let action = text("action", limit: 80)
        let preview = text("preview", limit: 4_000)
        let confirmDelaySeconds = fields["confirmDelaySeconds"].flatMap { value -> Int? in
            guard case let .int(seconds) = value, (1...Self.maximumConfirmDelaySeconds).contains(seconds) else { return nil }
            return seconds
        }
        guard title != nil || action != nil || preview != nil || confirmDelaySeconds != nil else { return nil }
        self.init(title: title, action: action, preview: preview, confirmDelaySeconds: confirmDelaySeconds)
    }
}

public protocol LoomStoreSpace: AnyObject {
    var isReady: Bool { get }
    func prepare(_ done: @escaping () -> Void)
    func get(_ key: String) -> Value?
    func keys(prefix: String) -> [String]
    func usage() -> LoomStoreUsage
    func apply(_ ops: [LoomStoreOp], failed: @escaping (LoomStoreError, String?) -> Void)
    func apply(_ ops: [LoomStoreOp], review: LoomStoreReview?, failed: @escaping (LoomStoreError, String?) -> Void)
    func flush(_ done: @escaping (Bool) -> Void)
    func observe(_ key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation
}

public extension LoomStoreSpace {
    func apply(_ ops: [LoomStoreOp], review: LoomStoreReview?, failed: @escaping (LoomStoreError, String?) -> Void) {
        apply(ops, failed: failed)
    }
}

public final class LoomStore {
    typealias Entry = (value: Value, data: Data)

    typealias LoadedEntries = (entries: [String: Entry], bytes: Int)

    fileprivate typealias Overlay = [String: Entry?]

    fileprivate struct Space {
        var entries: [String: Entry] = [:]
        var bytes = 0

        func keys(prefix: String) -> [String] {
            if prefix.isEmpty { return entries.keys.sorted() }
            return entries.keys.filter { $0.hasPrefix(prefix) }.sorted()
        }

        mutating func apply(_ overlay: Overlay, cleared: Bool, bytes: Int) {
            if cleared { entries = [:] }
            for (key, entry) in overlay { entries[key] = entry }
            self.bytes = bytes
        }
    }

    private struct Pending {
        let ops: [LoomStoreOp]
        let generation: Int
        let failed: (LoomStoreError, String?) -> Void
    }

    private struct Observer {
        let key: String?
        let generation: Int?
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
    private var applying = 0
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
        let (waiting, preload): ([() -> Void], [LoomStoreRow]) = locked {
            for (id, row) in decoded where rows[id] == nil && !removed.contains(id) { rows[id] = row }
            registryLoaded = true
            registryLoading = false
            let w = registryWaiters
            registryWaiters = []
            var budget = configuration.preloadBytes
            var selected: [LoomStoreRow] = []
            for row in rows.values.sorted(by: { $0.bytes < $1.bytes }) where spaces[row.id] == nil {
                guard row.bytes <= budget else { break }
                budget -= row.bytes
                selected.append(row)
            }
            return (w, selected)
        }
        waiting.forEach { $0() }
        let batchSize = 16
        for start in stride(from: 0, to: preload.count, by: batchSize) {
            var batch = preload[start..<min(start + batchSize, preload.count)].map {
                LoomStoreNamespace(kind: $0.kind, label: $0.label, id: $0.id)
            }
            locked {
                batch.removeAll { spaces[$0.id] != nil || waiters[$0.id] != nil || generations[$0.id] != nil }
                for namespace in batch { waiters[namespace.id] = [] }
            }
            guard !batch.isEmpty else { continue }
            backend.load(batch.map(\.id)) { [weak self, batch] blobs in
                guard let self else { return }
                for namespace in batch {
                    self.decode(blobs[namespace.id], for: namespace, generation: 0)
                }
            }
        }
    }

    private func ensureRegistryLoaded(waiter: (() -> Void)? = nil) -> Bool {
        let state: (ready: Bool, start: Bool) = locked {
            if registryLoaded { return (true, false) }
            if let waiter { registryWaiters.append(waiter) }
            let start = !registryLoading
            registryLoading = true
            return (false, start)
        }
        if state.start { loadRegistry() }
        return state.ready
    }

    public func whenRegistryLoaded(_ done: @escaping () -> Void) {
        if ensureRegistryLoaded(waiter: done) { done() }
    }

    static func encodeRegistry(_ rows: [LoomStoreRow]) -> Data {
        var ordered = rows.map { (id: SHA256Digest.hexadecimal(Array($0.id)), row: $0) }
        ordered.sort { $0.id < $1.id }
        var writer = LoomStoreCodec.Writer(limit: Int.max)
        guard writer.beginList(ordered.count, depth: 0) else { return Data() }
        for (id, row) in ordered {
            guard writer.beginList(6, depth: 1),
                  writer.value(.string(id), depth: 2),
                  writer.value(.string(row.kind.rawValue), depth: 2),
                  writer.value(.string(row.label), depth: 2),
                  writer.value(.int(row.bytes), depth: 2),
                  writer.value(.int(row.keys), depth: 2),
                  writer.value(.int(row.updated), depth: 2) else { return Data() }
        }
        return writer.out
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
        if generation != 0 {
            didLoad(namespace, loaded: nil, byteCount: nil, generation: generation)
            return
        }
        backend.load([id]) { [weak self] blobs in
            self?.decode(blobs[id], for: namespace, generation: generation)
        }
    }

    private func decode(_ blob: Data?, for namespace: LoomStoreNamespace, generation: Int) {
        let limits = self.configuration.limits(for: namespace.kind)
        guard let blob, let assetClient = self.assetClient else {
            let loaded = blob.flatMap { LoomStoreCodec.decodeBlob($0, limits: limits) }.map { entries in
                (entries, entries.reduce(0) { $0 + $1.key.utf8.count + $1.value.1.count })
            }
            self.didLoad(namespace, loaded: loaded, byteCount: blob?.count, generation: generation)
            return
        }
        self.persistenceQueue.async {
            do {
                let value = try assetClient.value(blob, operation: .storeBlob)
                let loaded = Self.canonicalEntries(value, limits: limits)
                self.didLoad(namespace, loaded: loaded, byteCount: blob.count, generation: generation)
            } catch LoomAssetClient.Failure.malformed {
                self.didLoad(namespace, loaded: nil, byteCount: blob.count, generation: generation)
            } catch {
                self.didFailLoad(namespace, generation: generation)
            }
        }
    }

    static func canonicalEntries(_ value: LoomAssetValue, limits: LoomStoreLimits) -> LoadedEntries? {
        guard case let .record(record) = value, record.count <= limits.maxKeys else { return nil }
        var entries = [String: Entry](minimumCapacity: record.count)
        var remaining = limits.maxBytes
        for (key, entry) in record {
            let keyBytes = key.utf8.count
            guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes), keyBytes <= remaining else { return nil }
            let value = entry.loomValue
            guard let data = LoomStoreCodec.encode(value, limit: remaining - keyBytes) else { return nil }
            entries[key] = (value, data)
            remaining -= keyBytes + data.count
        }
        return (entries, limits.maxBytes - remaining)
    }

    private func didFailLoad(_ namespace: LoomStoreNamespace, generation: Int) {
        let (callbacks, queued): ([() -> Void], [Pending]) = locked {
            let id = namespace.id
            guard (generations[id] ?? 0) == generation else { return ([], []) }
            return (waiters.removeValue(forKey: id) ?? [], pending.removeValue(forKey: id) ?? [])
        }
        for batch in queued { batch.failed(.unavailable, nil) }
        flushIfAwaited()
        callbacks.forEach { $0() }
    }

    private func didLoad(_ namespace: LoomStoreNamespace, loaded: LoadedEntries?, byteCount: Int?, generation: Int) {
        let id = namespace.id
        var space = Space()
        if let loaded {
            space.entries = loaded.entries
            space.bytes = loaded.bytes
        } else if let byteCount {
            NSLog("LoomStore: namespace %@ is unreadable (%d bytes); it loads empty", namespace.description, byteCount)
        }
        let work: ([() -> Void], [Pending])? = locked {
            guard (generations[id] ?? 0) == generation else { return nil }
            if spaces[id] == nil { spaces[id] = space }
            if var row = rows[id], row.bytes != space.bytes || row.keys != space.entries.count {
                row.bytes = space.bytes
                row.keys = space.entries.count
                rows[id] = row
            }
            let c = waiters.removeValue(forKey: id) ?? []
            let p = pending.removeValue(forKey: id) ?? []
            applying += 1
            return (c, p)
        }
        guard let (callbacks, queued) = work else { return }
        for batch in queued {
            submit(namespace, batch.ops, generation: batch.generation, admitted: true, failed: batch.failed)
        }
        locked { applying -= 1 }
        flushIfAwaited()
        callbacks.forEach { $0() }
        notify(id, keys: nil)
    }

    // MARK: Reading

    public func get(_ namespace: LoomStoreNamespace, _ key: String) -> Value? {
        locked { spaces[namespace.id]?.entries[key]?.value }
    }

    fileprivate func space(_ namespace: LoomStoreNamespace, generation: Int) -> Space? {
        locked {
            guard (generations[namespace.id] ?? 0) == generation else { return nil }
            return spaces[namespace.id]
        }
    }

    public func keys(_ namespace: LoomStoreNamespace, prefix: String = "") -> [String] {
        locked { spaces[namespace.id] }?.keys(prefix: prefix) ?? []
    }

    public func usage(_ namespace: LoomStoreNamespace) -> LoomStoreUsage {
        usage(namespace, generation: nil)
    }

    fileprivate func usage(_ namespace: LoomStoreNamespace, generation: Int?) -> LoomStoreUsage {
        let limits = configuration.limits(for: namespace.kind)
        return locked {
            if let generation, generation != (generations[namespace.id] ?? 0) {
                return LoomStoreUsage(bytes: 0, keys: 0, maxBytes: limits.maxBytes, maxKeys: limits.maxKeys)
            }
            let space = spaces[namespace.id]
            return LoomStoreUsage(bytes: space?.bytes ?? rows[namespace.id]?.bytes ?? 0, keys: space?.entries.count ?? rows[namespace.id]?.keys ?? 0, maxBytes: limits.maxBytes, maxKeys: limits.maxKeys)
        }
    }

    // MARK: Writing

    private func registryReadyForWrites() -> Bool {
        assetClient == nil || ensureRegistryLoaded()
    }

    @discardableResult
    public func apply(_ namespace: LoomStoreNamespace, _ ops: [LoomStoreOp], generation: Int? = nil, failed: @escaping (LoomStoreError, String?) -> Void = { _, _ in }) -> LoomStoreError? {
        submit(namespace, ops, generation: generation, admitted: false, failed: failed)
    }

    @discardableResult
    private func submit(_ namespace: LoomStoreNamespace, _ ops: [LoomStoreOp], generation: Int?, admitted: Bool, failed: @escaping (LoomStoreError, String?) -> Void) -> LoomStoreError? {
        guard registryReadyForWrites() else { return fail(.unavailable, nil, failed) }
        let limits = configuration.limits(for: namespace.kind)
        var overlay: Overlay = [:]
        var cleared = false
        for op in ops {
            switch op {
            case let .set(key, value):
                guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return fail(.key, key, failed) }
                var writer = LoomStoreCodec.Writer(limit: limits.maxBytes)
                guard writer.value(value, depth: 0) else { return fail(writer.error, key, failed) }
                overlay[key] = .some((writer.canonicalValue(value) ?? value, writer.out))
            case let .remove(key):
                guard LoomStoreKey.isValid(key, maxBytes: limits.maxKeyBytes) else { return fail(.key, key, failed) }
                overlay[key] = .some(nil)
            case .clear:
                cleared = true
                overlay = [:]
            }
        }
        let id = namespace.id
        enum Outcome { case done(Overlay.Keys?), unchanged, wait, error(LoomStoreError, String?) }
        let outcome: Outcome = locked {
            if let generation, generation != (generations[id] ?? 0) { return .error(.unavailable, nil) }
            if !admitted {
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
            }
            guard let space = spaces[id] else {
                guard (pending[id]?.count ?? 0) < configuration.maxPendingBatches else { return .error(.rate, nil) }
                pending[id, default: []].append(Pending(ops: ops, generation: generations[id] ?? 0, failed: failed))
                return .wait
            }
            var bytes = cleared ? 0 : space.bytes
            var count = cleared ? 0 : space.entries.count
            for (key, entry) in overlay {
                if let entry {
                    if !cleared, let old = space.entries[key] {
                        bytes += entry.data.count - old.data.count
                    } else {
                        bytes += key.utf8.count + entry.data.count
                        count += 1
                    }
                } else if !cleared, let index = space.entries.index(forKey: key) {
                    let stored = space.entries[index]
                    bytes -= stored.key.utf8.count + stored.value.data.count
                    count -= 1
                }
            }
            if bytes > limits.maxBytes { return .error(.quota, overlay.keys.sorted().first) }
            if count > limits.maxKeys { return .error(.keys, overlay.keys.sorted().first) }
            let isNew = rows[id] == nil
            if isNew, bytes > 0, rows.count >= configuration.accountMaxNamespaces { return .error(.account, nil) }
            let growing = bytes > space.bytes
            let addingUntrusted = namespace.isUntrusted && isNew && bytes > 0
            if growing || addingUntrusted {
                var total = bytes
                var untrustedBytes = bytes
                var untrustedCount = 0
                for row in rows.values where row.id != id {
                    total += row.bytes
                    if namespace.isUntrusted && (row.kind == .widget || row.kind == .document) {
                        untrustedCount += 1
                        untrustedBytes += row.bytes
                    }
                }
                if growing, total > configuration.accountMaxBytes { return .error(.account, nil) }
                if addingUntrusted, untrustedCount >= configuration.untrustedMaxNamespaces { return .error(.account, nil) }
                if growing, namespace.isUntrusted, untrustedBytes > configuration.untrustedMaxBytes { return .error(.account, nil) }
            }
            spaces[id]?.apply(overlay, cleared: cleared, bytes: bytes)
            if isNew && count == 0 { return .unchanged }
            rows[id] = LoomStoreRow(id: id, kind: namespace.kind, label: namespace.label, bytes: bytes, keys: count, updated: Int(Date().timeIntervalSince1970))
            removed.remove(id)
            dirty.insert(id)
            return .done(cleared ? nil : overlay.keys)
        }
        switch outcome {
        case .wait:
            prepare(namespace)
            return nil
        case let .error(error, key):
            return fail(error, key, failed)
        case .unchanged:
            return nil
        case let .done(changed):
            scheduleFlush(namespace.isUntrusted ? configuration.untrustedFlushDelay : configuration.flushDelay)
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
        var discarded: [[Pending]] = []
        var callbacks: [() -> Void] = []
        let lastToken = locked {
            for id in ids {
                spaces[id] = nil
                rows[id] = nil
                if let waiting = waiters.removeValue(forKey: id) {
                    callbacks.append(contentsOf: waiting)
                }
                if let batches = pending.removeValue(forKey: id) {
                    discarded.append(batches)
                }
                buckets[id] = nil
                dirty.remove(id)
                removed.insert(id)
                generations[id, default: 0] += 1
            }
            return nextToken
        }
        discarded.removeAll()
        callbacks.forEach { $0() }
        for id in ids { notify(id, keys: nil, through: lastToken) }
        scheduleFlush(configuration.flushDelay)
        flushIfAwaited()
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

    private func flushIfAwaited() {
        if locked({ !commitWaiters.isEmpty }) { flush() }
    }

    static func encodeEntries(_ entries: [String: Entry], bytes: Int) -> Data {
        var encoded = entries.map { ($0.key, $0.value.data) }
        encoded.sort { $0.0 < $1.0 }
        return LoomStoreCodec.encodeBlob(encoded, capacity: bytes + encoded.count + LoomStoreCodec.blobMagic.count + 1)
    }

    private func commit() {
        let work: (writes: [(Data, Space)], deletes: Set<Data>, rows: [LoomStoreRow])? = locked {
            flushScheduled = false
            guard !committing, !dirty.isEmpty || !removed.isEmpty else { return nil }
            committing = true
            var writes: [(Data, Space)] = []
            writes.reserveCapacity(dirty.count)
            for id in dirty {
                guard let space = spaces[id] else { continue }
                writes.append((id, space))
            }
            let deletes = removed
            dirty = []
            removed = []
            return (writes, deletes, Array(rows.values))
        }
        guard let work else {
            let waiting: [() -> Void] = locked {
                if committing || applying > 0 || !pending.isEmpty { return [] }
                let w = commitWaiters
                commitWaiters = []
                return w
            }
            waiting.forEach { $0() }
            return
        }
        var blobs = [Data: Data?](minimumCapacity: work.writes.count + work.deletes.count)
        for id in work.deletes { blobs[id] = .some(nil) }
        for (id, space) in work.writes {
            blobs[id] = space.entries.isEmpty ? .some(nil) : .some(Self.encodeEntries(space.entries, bytes: space.bytes))
        }
        backend.commit(blobs, registry: Self.encodeRegistry(work.rows)) { [weak self] in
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

    var observedNamespaceCount: Int { locked { observers.count } }

    public func observe(_ namespace: LoomStoreNamespace, key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation {
        observe(namespace, key: key, generation: nil, handler)
    }

    fileprivate func observe(_ namespace: LoomStoreNamespace, key: String?, generation: Int?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation {
        let id = namespace.id
        let token: Int? = locked {
            if let generation, generation != (generations[id] ?? 0) { return nil }
            nextToken += 1
            observers[id, default: [:]][nextToken] = Observer(key: key, generation: generation, handler: handler)
            return nextToken
        }
        guard let token else { return LoomStoreObservation {} }
        return LoomStoreObservation { [weak self] in
            guard let self else { return }
            let removed = self.locked { self.removeObserver(id, token) }
            withExtendedLifetime(removed) {}
        }
    }

    private func removeObserver(_ id: Data, _ token: Int) -> Observer? {
        guard let index = observers.index(forKey: id) else { return nil }
        let observer = observers.values[index].removeValue(forKey: token)
        if observers.values[index].isEmpty { observers.remove(at: index) }
        return observer
    }

    private func notify(_ id: Data, keys: Overlay.Keys?, through lastToken: Int = .max) {
        let tokens: [Int] = locked {
            guard let list = observers[id] else { return [] }
            var tokens: [Int] = []
            for (token, observer) in list {
                guard token <= lastToken else { continue }
                if let keys, let key = observer.key, !keys.contains(key) { continue }
                if tokens.isEmpty { tokens.reserveCapacity(min(64, list.count)) }
                tokens.append(token)
            }
            return tokens
        }
        guard !tokens.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for token in tokens {
                let observer: Observer? = self.locked {
                    guard let observer = self.observers[id]?[token] else { return nil }
                    if let generation = observer.generation, generation != (self.generations[id] ?? 0) {
                        return self.removeObserver(id, token)
                    }
                    return observer
                }
                if let observer { observer.handler(observer.key) }
            }
        }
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

    private var space: LoomStore.Space? { store.space(namespace, generation: generation) }

    public var isReady: Bool { space != nil }
    public func prepare(_ done: @escaping () -> Void) {
        guard !isRevoked else { return done() }
        store.prepare(namespace, done)
    }
    public func get(_ key: String) -> Value? { space?.entries[key]?.value }
    public func keys(prefix: String) -> [String] { space?.keys(prefix: prefix) ?? [] }
    public func usage() -> LoomStoreUsage { store.usage(namespace, generation: generation) }

    func snapshot() -> (usage: LoomStoreUsage, entries: [(String, Value)])? {
        guard let space else { return nil }
        let limits = store.configuration.limits(for: namespace.kind)
        let usage = LoomStoreUsage(bytes: space.bytes, keys: space.entries.count, maxBytes: limits.maxBytes, maxKeys: limits.maxKeys)
        let entries = space.entries.map { ($0.key, $0.value.value) }.sorted { $0.0 < $1.0 }
        return (usage, entries)
    }

    public func apply(_ ops: [LoomStoreOp], failed: @escaping (LoomStoreError, String?) -> Void) { store.apply(namespace, ops, generation: generation, failed: failed) }
    public func flush(_ done: @escaping (Bool) -> Void) {
        guard !isRevoked else { return done(false) }
        store.flushNow { [weak self] in
            done(self.map { !$0.isRevoked } ?? false)
        }
    }
    public func observe(_ key: String?, _ handler: @escaping (String?) -> Void) -> LoomStoreObservation {
        store.observe(namespace, key: key, generation: generation, handler)
    }
}

extension Data {
    init?(hex: String) {
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 65...70: return byte - 55
            case 97...102: return byte - 87
            default: return nil
            }
        }
        guard hex.utf8.count % 2 == 0 else { return nil }
        var bytes = hex.utf8.makeIterator()
        var out: [UInt8] = []
        out.reserveCapacity(hex.utf8.count / 2)
        while let first = bytes.next() {
            guard let second = bytes.next(), let high = digit(first), let low = digit(second) else { return nil }
            out.append(high << 4 | low)
        }
        self = Data(out)
    }
}
