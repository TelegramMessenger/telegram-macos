import Foundation
import IOSurface
import ImageDecodeTransportNative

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

struct ImageDecodeProcessIdentity: Hashable {
    let pid: Int32
    let generation: UInt64

    init(pid: Int32, generation: UInt64) {
        self.pid = pid
        self.generation = generation
    }

    init?(connection: NSXPCConnection) {
        let pid = connection.processIdentifier
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let read = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        self.init(pid: pid, generation: read == size ? info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec : 0)
    }
}

final class ImageDecodeSessionState {
    private let lock = NSLock()
    private var poisoned: Set<UInt64> = []
    private var poisonCapacityReached = false
    private var losses: [(time: TimeInterval, process: ImageDecodeProcessIdentity?)] = []
    private var retryAt: TimeInterval = 0
    private var reportedPauseUntil: TimeInterval = 0
    private let maximumPoisoned = 4096
    static let maximumLossesPerMinute = 8

    static func key(_ data: Data) -> UInt64 {
        var hasher = Hasher()
        ImageDecodeWords.combine(data, into: &hasher)
        return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    func contains(_ data: Data) -> Bool {
        lock.lock()
        let empty = poisoned.isEmpty && !poisonCapacityReached
        lock.unlock()
        return !empty && contains(key: Self.key(data))
    }

    func contains(key: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return poisonCapacityReached || poisoned.contains(key)
    }

    func attribute(key: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        if poisoned.count < maximumPoisoned { poisoned.insert(key) } else { poisonCapacityReached = true }
    }

    func recordLoss(process: ImageDecodeProcessIdentity? = nil, now: TimeInterval, minimumDelay: TimeInterval = 0) {
        lock.lock()
        defer { lock.unlock() }
        losses.removeAll { now - $0.time >= 60 }
        if let process = process, losses.contains(where: { $0.process == process }) { return }
        losses.append((now, process))
        if losses.count > Self.maximumLossesPerMinute { losses.removeFirst(losses.count - Self.maximumLossesPerMinute) }
        retryAt = max(retryAt, now + max(minimumDelay, ImageDecodeClient.reconnectDelay(after: losses.count)))
    }

    func connectionDelay(now: TimeInterval) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return unlockedConnectionDelay(now: now)
    }

    private func unlockedConnectionDelay(now: TimeInterval) -> TimeInterval {
        losses.removeAll { now - $0.time >= 60 }
        guard !losses.isEmpty else {
            retryAt = 0
            return 0
        }
        let limit = losses.count >= Self.maximumLossesPerMinute ? (losses.first!.time + 60) : 0
        return max(0, max(retryAt, limit) - now)
    }

    func pauseToReport(now: TimeInterval) -> (delay: TimeInterval, losses: Int)? {
        lock.lock()
        defer { lock.unlock() }
        let delay = unlockedConnectionDelay(now: now)
        guard delay > 0 else { return nil }
        let starting = reportedPauseUntil <= now
        reportedPauseUntil = max(reportedPauseUntil, now + delay)
        return starting ? (delay, losses.count) : nil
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
            self.address = ImageDecodeDataStorageIdentity(data)
            self.count = data.count
            self.digest = IdentityKey.digest(data)
            self.options = options
        }

        init(data: Data, options: ImageDecodeOptions, formatsRestricted: Bool = ImageDecodeImageIOPolicy.formatsRestricted) {
            self.init(data: data, options: OptionsKey(options, formatsRestricted: formatsRestricted))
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
    private static var storedShared = embedded(bundle: .main)
    private static var installedBundleURL = Bundle.main.bundleURL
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

    private static func embedded(bundle: Bundle) -> ImageDecodeClient {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices/\(ImageDecodeLimits.bundleName)")
        return ImageDecodeClient {
            guard let name = Bundle(url: url)?.bundleIdentifier else { return nil }
            return NSXPCConnection(serviceName: name)
        }
    }

    public static func install(_ client: ImageDecodeClient) {
        sharedLock.lock()
        storedShared = client
        sharedLock.unlock()
    }

    public static func install(bundle: Bundle) {
        sharedLock.lock()
        if installedBundleURL != bundle.bundleURL {
            storedShared = embedded(bundle: bundle)
            installedBundleURL = bundle.bundleURL
        }
        let client = storedShared
        sharedLock.unlock()
        client.prewarm()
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
        var dispatched = false
        var connectionLosses = 0
        var slot: Int32 = -1
        var sendGeneration: UInt64 = 0
        var sentOptionsKey: OptionsKey?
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

    private static let replyQueues = (0 ..< ImageDecodeLimits.maximumPending * 2).map {
        DispatchQueue(label: "org.telegram.ImageDecode.reply.\($0)", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)
    }
    private static let replyQueueLock = NSLock()
    private static var replyQueueLoads = Array(repeating: 0, count: ImageDecodeLimits.maximumPending * 2)

    private static func receiveReply(_ action: @escaping () -> Void) {
        replyQueueLock.lock()
        let index = replyQueueLoads.indices.min { replyQueueLoads[$0] < replyQueueLoads[$1] }!
        replyQueueLoads[index] += 1
        replyQueueLock.unlock()
        replyQueues[index].async {
            action()
            replyQueueLock.lock()
            replyQueueLoads[index] -= 1
            replyQueueLock.unlock()
        }
    }

    private enum State { case stopped, starting, ready }
    private let queue = DispatchQueue(label: "org.telegram.ImageDecode.client", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)
    private let controlQueue = DispatchQueue(label: "org.telegram.ImageDecode.control", qos: .userInitiated, autoreleaseFrequency: .workItem, target: nil)
    private var sendSequence: UInt64 = 0
    private let makeConnection: () -> NSXPCConnection?
    private let cachesResults: Bool
    private let cache: ImageDecodeCache<CacheKey, CachedResult>
    private let identityIndex: IdentityIndex
    private let admission = ImageDecodeAdmission(maximumCount: ImageDecodeLimits.maximumQueued, maximumBytes: ImageDecodeLimits.maximumPendingBytes)
    private var state = State.stopped
    private var connection: NSXPCConnection?
    private var processIdentity: ImageDecodeProcessIdentity?
    private var serviceProgress: ImageDecodeServiceProgress?
    private var generation: UInt64 = 0
    private var requests: [UUID: Request] = [:]
    private var requestOrder: [UUID] = []
    private var coalesced: [CacheKey: UUID] = [:]
    private var waiterRequests: [UUID: UUID] = [:]
    private var timeoutWorkItems: [UUID: DispatchWorkItem] = [:]
    private var admissionWaiters: [AdmissionWaiter] = []
    static let maximumAdmissionWaiters = ImageDecodeLimits.maximumQueued * 4
    private var cancelledSlots: [UUID: (slot: Int32, key: UInt64, dispatched: Bool)] = [:]
    private var cancelledRequestOwner: ImageDecodeClient?
    private var pumpScheduled = false
    private var board: IOSurface?
    private(set) var session = ImageDecodeSessionState()
    private var nextConnectionTime: TimeInterval = 0
    private var reconnectTask: DispatchWorkItem?
    private var prewarmRequested = false
    private var connectionFailures = 0
    private var visibleConsumers: Set<UUID> = []
    private var heartbeatPending = false
    private var handshakeTimeoutTask: DispatchWorkItem?
    private var heartbeatTask: DispatchWorkItem?
    private var heartbeatTimeoutTask: DispatchWorkItem?
    private var progressWatchdog: DispatchSourceTimer?
    private var lastProgressTime: TimeInterval = 0
    var progressTimeout: TimeInterval = 10
    var heartbeatInterval: TimeInterval = 1
    var responseTimeout: TimeInterval = ImageDecodeLimits.timeout
    var synchronousTimeout: TimeInterval = 30
    var makeBoard: () -> IOSurface? = ImageDecodeLimits.makeBoard
    var payloadKeyForData: (Data) -> UInt64 = ImageDecodeSessionState.key
    var readBoard: (IOSurface?, Int32) -> UInt32? = { board, slot in board.flatMap { ImageDecodeLimits.marker($0, slot: slot) }?.value }
    private var instanceLog: ((String) -> Void)?
    public var log: ((String) -> Void)? {
        get { instanceLog ?? Self.defaultLog }
        set { instanceLog = newValue }
    }

    public init(cachesResults: Bool = true, makeConnection: @escaping () -> NSXPCConnection?) {
        self.makeConnection = makeConnection
        self.cachesResults = cachesResults
        let identityIndex = IdentityIndex()
        self.identityIndex = identityIndex
        self.cache = ImageDecodeCache(maximumCost: ImageDecodeClient.cacheCostLimit, maximumCount: 128, maximumAge: 120, hitLifetime: ImageDecodeClient.cacheHitLifetime, onRemove: { identityIndex.remove($0) })
        admission.onRelease = { [weak self] in
            self?.queue.async { [weak self] in self?.admitWaiters() }
        }
    }

    deinit {
        reconnectTask?.cancel()
        handshakeTimeoutTask?.cancel()
        heartbeatTask?.cancel()
        heartbeatTimeoutTask?.cancel()
        progressWatchdog?.cancel()
        for item in timeoutWorkItems.values { item.cancel() }
        timeoutWorkItems.removeAll()
        connection?.invalidate()
        for request in requests.values {
            for waiter in request.waiters { waiter.completion(.unavailable) }
        }
        for waiter in admissionWaiters {
            waiter.completion(.unavailable)
        }
    }

    public func prewarm() {
        queue.async { [weak self] in
            guard let self else { return }
            self.prewarmRequested = true
            self.connect()
        }
    }

    public func acquireVisibleConsumer() -> ImageDecodeConsumer {
        let id = UUID()
        queue.async { [weak self] in
            guard let self = self else { return }
            self.visibleConsumers.insert(id)
            if self.state == .ready { self.updateVisibility() } else { self.connect() }
        }
        return ImageDecodeConsumer { [weak self] in
            self?.queue.async { [weak self] in
                guard let self = self else { return }
                self.visibleConsumers.remove(id)
                self.updateVisibility()
                self.cancelReconnectIfIdle()
            }
        }
    }

    private func updateVisibility() {
        guard state == .ready else { return }
        let generation = self.generation
        let proxy = connection?.remoteObjectProxyWithErrorHandler { [weak self] _ in
            self?.queue.async { [weak self] in self?.lost(generation: generation) }
        } as? ImageDecodeServiceXPC
        proxy?.setVisibleConsumer?(!visibleConsumers.isEmpty)
    }

    public func uncached() -> ImageDecodeClient {
        makeUncachedClient()
    }

    private func makeUncachedClient() -> ImageDecodeClient {
        let client = ImageDecodeClient(cachesResults: false, makeConnection: makeConnection)
        client.instanceLog = instanceLog
        client.session = session
        client.makeBoard = makeBoard
        client.readBoard = readBoard
        client.heartbeatInterval = heartbeatInterval
        client.responseTimeout = responseTimeout
        client.progressTimeout = progressTimeout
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
        if request.slot >= 0 {
            cancelledSlots[requestId] = (request.slot, request.key, request.dispatched)
            cancelledRequestOwner = self
        }
        finish(requestId, result: nil, failure: failure)
        scheduleHeartbeat()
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
            if let deadline = deadline, self.isPaused(beyond: deadline) {
                ticket?.release()
                receive(.unavailable)
                return
            }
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
            }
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
        if state == .ready { schedulePump() } else { connect() }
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
                ImageDecodeRedraw.record(self, data: data, options: options, image: cached.result.image)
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
            ImageDecodeRedraw.record(self, data: data, options: options, image: decoded.image)
        }
        return outcome
    }

    func releaseDrawn(_ drawn: ImageDecodeRedraw.Drawn) -> Bool {
        guard cachesResults else { return false }
        let image = drawn.image
        return cache.removeValue(forKey: CacheKey(data: drawn.data, options: OptionsKey(drawn.options), identity: drawn.options.sourceIdentity)) { $0.result.image === image }
    }

    private func connect() {
        guard state == .stopped else { prewarmRequested = false; return }
        guard prewarmRequested || !requests.isEmpty || !visibleConsumers.isEmpty else {
            cancelReconnectIfIdle()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let delay = max(nextConnectionTime - now, session.connectionDelay(now: now))
        if delay > 0 {
            let expired = requests.filter { $0.value.deadline.map { $0 <= now + delay } ?? false }.map { $0.key }
            var expiredWaiters: [AdmissionWaiter] = []
            if !admissionWaiters.isEmpty {
                var remainingWaiters: [AdmissionWaiter] = []
                remainingWaiters.reserveCapacity(admissionWaiters.count)
                for waiter in admissionWaiters {
                    if waiter.deadline.map({ $0 <= now + delay }) ?? false {
                        expiredWaiters.append(waiter)
                    } else {
                        remainingWaiters.append(waiter)
                    }
                }
                if !expiredWaiters.isEmpty {
                    admissionWaiters = remainingWaiters
                    updateWaitingCount()
                }
            }
            if !expired.isEmpty || !expiredWaiters.isEmpty {
                log?("ImageDecodeService failing \(expired.count + expiredWaiters.count) synchronous requests paused for \(String(format: "%.2f", delay)) s")
                for id in expired { finish(id, result: nil) }
                for waiter in expiredWaiters {
                    cancelTimeout(waiter.id)
                    waiter.completion(.unavailable)
                }
                guard prewarmRequested || !requests.isEmpty || !admissionWaiters.isEmpty || !visibleConsumers.isEmpty else {
                    cancelReconnectIfIdle()
                    return
                }
            }
            guard reconnectTask == nil else { return }
            let generation = self.generation
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.generation == generation, self.state == .stopped else { return }
                self.reconnectTask = nil
                self.connect()
            }
            reconnectTask = task
            queue.asyncAfter(deadline: .now() + delay, execute: task)
            return
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        prewarmRequested = false
        guard let connection = makeConnection() else {
            for (id, request) in requests where !request.retryWhenUnavailable { finish(id, result: nil) }
            nextConnectionTime = ProcessInfo.processInfo.systemUptime + 1
            if !requests.isEmpty { connect() }
            return
        }
        let board = makeBoard()
        self.connection = connection
        self.board = board
        generation &+= 1
        let generation = self.generation
        state = .starting
        connection.remoteObjectInterface = ImageDecodeLimits.interface()
        connection.interruptionHandler = { [weak self] in self?.queue.async { [weak self] in self?.lost(generation: generation) } }
        connection.invalidationHandler = { [weak self] in self?.queue.async { [weak self] in self?.lost(generation: generation) } }
        connection.resume()
        sendSequence = 0
        controlQueue.async { [weak self] in
            let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler { [weak self] error in self?.queue.async { [weak self] in self?.connectionFailed(error, generation: generation, phase: "handshake") } } as? ImageDecodeServiceXPC
            if let board = board { proxy?.attachBoard(board) }
            proxy?.pingProgress? { [weak self] sandboxed, completed in
                self?.queue.async { [weak self] in
                    guard let self = self, generation == self.generation, self.state == .starting else { return }
                    guard sandboxed else {
                        self.log?("ImageDecodeService refused its sandbox check generation=\(generation)")
                        self.lost(generation: generation, retry: false, reason: "sandbox")
                        return
                    }
                    self.processIdentity = self.connection.flatMap(ImageDecodeProcessIdentity.init(connection:))
                    self.serviceProgress = ImageDecodeServiceProgress.shared(process: self.processIdentity)
                    self.serviceProgress?.heartbeat(completed: completed)
                    self.serviceProgress?.noteReply()
                    self.handshakeTimeoutTask?.cancel()
                    self.handshakeTimeoutTask = nil
                    self.state = .ready
                    if !self.visibleConsumers.isEmpty { self.updateVisibility() }
                    self.schedulePump()
                }
            }
        }
        handshakeTimeoutTask?.cancel()
        let handshakeTimeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == generation, self.state == .starting else { return }
            self.handshakeTimeoutTask = nil
            self.lost(generation: generation, reason: "handshake timeout")
        }
        handshakeTimeoutTask = handshakeTimeout
        queue.asyncAfter(deadline: .now() + responseTimeout, execute: handshakeTimeout)
    }

    private func schedulePump() {
        guard state == .ready, !pumpScheduled else { return }
        pumpScheduled = true
        queue.async { [weak self] in
            guard let self = self else { return }
            self.pumpScheduled = false
            guard self.state == .ready else { return }
            let used = Set(self.requests.values.map { $0.slot } + self.cancelledSlots.values.map { $0.slot })
            var slots = (Int32(0) ..< Int32(ImageDecodeLimits.maximumPending)).filter { !used.contains($0) }.makeIterator()
            var pending: [(UUID, Int32)] = []
            let now = ProcessInfo.processInfo.systemUptime
            for id in self.requestOrder {
                guard let request = self.requests[id], request.slot < 0, request.retryAfter <= now else { continue }
                guard let slot = slots.next() else { break }
                request.slot = slot
                request.sendGeneration &+= 1
                if let board = self.board { ImageDecodeLimits.marker(board, slot: slot)?.value = 0 }
                pending.append((id, slot))
            }
            self.send(pending)
            self.scheduleHeartbeat()
        }
    }

    private func send(_ pending: [(UUID, Int32)]) {
        guard !pending.isEmpty, state == .ready, let connection = connection else { return }
        let generation = self.generation
        let progress = serviceProgress

        for (id, slot) in pending {
            guard let request = requests[id] else { continue }
            guard !session.contains(key: request.key) else { finish(id, result: nil, terminal: true); continue }
            let sendGeneration = request.sendGeneration
            let formatsRestricted = ImageDecodeImageIOPolicy.formatsRestricted
            let sentOptions = request.options.dictionary
            let requestOptions = request.options
            request.sentOptionsKey = OptionsKey(requestOptions, formatsRestricted: formatsRestricted)
            Self.noteSent()
            let sequence = sendSequence
            sendSequence &+= 1
            Self.receiveReply { [weak self] in
                guard let self else { return }
                let action = self.queue.sync { () -> Int in
                    guard self.generation == generation, self.state == .ready else { return 0 }
                    if let current = self.requests[id], current.sendGeneration == sendGeneration {
                        current.dispatched = true
                        self.startProgressWatchdog()
                        return 1
                    } else if self.cancelledSlots[id] != nil {
                        return 2
                    } else {
                        return 0
                    }
                }
                if action == 2 {
                    let releaseSlot: () -> Void = { [weak self] in
                        self?.queue.async { [weak self] in
                            guard let self, self.generation == generation else { return }
                            if self.cancelledSlots.removeValue(forKey: id) != nil {
                                self.stopProgressWatchdogIfIdle()
                                if self.cancelledSlots.isEmpty { self.cancelledRequestOwner = nil }
                                self.schedulePump()
                            }
                        }
                    }
                    guard let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler({ [weak self] error in
                        self?.queue.async { [weak self] in self?.connectionFailed(error, generation: generation, phase: "skip") }
                    }) as? ImageDecodeServiceXPC else {
                        releaseSlot()
                        return
                    }
                    proxy.skipSequence?(sequence, reply: releaseSlot)
                    return
                }
                guard action == 1 else { return }
                let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler { [weak self] error in self?.queue.async { [weak self] in self?.connectionFailed(error, generation: generation, phase: "decode") } } as? ImageDecodeServiceXPC
                proxy?.decode?(request.data, options: sentOptions, slot: slot, sequence: sequence) { [weak self] surface, pixels, metadata in
                    progress?.noteReply()
                    let isBusy = metadata?["status"] as? String == "busy"
                    let decodedResult: ImageDecodeResult?
                    if isBusy {
                        decodedResult = nil
                    } else {
                        decodedResult = metadata.flatMap { metadata -> ImageDecodeResult? in
                            if let type = requestOptions.format.pluginImageType {
                                guard metadata["type"] as? String == type, metadata["count"] as? Int == 1,
                                      let width = metadata["width"] as? Int, let height = metadata["height"] as? Int,
                                      max(width, height) <= ImageDecodeLimits.maximumPluginImageSide else { return nil }
                            }
                            return ImageDecodeResult(surface: surface, pixels: pixels, metadata: metadata,
                                                     maximumPixelSize: requestOptions.maxPixelSize,
                                                     expectsPixels: !requestOptions.probeOnly && requestOptions.format != .svgSlots,
                                                     displayColorSpace: requestOptions.displayColorSpace,
                                                     preserveSourceColorSpace: requestOptions.preserveSourceColorSpace,
                                                     preserveSourceBitDepth: requestOptions.preserveSourceBitDepth)
                        }
                    }
                    self?.queue.async { [weak self] in
                        guard let self = self else { return }
                        guard generation == self.generation else { return }
                        self.noteProgress()
                        if self.cancelledSlots.removeValue(forKey: id) != nil {
                            self.stopProgressWatchdogIfIdle()
                            if self.cancelledSlots.isEmpty { self.cancelledRequestOwner = nil }
                            self.schedulePump()
                            return
                        }
                        guard let current = self.requests[id], current.slot == slot, current.sendGeneration == sendGeneration else { return }
                        if isBusy {
                            current.slot = -1
                            current.dispatched = false
                            self.stopProgressWatchdogIfIdle()
                            if !current.retryWhenBusy {
                                self.finish(id, result: nil, failure: .busy)
                                return
                            }
                            current.busyCount = min(5, current.busyCount + 1)
                            let delay = min(1, 0.025 * pow(2, Double(current.busyCount - 1)))
                            current.retryAfter = ProcessInfo.processInfo.systemUptime + delay
                            self.queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.schedulePump() }
                            self.schedulePump()
                            return
                        }
                        if decodedResult != nil { self.connectionFailures = 0 }
                        self.finish(id, result: decodedResult, terminal: decodedResult == nil)
                    }
                }
            }
        }
    }

    private func startProgressWatchdog() {
        guard progressWatchdog == nil else { return }
        lastProgressTime = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + progressTimeout, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let lastProgress = max(self.lastProgressTime, self.serviceProgress?.lastProgressTime ?? 0)
            let remaining = self.progressTimeout - (ProcessInfo.processInfo.systemUptime - lastProgress)
            if remaining > 0 {
                self.progressWatchdog?.schedule(deadline: .now() + remaining, leeway: .milliseconds(50))
                return
            }
            self.log?("ImageDecodeService progress watchdog reset generation=\(self.generation) requests=\(self.requests.count) waiters=\(self.admissionWaiters.count) cancelled=\(self.cancelledSlots.count)")
            self.lost(generation: self.generation, retry: false, stalled: true, reason: "watchdog")
        }
        progressWatchdog = timer
        timer.resume()
    }

    private func noteProgress() {
        lastProgressTime = ProcessInfo.processInfo.systemUptime
        stopProgressWatchdogIfIdle()
    }

    private func stopProgressWatchdogIfIdle() {
        if requests.isEmpty && cancelledSlots.isEmpty {
            cancelHeartbeat()
        }
        guard !requests.values.contains(where: { $0.dispatched }), !cancelledSlots.values.contains(where: { $0.dispatched }) else { return }
        progressWatchdog?.cancel()
        progressWatchdog = nil
    }

    private func cancelHeartbeat() {
        heartbeatPending = false
        heartbeatTask?.cancel()
        heartbeatTask = nil
        heartbeatTimeoutTask?.cancel()
        heartbeatTimeoutTask = nil
    }

    private func scheduleHeartbeat() {
        guard state == .ready, (!requests.isEmpty || !cancelledSlots.isEmpty), !heartbeatPending else { return }
        heartbeatPending = true
        let generation = self.generation
        let task = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.heartbeatTask = nil
            guard self.generation == generation, self.state == .ready else {
                self.heartbeatPending = false
                return
            }
            guard !self.requests.isEmpty || !self.cancelledSlots.isEmpty else {
                self.heartbeatPending = false
                return
            }
            guard let connection = self.connection else {
                self.heartbeatPending = false
                return
            }
            self.heartbeatTimeoutTask?.cancel()
            let timeoutTask = DispatchWorkItem { [weak self] in
                guard let self = self, self.generation == generation, self.state == .ready else { return }
                self.heartbeatTimeoutTask = nil
                self.lost(generation: generation, reason: "heartbeat timeout")
            }
            self.heartbeatTimeoutTask = timeoutTask
            self.queue.asyncAfter(deadline: .now() + self.responseTimeout, execute: timeoutTask)
            self.controlQueue.async { [weak self] in
                let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler { [weak self] _ in
                    self?.queue.async { [weak self] in self?.lost(generation: generation) }
                } as? ImageDecodeServiceXPC
                proxy?.pingProgress? { [weak self] sandboxed, completed in
                    self?.queue.async { [weak self] in
                        guard let self = self, self.generation == generation, self.state == .ready else { return }
                        self.heartbeatTimeoutTask?.cancel()
                        self.heartbeatTimeoutTask = nil
                        self.heartbeatPending = false
                        self.serviceProgress?.heartbeat(completed: completed)
                        if sandboxed {
                            self.scheduleHeartbeat()
                        } else {
                            self.log?("ImageDecodeService refused its sandbox check generation=\(generation) phase=heartbeat")
                            self.lost(generation: generation, retry: false, reason: "sandbox")
                        }
                    }
                }
            }
        }
        heartbeatTask = task
        queue.asyncAfter(deadline: .now() + heartbeatInterval, execute: task)
    }

    var hasPendingIdleTimers: Bool {
        return queue.sync {
            handshakeTimeoutTask != nil || heartbeatTask != nil || heartbeatTimeoutTask != nil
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
            let cost = request.data.count + (result.image.map { $0.bytesPerRow * $0.height } ?? 0) + request.options.svgSlots.reduce(0) { $0 + $1.pixels.count } + (request.options.displayColorSpace?.profile.count ?? 0)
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
        cancelReconnectIfIdle()
        schedulePump()
        stopProgressWatchdogIfIdle()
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

    private func cancelReconnectIfIdle() {
        guard state == .stopped, requests.isEmpty, visibleConsumers.isEmpty, !prewarmRequested else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        connectionFailures = 0
        nextConnectionTime = 0
    }

    private func connectionFailed(_ error: Error, generation: UInt64, phase: String) {
        guard generation == self.generation, state != .stopped else { return }
        lost(generation: generation, reason: "\(phase) error: \(error.localizedDescription)")
    }

    private func isPaused(beyond deadline: TimeInterval) -> Bool {
        guard state == .stopped else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let delay = max(nextConnectionTime - now, session.connectionDelay(now: now))
        return delay > 0 && now + delay >= deadline
    }

    private func lost(generation: UInt64, retry: Bool = true, stalled: Bool = false, reason: String = "interrupted") {
        guard generation == self.generation, state != .stopped else { return }
        let unexpectedLoss = state == .starting || !requests.isEmpty || !cancelledSlots.isEmpty || !visibleConsumers.isEmpty
        if unexpectedLoss {
            log?("ImageDecodeService lost generation=\(generation) phase=\(state == .starting ? "handshake" : "ready") reason=\(reason) requests=\(requests.count) dispatched=\(requests.values.filter { $0.dispatched }.count) cancelled=\(cancelledSlots.count) visible=\(!visibleConsumers.isEmpty) retry=\(retry) failures=\(connectionFailures + 1)")
        }
        state = .stopped
        handshakeTimeoutTask?.cancel()
        handshakeTimeoutTask = nil
        cancelHeartbeat()
        progressWatchdog?.cancel()
        progressWatchdog = nil
        for tombstone in cancelledSlots.values {
            if !stalled, readBoard(board, tombstone.slot) == 2 {
                session.attribute(key: tombstone.key)
                log?("ImageDecodeService failed while decoding cancelled payload \(tombstone.key)")
            }
        }
        cancelledSlots.removeAll()
        cancelledRequestOwner = nil
        let process = processIdentity ?? connection.flatMap(ImageDecodeProcessIdentity.init(connection:))
        processIdentity = nil
        self.generation &+= 1
        connection?.invalidate()
        connection = nil
        connectionFailures = requests.isEmpty && visibleConsumers.isEmpty ? 0 : connectionFailures + 1
        let delay = Self.reconnectDelay(after: connectionFailures)
        let now = ProcessInfo.processInfo.systemUptime
        if unexpectedLoss {
            session.recordLoss(process: process, now: now, minimumDelay: stalled ? 1 : 0)
            if let pause = session.pauseToReport(now: now) {
                log?("ImageDecodeService loss budget pauses reconnects for \(String(format: "%.2f", pause.delay)) s losses=\(pause.losses)/min")
            }
        }
        nextConnectionTime = now + delay
        for request in requests.values {
            if !stalled, readBoard(board, request.slot) == 2 {
                session.attribute(key: request.key)
                log?("ImageDecodeService failed while decoding payload \(request.key)")
            }
        }
        if !retry && !stalled && !admissionWaiters.isEmpty {
            let failedWaiters = admissionWaiters
            admissionWaiters.removeAll()
            updateWaitingCount()
            for waiter in failedWaiters {
                cancelTimeout(waiter.id)
                waiter.completion(.unavailable)
            }
        }
        for (id, request) in requests {
            let culprit = session.contains(key: request.key)
            let wasDispatched = request.dispatched
            request.slot = -1
            request.dispatched = false
            if stalled && !wasDispatched { continue }
            request.connectionLosses += 1
            if culprit || (!retry && !stalled) || (!request.retryWhenUnavailable && (stalled || request.connectionLosses >= 2)) {
                finish(id, result: nil, terminal: culprit)
            }
        }
        board = nil
        stopProgressWatchdogIfIdle()
        if retry || (stalled && (!requests.isEmpty || !admissionWaiters.isEmpty)) { connect() }
    }

    static func reconnectDelay(after failures: Int) -> TimeInterval {
        return failures <= 1 ? 0 : min(8, 0.25 * pow(2, Double(min(failures - 2, 5))))
    }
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
