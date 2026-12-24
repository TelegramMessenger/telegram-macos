import Foundation
#if canImport(CoreGraphics)
import ImageDecodeTransportNative
#endif
import PlatformServices

public enum ImageDecodeOutcome {
    case success(ImageDecodeResult)
    case terminalFailure
    case unavailable
    case busy

    public var result: ImageDecodeResult? {
        if case let .success(result) = self { return result }
        return nil
    }
}

final class ImageDecodeSessionState {
    private static let maximumPoisoned = 4096
    private let lock = NSLock()
    private var poisoned: Set<UInt64> = []
    private var poisonCapacityReached = false
    private var endedSources: [UInt64] = []

    static func key(_ data: Data) -> UInt64 {
        var hasher = Hasher()
        ImageDecodeWords.combine(data, into: &hasher)
        return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    func contains(_ data: Data) -> Bool {
        lock.withLock { !poisoned.isEmpty || poisonCapacityReached } && contains(key: Self.key(data))
    }

    func contains(key: UInt64) -> Bool { lock.withLock { poisonCapacityReached || poisoned.contains(key) } }

    func attribute(key: UInt64) {
        lock.withLock {
            if poisoned.count < Self.maximumPoisoned { poisoned.insert(key) } else { poisonCapacityReached = true }
        }
    }

    func endSources(of client: UInt64) {
        lock.withLock { endedSources = endedSources.suffix(ImageDecodeRequest.maximumEndedSessions * 4 - 1) + [client] }
    }

    func takeEndedSources() -> [UInt64] {
        lock.withLock {
            let ended = Array(endedSources.prefix(ImageDecodeRequest.maximumEndedSessions))
            endedSources.removeFirst(ended.count)
            return ended
        }
    }
}

public final class ImageDecodeClient {
    public static var cacheCostLimit = 64 * 1024 * 1024
    struct OptionsKey: Hashable {
        private var options: ImageDecodeOptions
        private let formatsRestricted: Bool

        init(_ options: ImageDecodeOptions, formatsRestricted: Bool = ImageDecodeImageIOPolicy.formatsRestricted) {
            self.options = options
            self.options.sourceIdentity = nil
            self.formatsRestricted = formatsRestricted
        }
    }

    struct CacheKey: Hashable {
        let data: Data?
        let identity: String?
        let count: Int
        let options: OptionsKey
        let dataHash: Int

        init(data: Data, options: OptionsKey, identity: String? = nil) {
            self.identity = identity
            self.count = data.count
            self.options = options
            if let identity {
                self.data = nil
                var hasher = Hasher()
                hasher.combine(identity)
                hasher.combine(data.count)
                self.dataHash = hasher.finalize()
            } else {
                self.data = data
                self.dataHash = Self.sampledHash(data)
            }
        }

        init(data: Data, options: ImageDecodeOptions, identity: String? = nil, formatsRestricted: Bool = ImageDecodeImageIOPolicy.formatsRestricted) {
            self.init(data: data, options: OptionsKey(options, formatsRestricted: formatsRestricted), identity: identity)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(dataHash)
            hasher.combine(options)
        }

        static func sampledHash(_ data: Data) -> Int {
            var hasher = Hasher()
            hasher.combine(data.count)
            let window = 64
            if data.count <= window * 4 {
                hasher.combine(Array(data))
            } else {
                for index in 0 ..< 8 {
                    let start = data.startIndex + (data.count - window) * index / 7
                    hasher.combine(data[start ..< start + window])
                }
            }
            return hasher.finalize()
        }

        static func == (lhs: CacheKey, rhs: CacheKey) -> Bool {
            guard lhs.dataHash == rhs.dataHash, lhs.count == rhs.count, lhs.identity == rhs.identity, lhs.options == rhs.options else { return false }
            if lhs.identity != nil { return true }
            return lhs.data == rhs.data
        }
    }

    struct IdentityKey: Hashable {
        let address: UInt
        let count: Int
        let digest: Int
        let options: OptionsKey

        init(data: Data, options: OptionsKey) {
            self.address = Self.storage(of: data)
            self.count = data.count
            self.digest = IdentityKey.digest(data)
            self.options = options
        }

        init(data: Data, options: ImageDecodeOptions, formatsRestricted: Bool = ImageDecodeImageIOPolicy.formatsRestricted) {
            self.init(data: data, options: OptionsKey(options, formatsRestricted: formatsRestricted))
        }

        private static func storage(of data: Data) -> UInt {
            #if canImport(CoreGraphics)
            return ImageDecodeDataStorageIdentity(data)
            #else
            return UInt(truncatingIfNeeded: ImageDecodeSessionState.key(data))
            #endif
        }

        private static let seed: (UInt64, UInt64) = {
            var first = Hasher()
            first.combine(0x51)
            var second = Hasher()
            second.combine(0xA7)
            return (UInt64(bitPattern: Int64(first.finalize())) | 1, UInt64(bitPattern: Int64(second.finalize())) | 1)
        }()

        private static func fold(_ data: NSData, _ range: Range<Int>, _ words: inout [UInt64], _ state: inout (UInt64, UInt64, UInt64, UInt64)) {
            let blocks = range.count / 32
            if words.count < blocks * 4 { words = [UInt64](repeating: 0, count: blocks * 4) }
            if blocks > 0 { data.getBytes(&words, range: NSRange(location: range.lowerBound, length: blocks * 32)) }
            for block in 0 ..< blocks {
                let index = block * 4
                state.0 = (state.0 ^ words[index]) &* 0x9E3779B97F4A7C15
                state.1 = (state.1 ^ words[index + 1]) &* 0xC2B2AE3D27D4EB4F
                state.2 = (state.2 ^ words[index + 2]) &* 0x165667B19E3779F9
                state.3 = (state.3 ^ words[index + 3]) &* 0x27D4EB2F165667C5
                state.0 = (state.0 << 31) | (state.0 >> 33)
                state.1 = (state.1 << 29) | (state.1 >> 35)
                state.2 = (state.2 << 27) | (state.2 >> 37)
                state.3 = (state.3 << 33) | (state.3 >> 31)
            }
            var tail = [UInt8](repeating: 0, count: range.count - blocks * 32)
            if !tail.isEmpty { data.getBytes(&tail, range: NSRange(location: range.lowerBound + blocks * 32, length: tail.count)) }
            var value: UInt64 = 0
            for byte in tail { value = (value << 8) | UInt64(byte) }
            state.0 = (state.0 ^ value) &* 0x9E3779B97F4A7C15
        }

        static func digest(_ data: Data) -> Int {
            let edge = 4096
            let window = 64
            let windows = 32
            var hasher = Hasher()
            hasher.combine(data.count)
            guard data.count > edge * 2 + window * windows else {
                ImageDecodeWords.combine(data, into: &hasher)
                return hasher.finalize()
            }
            let bytes = data as NSData
            var words = [UInt64](repeating: 0, count: edge / 8)
            var state = (seed.0, seed.1, seed.0 ^ 0x9E3779B97F4A7C15, seed.1 ^ 0xC2B2AE3D27D4EB4F)
            fold(bytes, 0 ..< edge, &words, &state)
            fold(bytes, data.count - edge ..< data.count, &words, &state)
            let span = data.count - edge * 2 - window
            for index in 0 ..< windows {
                let start = edge + span * index / (windows - 1)
                fold(bytes, start ..< start + window, &words, &state)
            }
            hasher.combine(state.0)
            hasher.combine(state.1)
            hasher.combine(state.2)
            hasher.combine(state.3)
            return hasher.finalize()
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(address)
            hasher.combine(count)
            hasher.combine(digest)
            hasher.combine(options)
        }
    }

    private struct CachedResult {
        let result: ImageDecodeResult
        let payloadKey: UInt64
    }

    private final class IdentityIndex {
        private let lock = NSLock()
        private var keys: [IdentityKey: CacheKey] = [:]
        private var identities: [CacheKey: IdentityKey] = [:]

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return keys.count
        }

        func cacheKey(for key: IdentityKey) -> CacheKey? {
            if Thread.isMainThread {
                guard lock.try() else { return nil }
            } else {
                lock.lock()
            }
            defer { lock.unlock() }
            return keys[key]
        }

        func insert(_ key: IdentityKey, for cacheKey: CacheKey) {
            lock.lock()
            defer { lock.unlock() }
            if let previous = identities.removeValue(forKey: cacheKey), keys[previous] == cacheKey {
                keys.removeValue(forKey: previous)
            }
            if let replaced = keys.updateValue(cacheKey, forKey: key), replaced != cacheKey, identities[replaced] == key {
                identities.removeValue(forKey: replaced)
            }
            identities[cacheKey] = key
        }

        func remove(_ cacheKey: CacheKey) {
            lock.lock()
            defer { lock.unlock() }
            if let key = identities.removeValue(forKey: cacheKey), keys[key] == cacheKey {
                keys.removeValue(forKey: key)
            }
        }
    }

    private static let sharedLock = NSLock()
    private static var storedShared = ImageDecodeClient()
    public static var shared: ImageDecodeClient {
        sharedLock.lock()
        defer { sharedLock.unlock() }
        return storedShared
    }

    private static let logLock = NSLock()
    private static var storedDefaultLog: ((String) -> Void)?
    public static var defaultLog: ((String) -> Void)? {
        get { logLock.lock(); defer { logLock.unlock() }; return storedDefaultLog }
        set { logLock.lock(); storedDefaultLog = newValue; logLock.unlock() }
    }

    public static func install(_ client: ImageDecodeClient) {
        sharedLock.lock()
        storedShared = client
        sharedLock.unlock()
    }

    private final class Request {
        let data: Data
        let options: ImageDecodeOptions
        var waiters: [(id: UUID, completion: (ImageDecodeOutcome) -> Void)]
        let coalescingKey: CacheKey?
        let key: UInt64
        let admission: ImageDecodeAdmission.Ticket
        let retryWhenBusy: Bool
        let retryWhenUnavailable: Bool
        var attempt: UInt64 = 0
        var losses = 0
        var handle: IsolatedRequestHandle?
        var isSent = false
        var sentOptionsKey: OptionsKey?
        var sentDeadline: TimeInterval?
        var busyCount = 0
        var retryAfter: TimeInterval = 0
        var deadline: TimeInterval?

        init(id: UUID, data: Data, options: ImageDecodeOptions, admission: ImageDecodeAdmission.Ticket, retryWhenBusy: Bool, retryWhenUnavailable: Bool, payloadKey: UInt64, coalescingKey: CacheKey?, completion: @escaping (ImageDecodeOutcome) -> Void) {
            self.data = data
            self.options = options
            self.waiters = [(id, completion)]
            self.coalescingKey = coalescingKey
            self.admission = admission
            self.retryWhenBusy = retryWhenBusy
            self.retryWhenUnavailable = retryWhenUnavailable
            self.key = payloadKey
        }
    }

    private struct AdmissionWaiter {
        let id: UUID
        let data: Data
        let options: ImageDecodeOptions
        let cost: Int
        let retryWhenBusy: Bool
        var retryWhenUnavailable = false
        var deadline: TimeInterval? = nil
        let payloadKey: UInt64?
        let completion: (ImageDecodeOutcome) -> Void
    }

    public static let synchronousQueue = DispatchQueue(label: "org.telegram.ImageDecode.synchronous", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)
    public static let stickerRepresentationQueue = DispatchQueue(label: "org.telegram.ImageDecode.stickerRepresentation", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)
    private static let completionQueue = DispatchQueue(label: "org.telegram.ImageDecode.completion", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)

    private let queue = DispatchQueue(label: "org.telegram.ImageDecode.client", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)
    private let service: () -> IsolatedService
    private let sourceSession = UInt64.random(in: 1 ... .max)
    private var usesSourceSession = false
    private let cachesResults: Bool
    private let cache: ImageDecodeCache<CacheKey, CachedResult>
    private let identityIndex: IdentityIndex
    private let admission = ImageDecodeAdmission(maximumCount: ImageDecodeLimits.maximumQueued, maximumBytes: ImageDecodeLimits.maximumPendingBytes)
    private var requests: [UUID: Request] = [:]
    private var requestOrder: [UUID] = []
    private var coalesced: [CacheKey: UUID] = [:]
    private var waiterRequests: [UUID: UUID] = [:]
    private var timeoutWorkItems: [UUID: DispatchWorkItem] = [:]
    private var admissionWaiters: [AdmissionWaiter] = []
    static let maximumAdmissionWaiters = ImageDecodeLimits.maximumQueued * 4
    private var inFlight = 0
    private var pumpScheduled = false
    private(set) var session = ImageDecodeSessionState()
    private var visibleConsumers: Set<UUID> = []
    private var visibleLease: IsolatedLease?
    var synchronousTimeout: TimeInterval = 30
    var payloadKeyForData: (Data) -> UInt64 = ImageDecodeSessionState.key
    private var instanceLog: ((String) -> Void)?
    public var log: ((String) -> Void)? {
        get { instanceLog ?? Self.defaultLog }
        set { instanceLog = newValue }
    }

    public convenience init(cachesResults: Bool = true, service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.imageDecode) }) {
        self.init(cachesResults: cachesResults, cacheClock: { ProcessInfo.processInfo.systemUptime }, service: service)
    }

    init(cachesResults: Bool, cacheClock: @escaping () -> TimeInterval, service: @escaping () -> IsolatedService) {
        self.service = service
        self.cachesResults = cachesResults
        let identityIndex = IdentityIndex()
        self.identityIndex = identityIndex
        self.cache = ImageDecodeCache(maximumCost: ImageDecodeClient.cacheCostLimit, maximumCount: 128, maximumAge: 120, hitLifetime: ImageDecodeClient.cacheHitLifetime, clock: cacheClock, onRemove: { identityIndex.remove($0) })
        admission.onRelease = { [weak self] in
            self?.queue.async { [weak self] in self?.admitWaiters() }
        }
    }

    deinit {
        if usesSourceSession { session.endSources(of: sourceSession) }
        for item in timeoutWorkItems.values { item.cancel() }
        timeoutWorkItems.removeAll()
        for request in requests.values {
            request.handle?.cancelIfWaiting()
            for waiter in request.waiters { waiter.completion(.unavailable) }
        }
        for waiter in admissionWaiters {
            waiter.completion(.unavailable)
        }
    }

    public func prewarm() {
        queue.async { [weak self] in self?.warmUp() }
    }

    private func warmUp(timeout: TimeInterval = ImageDecodeLimits.timeout, completion: @escaping (IsolatedServiceError?) -> Void = { _ in }) {
        service().submit(ImageDecodeOperation.warmUp.id, payload: Data(), timeout: timeout, priority: .user) { result in
            if case let .failure(error) = result { completion(error) } else { completion(nil) }
        }
    }

    public func acquireVisibleConsumer() -> ImageDecodeConsumer {
        let id = UUID()
        queue.async { [weak self] in
            self?.visibleConsumers.insert(id)
            self?.updateVisibility()
        }
        return ImageDecodeConsumer { [weak self] in
            self?.queue.async { [weak self] in
                self?.visibleConsumers.remove(id)
                self?.updateVisibility()
            }
        }
    }

    private func updateVisibility() {
        guard !visibleConsumers.isEmpty else {
            visibleLease = nil
            return
        }
        guard visibleLease == nil else { return }
        visibleLease = service().lease { [weak self] in
            self?.queue.async { [weak self] in
                self?.visibleLease = nil
                self?.updateVisibility()
            }
        }
        warmUp()
    }

    public func uncached() -> ImageDecodeClient {
        let client = ImageDecodeClient(cachesResults: false, service: service)
        client.instanceLog = instanceLog
        client.session = session
        return client
    }

    public func decodeBatch(_ values: [(Data, ImageDecodeOptions)], completion: @escaping ([ImageDecodeResult?]) -> Void) {
        let lock = NSLock()
        var results = Array<ImageDecodeResult?>(repeating: nil, count: values.count)
        decodeBatch(values, onResult: { index, result in
            lock.lock()
            results[index] = result
            lock.unlock()
        }, completion: {
            lock.lock()
            let completed = results
            lock.unlock()
            completion(completed)
        })
    }

    public func decodeBatch(_ values: [(Data, ImageDecodeOptions)], onResult: @escaping (Int, ImageDecodeResult?) -> Void, completion: @escaping () -> Void) {
        decodeBatch(values, waitForCapacity: true, onResult: onResult, completion: completion)
    }

    @discardableResult
    private func decodeBatch(_ values: [(Data, ImageDecodeOptions)], waitForCapacity: Bool, onResult: @escaping (Int, ImageDecodeResult?) -> Void, completion: @escaping () -> Void) -> () -> Void {
        let group = DispatchGroup()
        let ids = values.map { _ in UUID() }
        var pending: [(cost: Int, index: Int, data: Data, options: ImageDecodeOptions, ticket: ImageDecodeAdmission.Ticket?, receive: (ImageDecodeOutcome) -> Void)] = []
        for (index, value) in values.enumerated() {
            group.enter()
            let receive: (ImageDecodeOutcome) -> Void = { outcome in
                Self.completionQueue.async {
                    onResult(index, outcome.result)
                    group.leave()
                }
            }
            guard let cost = Self.requestCost(data: value.0, options: value.1) else { receive(.unavailable); continue }
            if let hit = cached(value.0, options: value.1) { receive(.success(hit)); continue }
            let ticket = admission.reserve(cost: cost)
            guard ticket != nil || waitForCapacity else { receive(.unavailable); continue }
            pending.append((cost, index, value.0, value.1, ticket, receive))
        }
        if !pending.isEmpty {
            queue.async { [weak self] in
                let ordered = pending.sorted { $0.cost == $1.cost ? $0.index < $1.index : $0.cost < $1.cost }
                for entry in ordered {
                    guard let self = self else { entry.receive(.unavailable); continue }
                    if let ticket = entry.ticket {
                        self.enqueue(entry.data, options: entry.options, ticket: ticket, id: ids[entry.index], retryWhenUnavailable: waitForCapacity, completion: entry.receive)
                    } else {
                        self.waitForAdmission(AdmissionWaiter(id: ids[entry.index], data: entry.data, options: entry.options, cost: entry.cost, retryWhenBusy: true, retryWhenUnavailable: waitForCapacity, payloadKey: nil, completion: entry.receive))
                    }
                }
            }
        }
        group.notify(queue: Self.completionQueue, execute: completion)
        return { [weak self] in
            self?.queue.async { [weak self] in
                for id in ids { self?.cancelRequest(id) }
            }
        }
    }

    public func prefetchBatch(_ values: [(Data, ImageDecodeOptions)], completion: @escaping () -> Void) {
        _ = cancellablePrefetchBatch(values, completion: completion).detach()
    }

    public func cancellablePrefetchBatch(_ values: [(Data, ImageDecodeOptions)], completion: @escaping () -> Void) -> ImageDecodeTask {
        var misses: [(Data, ImageDecodeOptions)] = []
        let withinLimit = values.count <= ImageDecodeLimits.maximumQueued
        var allValid = withinLimit
        for value in values {
            guard Self.requestCost(data: value.0, options: value.1) != nil else {
                allValid = false
                continue
            }
            if cached(value.0, options: value.1) == nil {
                misses.append(value)
            }
        }
        if misses.isEmpty && allValid {
            completion()
            return ImageDecodeTask {}
        }
        if misses.isEmpty {
            Self.completionQueue.async(execute: completion)
            return ImageDecodeTask {}
        }
        return ImageDecodeTask(cancellation: decodeBatch(misses, waitForCapacity: false, onResult: { _, _ in }, completion: completion))
    }

    public func decode(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), completion: @escaping (ImageDecodeResult?) -> Void) {
        decode(data, options: options, id: UUID()) { completion($0.result) }
    }

    public func decodeWithRetry(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), completion: @escaping (ImageDecodeResult?) -> Void) -> ImageDecodeTask {
        let id = UUID()
        let task = ImageDecodeTask { [weak self] in
            self?.queue.async { [weak self] in self?.cancelRequest(id) }
        }
        decode(data, options: options, id: id, retryWhenUnavailable: true) { completion($0.result) }
        return task
    }

    public func isPayloadPoisoned(_ data: Data) -> Bool { return session.contains(data) }

    func isPayloadPoisoned(key: UInt64) -> Bool { return session.contains(key: key) }

    public func decodeWithStatus(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), timeout: TimeInterval = 2, completion: @escaping (ImageDecodeOutcome) -> Void) -> ImageDecodeTask {
        let id = UUID()
        let task = ImageDecodeTask { [weak self] in
            self?.queue.async { [weak self] in self?.cancelRequest(id) }
        }
        decode(data, options: options, id: id, retryWhenBusy: false, timeout: min(6, max(0.01, timeout.isFinite ? timeout : 2)), completion: completion)
        return task
    }

    private func cancelTimeout(_ id: UUID) {
        timeoutWorkItems.removeValue(forKey: id)?.cancel()
    }

    var pendingTimeoutCount: Int {
        queue.sync { timeoutWorkItems.count }
    }

    private func cancelRequest(_ id: UUID, failure: ImageDecodeOutcome = .unavailable) {
        cancelTimeout(id)
        if let index = admissionWaiters.firstIndex(where: { $0.id == id }) {
            let waiter = admissionWaiters.remove(at: index)
            updateWaitingCount()
            waiter.completion(failure)
            return
        }
        let requestId = waiterRequests[id] ?? id
        guard let request = requests[requestId], let index = request.waiters.firstIndex(where: { $0.id == id }) else { return }
        if request.waiters.count > 1 {
            waiterRequests.removeValue(forKey: id)
            request.waiters.remove(at: index).completion(failure)
            return
        }
        finish(requestId, result: nil, failure: failure)
        request.handle?.cancelIfWaiting()
    }

    private func coalescingKey(_ data: Data, options: ImageDecodeOptions) -> CacheKey? {
        return cachesResults ? CacheKey(data: data, options: OptionsKey(options), identity: options.sourceIdentity) : nil
    }

    private func join(_ key: CacheKey?, id: UUID, retryWhenBusy: Bool, retryWhenUnavailable: Bool, deadline: TimeInterval? = nil, completion: @escaping (ImageDecodeOutcome) -> Void) -> Bool {
        guard let key = key, let owner = coalesced[key], let request = requests[owner],
              request.retryWhenBusy == retryWhenBusy, request.retryWhenUnavailable == retryWhenUnavailable else { return false }
        request.deadline = deadline.flatMap { value in request.deadline.map { max($0, value) } }
        request.waiters.append((id, completion))
        waiterRequests[id] = owner
        return true
    }

    private func decode(_ data: Data, options: ImageDecodeOptions, id: UUID, retryWhenBusy: Bool = true, retryWhenUnavailable: Bool = false, timeout: TimeInterval? = nil, failsWhenPaused: Bool = false, payloadKey: UInt64? = nil, completionQueue: DispatchQueue? = ImageDecodeClient.completionQueue, completion: @escaping (ImageDecodeOutcome) -> Void) {
        guard let cost = Self.requestCost(data: data, options: options) else { completion(.terminalFailure); return }
        if let cached = cached(data, options: options) { completion(.success(cached)); return }
        let ticket = admission.reserve(cost: cost)
        guard ticket != nil || retryWhenBusy else { completion(.busy); return }
        let receive: (ImageDecodeOutcome) -> Void = { outcome in
            if let completionQueue { completionQueue.async { completion(outcome) } } else { completion(outcome) }
        }
        let deadline = failsWhenPaused ? timeout.map { ProcessInfo.processInfo.systemUptime + $0 } : nil
        queue.async { [weak self] in
            guard let self = self else { receive(.unavailable); return }
            if let ticket = ticket {
                self.enqueue(data, options: options, ticket: ticket, id: id, retryWhenBusy: retryWhenBusy, retryWhenUnavailable: retryWhenUnavailable, deadline: deadline, payloadKey: payloadKey, completion: receive)
            } else {
                self.waitForAdmission(AdmissionWaiter(id: id, data: data, options: options, cost: cost, retryWhenBusy: retryWhenBusy, retryWhenUnavailable: retryWhenUnavailable, deadline: deadline, payloadKey: payloadKey, completion: receive))
            }
            if let timeout = timeout,
               self.requests[id] != nil || self.waiterRequests[id] != nil || self.admissionWaiters.contains(where: { $0.id == id }) {
                let work = DispatchWorkItem { [weak self] in
                    self?.timeoutWorkItems.removeValue(forKey: id)
                    self?.cancelRequest(id, failure: .busy)
                }
                self.timeoutWorkItems[id] = work
                self.queue.asyncAfter(deadline: .now() + timeout, execute: work)
                if deadline != nil, self.requests[id] == nil || self.inFlight >= ImageDecodeLimits.maximumPending { self.failIfPaused(id, timeout: timeout) }
            }
        }
    }

    private func failIfPaused(_ id: UUID, timeout: TimeInterval) {
        warmUp(timeout: timeout) { [weak self] error in
            guard error == .unavailable else { return }
            self?.queue.async { [weak self] in self?.cancelRequest(id) }
        }
    }

    private func waitForAdmission(_ waiter: AdmissionWaiter) {
        if !coalesced.isEmpty, join(coalescingKey(waiter.data, options: waiter.options), id: waiter.id, retryWhenBusy: waiter.retryWhenBusy, retryWhenUnavailable: waiter.retryWhenUnavailable, deadline: waiter.deadline, completion: waiter.completion) {
            return
        }
        guard admissionWaiters.count < Self.maximumAdmissionWaiters else {
            waiter.completion(.unavailable)
            return
        }
        admissionWaiters.append(waiter)
        admitWaiters()
    }

    private func updateWaitingCount() {
        admission.waiting = admissionWaiters.count
    }

    private func admitWaiters() {
        defer { updateWaitingCount() }
        while let waiter = admissionWaiters.first, let ticket = admission.reserve(cost: waiter.cost, bypassingWaiters: true) {
            admissionWaiters.removeFirst()
            enqueue(waiter.data, options: waiter.options, ticket: ticket, id: waiter.id, retryWhenBusy: waiter.retryWhenBusy, retryWhenUnavailable: waiter.retryWhenUnavailable, deadline: waiter.deadline, payloadKey: waiter.payloadKey, completion: waiter.completion)
        }
    }

    private func enqueue(_ data: Data, options: ImageDecodeOptions, ticket: ImageDecodeAdmission.Ticket, id: UUID = UUID(), retryWhenBusy: Bool = true, retryWhenUnavailable: Bool = false, deadline: TimeInterval? = nil, payloadKey: UInt64? = nil, completion: @escaping (ImageDecodeOutcome) -> Void) {
        if let cached = cached(data, options: options) {
            ticket.release()
            completion(.success(cached))
            return
        }
        let key = coalescingKey(data, options: options)
        if join(key, id: id, retryWhenBusy: retryWhenBusy, retryWhenUnavailable: retryWhenUnavailable, deadline: deadline, completion: completion) {
            ticket.release()
            return
        }
        let request = Request(id: id, data: data, options: options, admission: ticket, retryWhenBusy: retryWhenBusy, retryWhenUnavailable: retryWhenUnavailable, payloadKey: payloadKey ?? payloadKeyForData(data), coalescingKey: key, completion: completion)
        request.deadline = deadline
        guard !session.contains(key: request.key) else {
            ticket.release()
            completion(.terminalFailure)
            return
        }
        requests[id] = request
        requestOrder.append(id)
        if let key = key { coalesced[key] = id }
        schedulePump()
    }

    public func decodeSynchronously(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), isCancelled: (() -> Bool)? = nil) -> ImageDecodeResult? {
        return decodeSynchronouslyWithStatus(data, options: options, isCancelled: isCancelled).result
    }

    public func decodeSynchronouslyWithStatus(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), isCancelled: (() -> Bool)? = nil, timeout: TimeInterval? = nil, retryWhenBusy: Bool = true) -> ImageDecodeOutcome {
        var payloadKey: UInt64?
        return decodeSynchronouslyWithStatus(data, options: options, payloadKey: &payloadKey, isCancelled: isCancelled, timeout: timeout, retryWhenBusy: retryWhenBusy)
    }

    func decodeSynchronouslyWithStatus(_ data: Data, options: ImageDecodeOptions, payloadKey: inout UInt64?, isCancelled: (() -> Bool)? = nil, timeout: TimeInterval? = nil, retryWhenBusy: Bool = true) -> ImageDecodeOutcome {
        guard isCancelled?() != true else { return .unavailable }
        guard Self.requestCost(data: data, options: options) != nil else {
            ImageDecodeCacheLookup.recordMiss()
            return .terminalFailure
        }
        if let cached = cachedEntry(data, options: options) {
            payloadKey = cached.payloadKey
            guard !session.contains(key: cached.payloadKey) else { return .terminalFailure }
            if ImageDecodeRedraw.isActive {
                ImageDecodeRedraw.record(self, data: data, options: options, image: cached.result.raster)
            }
            return .success(cached.result)
        }
        if let payloadKey = payloadKey, session.contains(key: payloadKey) { return .terminalFailure }
        guard !Thread.isMainThread, !ImageDecodeCacheLookup.isActive else {
            ImageDecodeCacheLookup.recordMiss()
            return .unavailable
        }
        let key = payloadKey ?? payloadKeyForData(data)
        payloadKey = key
        guard !session.contains(key: key) else { return .terminalFailure }
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result = ImageDecodeOutcome.unavailable
        let id = UUID()
        decode(data, options: options, id: id, retryWhenBusy: retryWhenBusy, timeout: timeout ?? synchronousTimeout, failsWhenPaused: true, payloadKey: key, completionQueue: nil) { value in
            lock.lock()
            result = value
            lock.unlock()
            semaphore.signal()
        }
        let deadline = DispatchTime.now() + (timeout ?? synchronousTimeout)
        while semaphore.wait(timeout: isCancelled == nil ? deadline : min(deadline, .now() + 0.05)) != .success {
            if isCancelled?() == true || DispatchTime.now() >= deadline {
                queue.async { [weak self] in self?.cancelRequest(id) }
                return .unavailable
            }
        }
        lock.lock()
        let outcome = result
        lock.unlock()
        if case let .success(decoded) = outcome, ImageDecodeRedraw.isActive {
            ImageDecodeRedraw.record(self, data: data, options: options, image: decoded.raster)
        }
        return outcome
    }

    func releaseDrawn(_ drawn: ImageDecodeRedraw.Drawn) -> Bool {
        guard cachesResults else { return false }
        let image = drawn.image
        return cache.removeValue(forKey: CacheKey(data: drawn.data, options: OptionsKey(drawn.options), identity: drawn.options.sourceIdentity)) { $0.result.raster?.storage === image }
    }

    private func schedulePump() {
        guard !pumpScheduled else { return }
        pumpScheduled = true
        queue.async { [weak self] in
            guard let self else { return }
            self.pumpScheduled = false
            let now = ProcessInfo.processInfo.systemUptime
            for id in self.requestOrder {
                guard self.inFlight < ImageDecodeLimits.maximumPending else { break }
                guard let request = self.requests[id], !request.isSent, request.retryAfter <= now else { continue }
                self.send(id, request, now: now)
            }
        }
    }

    private func send(_ id: UUID, _ request: Request, now: TimeInterval) {
        guard !session.contains(key: request.key) else { return finish(id, result: nil, terminal: true) }
        Self.noteSent()
        request.isSent = true
        request.attempt += 1
        request.sentDeadline = request.deadline
        inFlight += 1
        let attempt = request.attempt, key = request.key, options = request.options, session = self.session, log = self.log
        let keepsSource = options.gifSession || options.webPSession
        usesSourceSession = usesSourceSession || keepsSource
        let decode = ImageDecodeRequest(request.data, options: options, session: keepsSource ? sourceSession : 0, endedSessions: session.takeEndedSources())
        request.sentOptionsKey = OptionsKey(options, formatsRestricted: decode.restrictsFormats)
        let message = decode.message, operation: ImageDecodeOperation = message.attachments.isEmpty ? .decode : .decodeShared
        let timeout = request.deadline.map { $0 - now } ?? .infinity
        request.handle = service().submit(operation.id, message: message, timeout: timeout, priority: .user) { [weak self] result in
            if case let .failure(error) = result { Self.note(error, key, session, log) }
            let decoded = result.map { ImageDecodeReply($0).flatMap { ImageDecodeResult($0, options: options, expectsPixels: options.expectsPixels) } }
            self?.queue.async { [weak self] in self?.received(id, attempt, decoded) }
        }
    }

    private static func note(_ error: IsolatedServiceError, _ key: UInt64, _ session: ImageDecodeSessionState, _ log: ((String) -> Void)?) {
        switch error {
        case .crashed, .timeLimitExceeded, .invalidReply:
            session.attribute(key: key)
            log?("ImageDecodeService failed while decoding payload \(key): \(error)")
        case .connectionLost, .protocolViolation, .unavailable: log?("ImageDecodeService lost a request: \(error)")
        default: break
        }
    }

    private func received(_ id: UUID, _ attempt: UInt64, _ result: Result<ImageDecodeResult?, IsolatedServiceError>) {
        inFlight -= 1
        defer { schedulePump() }
        guard let request = requests[id], request.attempt == attempt else { return }
        request.isSent = false
        request.handle = nil
        switch result {
        case let .success(decoded): finish(id, result: decoded, terminal: decoded == nil)
        case .failure(.rejected(.resourceLimit)), .failure(.overloaded):
            guard request.retryWhenBusy else { return finish(id, result: nil, failure: .busy) }
            request.busyCount = min(5, request.busyCount + 1)
            retry(request, after: min(1, 0.025 * pow(2, Double(request.busyCount - 1))))
        case .failure(.connectionLost), .failure(.protocolViolation): lost(id, request, delay: 0)
        case .failure(.unavailable): lost(id, request, delay: request.retryWhenUnavailable ? min(8, pow(2, Double(request.losses))) : 0)
        case .failure(.deadlineExceeded):
            guard request.retryWhenUnavailable || request.deadline != request.sentDeadline else { return finish(id, result: nil) }
            retry(request, after: 0)
        case .failure(.cancelled): finish(id, result: nil)
        case .failure: finish(id, result: nil, terminal: true)
        }
    }

    private func lost(_ id: UUID, _ request: Request, delay: TimeInterval) {
        request.losses += 1
        guard request.retryWhenUnavailable || request.losses < 2 else { return finish(id, result: nil) }
        retry(request, after: delay)
    }

    private func retry(_ request: Request, after delay: TimeInterval) {
        guard delay > 0 else { return }
        let due = ProcessInfo.processInfo.systemUptime + delay
        request.retryAfter = due
        queue.asyncAfter(deadline: .now() + delay) { [weak self, weak request] in
            if request?.retryAfter == due { request?.retryAfter = 0 }
            self?.schedulePump()
        }
    }

    private func finish(_ id: UUID, result: ImageDecodeResult?, terminal: Bool = false, failure: ImageDecodeOutcome = .unavailable) {
        guard let request = requests.removeValue(forKey: id) else { return }
        requestOrder.removeAll { $0 == id }
        if let key = request.coalescingKey, coalesced[key] == id { coalesced.removeValue(forKey: key) }
        for waiter in request.waiters {
            waiterRequests.removeValue(forKey: waiter.id)
            cancelTimeout(waiter.id)
        }
        cancelTimeout(id)
        let poisoned = session.contains(key: request.key)
        let result = poisoned ? nil : result
        if cachesResults, let result = result, let sentOptionsKey = request.sentOptionsKey {
            let cost = request.data.count + ((result.raster?.storage as? PlatformPixelBuffer)?.bytes.count ?? 0) + request.options.svgSlots.reduce(0) { $0 + $1.pixels.count } + (request.options.displayColorSpace?.profile.count ?? 0)
            if cost <= 32 * 1024 * 1024 {
                let cacheKey = CacheKey(data: request.data, options: sentOptionsKey, identity: request.options.sourceIdentity)
                let indexed = request.options.sourceIdentity == nil && request.data.count > ImageDecodeLimits.maximumMainThreadLookupBytes && request.options.svgSlots.isEmpty
                if indexed { identityIndex.insert(IdentityKey(data: request.data, options: sentOptionsKey), for: cacheKey) }
                if !cache.insert(CachedResult(result: result, payloadKey: request.key), forKey: cacheKey, cost: cost), indexed {
                    identityIndex.remove(cacheKey)
                }
            }
        }
        let waiters = request.waiters
        request.admission.release()
        schedulePump()
        let outcome = result.map(ImageDecodeOutcome.success) ?? (terminal || poisoned ? .terminalFailure : failure)
        for waiter in waiters { waiter.completion(outcome) }
    }

    private func cached(_ data: Data, options: ImageDecodeOptions) -> ImageDecodeResult? {
        guard let cached = cachedEntry(data, options: options), !session.contains(key: cached.payloadKey) else { return nil }
        return cached.result
    }

    private func cachedEntry(_ data: Data, options: ImageDecodeOptions) -> CachedResult? {
        guard cachesResults else { return nil }
        if Thread.isMainThread, (options.displayColorSpace?.profile.count ?? 0) > ImageDecodeLimits.maximumMainThreadLookupBytes { return nil }
        let optionsKey = OptionsKey(options)
        let indexed = options.sourceIdentity == nil && data.count > ImageDecodeLimits.maximumMainThreadLookupBytes && options.svgSlots.isEmpty
        if indexed, let key = identityIndex.cacheKey(for: IdentityKey(data: data, options: optionsKey)),
           let result = cache.value(forKey: key) { return result }
        if Thread.isMainThread, options.sourceIdentity == nil || !options.svgSlots.isEmpty {
            guard let cost = Self.requestCost(data: data, options: options), cost <= ImageDecodeLimits.maximumMainThreadLookupBytes else { return nil }
        }
        let identityIndex = self.identityIndex
        return cache.value(forKey: CacheKey(data: data, options: optionsKey, identity: options.sourceIdentity), whileHeld: indexed && !Thread.isMainThread ? { stored, _ in
            identityIndex.insert(IdentityKey(data: data, options: optionsKey), for: stored)
        } : nil)
    }

    public func purgeCache() {
        cache.removeAll()
    }

    private static let sentLock = NSLock()
    private static var storedSentCount = 0

    public static var sentCount: Int {
        sentLock.lock()
        defer { sentLock.unlock() }
        return storedSentCount
    }

    private static func noteSent() {
        sentLock.lock()
        storedSentCount += 1
        sentLock.unlock()
    }

    var identityIndexCount: Int { return identityIndex.count }
    var cachedCost: Int { return cache.totalCost }
    static let cacheHitLifetime: TimeInterval = 5

    private static func requestCost(data: Data, options: ImageDecodeOptions) -> Int? {
        guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes,
              options.maxPixelSize > 0, options.maxPixelSize <= ImageDecodeLimits.maximumSide,
              options.frameIndex >= 0, options.frameIndex < ImageDecodeLimits.maximumFrames,
              options.svgSlots.count <= 16,
              options.backgroundRGBA == nil || options.backgroundRGBA!.count == 4,
              options.foregroundRGBA == nil || options.foregroundRGBA!.count == 4 else { return nil }
        if options.format.pluginImageType != nil {
            guard options.format.permitsPluginImageData(data), options.maxPixelSize <= ImageDecodeLimits.maximumPluginImageSide,
                  options.frameIndex == 0, !options.incremental, !options.gifSession, !options.webPSession,
                  options.displayColorSpace == nil, !options.preserveSourceColorSpace, !options.preserveSourceBitDepth,
                  options.svgSlots.isEmpty else { return nil }
        }
        var slotBytes = 0
        for slot in options.svgSlots {
            guard slot.pixels.count <= 16 * 1024 * 1024 - slotBytes else { return nil }
            slotBytes += slot.pixels.count
        }
        return data.count + slotBytes + (options.displayColorSpace?.profile.count ?? 0)
    }

    var admittedRequestCount: Int { return admission.count }
    var admittedRequestBytes: Int { return admission.bytes }

}

final class ImageDecodeAdmission {
    final class Ticket {
        private let admission: ImageDecodeAdmission
        private let cost: Int
        private let lock = NSLock()
        private var active = true

        fileprivate init(admission: ImageDecodeAdmission, cost: Int) { self.admission = admission; self.cost = cost }
        func release() {
            lock.lock()
            let wasActive = active
            active = false
            lock.unlock()
            if wasActive { admission.release(cost: cost) }
        }
        deinit { release() }
    }

    private let lock = NSLock()
    private let maximumCount: Int
    private let maximumBytes: Int
    private var admittedCount = 0
    private var admittedBytes = 0
    var onRelease: (() -> Void)?
    private var waitingCount = 0

    init(maximumCount: Int, maximumBytes: Int) {
        self.maximumCount = maximumCount
        self.maximumBytes = maximumBytes
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return admittedCount }
    var bytes: Int { lock.lock(); defer { lock.unlock() }; return admittedBytes }

    var waiting: Int {
        get { lock.lock(); defer { lock.unlock() }; return waitingCount }
        set { lock.lock(); waitingCount = newValue; lock.unlock() }
    }

    func reserve(cost: Int, bypassingWaiters: Bool = false) -> Ticket? {
        guard cost >= 0, cost <= maximumBytes else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard bypassingWaiters || waitingCount == 0, admittedCount < maximumCount, admittedBytes <= maximumBytes - cost else { return nil }
        admittedCount += 1
        admittedBytes += cost
        return Ticket(admission: self, cost: cost)
    }

    private func release(cost: Int) {
        lock.lock()
        admittedCount -= 1
        admittedBytes -= cost
        let onRelease = self.onRelease
        lock.unlock()
        onRelease?()
    }
}
