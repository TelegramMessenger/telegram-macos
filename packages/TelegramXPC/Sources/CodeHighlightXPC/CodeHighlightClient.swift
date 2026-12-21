import Foundation
import CommonCrypto
import IOSurface

public final class CodeHighlightClient {
    public static let shared: CodeHighlightClient = {
        let client = CodeHighlightClient(poisonFile: CodeHighlightFailurePolicy.defaultPoisonFile) {
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(CodeHighlightLimits.bundleName)")
            guard let name = Bundle(url: url)?.bundleIdentifier else { return nil }
            return NSXPCConnection(serviceName: name)
        }
        client.idleTimeout = 90
        return client
    }()

    private static let logLock = NSLock()
    private static var logSink: ((String) -> Void)?
    public static var log: ((String) -> Void)? {
        get {
            logLock.lock()
            defer { logLock.unlock() }
            return logSink
        }
        set {
            logLock.lock()
            logSink = newValue
            logLock.unlock()
        }
    }

    private final class Request {
        let code: String
        let language: String
        let cost: Int
        var completions: [([CodeHighlightSpan]?) -> Void]

        init(code: String, language: String, cost: Int, completion: @escaping ([CodeHighlightSpan]?) -> Void) {
            self.code = code
            self.language = language
            self.cost = cost
            self.completions = [completion]
        }
    }

    private enum State { case stopped, starting, ready }
    private let queue = DispatchQueue(label: "org.telegram.CodeHighlight.client", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let makeConnection: () -> NSXPCConnection?
    private let cachesResults: Bool
    private let admissionLock = NSLock()
    private var admittedCount = 0
    private var admittedBytes = 0
    private let cacheLock = NSLock()
    private var cache: [String: (spans: [CodeHighlightSpan], cost: Int, accessed: TimeInterval)] = [:]
    private var cacheBytes = 0
    private var cacheExpiryTimer: DispatchSourceTimer?
    private var failurePolicy: CodeHighlightFailurePolicy
    private var state = State.stopped
    private var connection: NSXPCConnection?
    private var board: IOSurface?
    private var generation: UInt64 = 0
    private var requests: [String: Request] = [:]
    private var order: [String] = []
    private var active: String?
    private var timeout: DispatchWorkItem?
    private var reconnect: DispatchWorkItem?
    private var connectionFailures = 0
    private var nextConnectionTime: TimeInterval = 0
    private var recoveryDeadline: TimeInterval?
    var relaunchPatience: TimeInterval = 15
    var cacheLimitBytes = 8 * 1024 * 1024
    var cacheLifetime: TimeInterval = 300
    var responseTimeout: TimeInterval = 2
    var startupTimeout: TimeInterval = 3
    var backoffBase: TimeInterval = 0.25
    var idleTimeout: TimeInterval?
    var lifecycleLog: ((String) -> Void)?
    private var idleClose: DispatchWorkItem?
    var makeBoard: () -> IOSurface? = CodeHighlightLimits.makeBoard
    #if DEBUG
    var requiresBoard = true
    var testCulpritMarker: (() -> Bool)?
    #else
    private let requiresBoard = true
    #endif

    public init(cachesResults: Bool = true, poisonFile: URL? = nil, makeConnection: @escaping () -> NSXPCConnection?) {
        self.cachesResults = cachesResults
        self.makeConnection = makeConnection
        self.failurePolicy = CodeHighlightFailurePolicy()
        queue.async { [weak self] in
            self?.failurePolicy = CodeHighlightFailurePolicy(poisonFile: poisonFile)
        }
    }

    deinit {
        timeout?.cancel()
        reconnect?.cancel()
        idleClose?.cancel()
        cacheExpiryTimer?.cancel()
        connection?.invalidate()
        for request in requests.values {
            for completion in request.completions {
                DispatchQueue.global(qos: .userInitiated).async { completion(nil) }
            }
        }
    }

    public func highlight(code: String, language: String, completion: @escaping ([CodeHighlightSpan]?) -> Void) {
        guard let language = CodeHighlightLimits.normalizedLanguage(language),
              code.utf8.prefix(CodeHighlightLimits.maximumCodeBytes + 1).count <= CodeHighlightLimits.maximumCodeBytes else {
            DispatchQueue.global(qos: .userInitiated).async { completion(nil) }
            return
        }
        let key = Self.key(code: code, language: language)
        if let spans = cached(key: key) {
            DispatchQueue.global(qos: .userInitiated).async { completion(spans) }
            return
        }
        let cost = code.utf8.count
        admissionLock.lock()
        let admitted = admittedCount < CodeHighlightLimits.maximumQueued && cost <= CodeHighlightLimits.maximumPendingBytes - admittedBytes
        if admitted { admittedCount += 1; admittedBytes += cost }
        admissionLock.unlock()
        guard admitted else {
            DispatchQueue.global(qos: .userInitiated).async { completion(nil) }
            return
        }
        queue.async { [weak self] in
            guard let self = self else { completion(nil); return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.failurePolicy.contains(key: key, language: language, now: now) {
                self.release(cost: cost)
                DispatchQueue.global(qos: .userInitiated).async { completion(nil) }
            } else if let spans = self.cached(key: key) {
                self.release(cost: cost)
                DispatchQueue.global(qos: .userInitiated).async { completion(spans) }
            } else if let request = self.requests[key] {
                request.completions.append(completion)
            } else {
                self.requests[key] = Request(code: code, language: language, cost: cost, completion: completion)
                self.order.append(key)
                if self.state == .ready { self.pump() } else { self.connect() }
            }
        }
    }

    public func cachedSpans(code: String, language: String) -> [CodeHighlightSpan]? {
        guard cachesResults, let key = Self.cacheKey(code: code, language: language) else { return nil }
        return cached(key: key)
    }

    public static func cacheKey(code: String, language: String) -> String? {
        guard let language = CodeHighlightLimits.normalizedLanguage(language),
              code.utf8.prefix(CodeHighlightLimits.maximumCodeBytes + 1).count <= CodeHighlightLimits.maximumCodeBytes else { return nil }
        return key(code: code, language: language)
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    static func key(code: String, language: String) -> String {
        var bytes = [UInt8]()
        bytes.reserveCapacity(language.utf8.count + 1 + code.utf8.count)
        bytes.append(contentsOf: language.utf8)
        bytes.append(0)
        bytes.append(contentsOf: code.utf8)
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(bytes, CC_LONG(bytes.count), &hash)
        var encoded = [UInt8](repeating: 0, count: hash.count * 2)
        var offset = 0
        for byte in hash {
            encoded[offset] = hexDigits[Int(byte >> 4)]
            encoded[offset + 1] = hexDigits[Int(byte & 0x0f)]
            offset += 2
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    private func cached(key: String) -> [CodeHighlightSpan]? {
        guard cachesResults else { return nil }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        guard let value = cache[key] else { return nil }
        guard now - value.accessed < cacheLifetime else {
            cacheBytes -= value.cost
            cache.removeValue(forKey: key)
            return nil
        }
        cache[key] = (value.spans, value.cost, now)
        return value.spans
    }

    private func store(_ spans: [CodeHighlightSpan], key: String) {
        guard cachesResults else { return }
        cacheLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        let cost = spans.count * MemoryLayout<CodeHighlightSpan>.stride + key.utf8.count + 128
        cacheBytes -= cache[key]?.cost ?? 0
        cache[key] = (spans, cost, now)
        cacheBytes += cost
        while cacheBytes > cacheLimitBytes {
            guard let oldest = cache.min(by: { $0.value.accessed < $1.value.accessed })?.key else { break }
            cacheBytes -= cache.removeValue(forKey: oldest)!.cost
        }
        let needsTimer = !cache.isEmpty && cacheExpiryTimer == nil
        cacheLock.unlock()
        if needsTimer {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + cacheLifetime, leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.expireCache() }
            cacheExpiryTimer = timer
            timer.resume()
        }
    }

    private func expireCache() {
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.lock()
        let expired = cache.compactMap { now - $0.value.accessed >= cacheLifetime ? $0.key : nil }
        for key in expired {
            cacheBytes -= cache.removeValue(forKey: key)!.cost
        }
        let oldest = cache.values.lazy.map(\.accessed).min()
        cacheLock.unlock()
        if let oldest {
            let delay = max(min(1, cacheLifetime), oldest + cacheLifetime - now)
            cacheExpiryTimer?.schedule(deadline: .now() + delay, leeway: .seconds(1))
        } else {
            cacheExpiryTimer?.cancel()
            cacheExpiryTimer = nil
        }
    }

    var cachedByteCount: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cacheBytes
    }

    private func connect() {
        guard state == .stopped else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let recoveryDeadline, now >= recoveryDeadline {
            self.recoveryDeadline = nil
            for key in order { failurePolicy.recordTransient(key: key, now: now) }
            finishAll()
            return
        }
        let delay = nextConnectionTime - now
        if delay > 0 {
            guard reconnect == nil else { return }
            let item = DispatchWorkItem { [weak self] in self?.reconnect = nil; self?.connect() }
            reconnect = item
            queue.asyncAfter(deadline: .now() + delay, execute: item)
            return
        }
        cancelIdleClose()
        let board = makeBoard()
        guard board != nil || !requiresBoard, let connection = makeConnection() else {
            nextConnectionTime = ProcessInfo.processInfo.systemUptime + 1
            recoveryDeadline = nil
            note("connection unavailable board=\(board != nil) queued=\(order.count)")
            finishAll()
            return
        }
        self.board = board
        self.connection = connection
        state = .starting
        generation &+= 1
        let generation = self.generation
        connection.remoteObjectInterface = CodeHighlightLimits.interface()
        connection.interruptionHandler = { [weak self] in self?.queue.async { [weak self] in self?.lost(generation: generation) } }
        connection.invalidationHandler = { [weak self] in self?.queue.async { [weak self] in self?.lost(generation: generation) } }
        connection.resume()
        guard let proxy = proxy(generation: generation) else { lost(generation: generation, reason: "no proxy"); return }
        if let board = board { proxy.attachBoard(board) }
        proxy.ping { [weak self] sandboxed in
            self?.queue.async { [weak self] in
                guard let self = self, self.generation == generation, self.state == .starting else { return }
                guard sandboxed else { self.lost(generation: generation, retry: false, reason: "sandbox refusal"); return }
                self.timeout?.cancel()
                self.timeout = nil
                self.state = .ready
                self.pump()
            }
        }
        #if DEBUG
        proxy.bootstrapStatus? { [weak self] data in
            self?.queue.async { [weak self] in
                self?.note("generation=\(generation) bootstrap status \(String(decoding: data, as: UTF8.self))")
            }
        }
        #endif
        setTimeout(startupTimeout, generation: generation, reason: "startup timeout")
    }

    private func proxy(generation: UInt64) -> CodeHighlightServiceXPC? {
        return connection?.remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.queue.async { [weak self] in self?.lost(generation: generation, reason: "proxy error \((error as NSError).code)") }
        } as? CodeHighlightServiceXPC
    }

    private func pump() {
        guard state == .ready, active == nil else { return }
        while let key = order.first, let request = requests[key] {
            if failurePolicy.contains(key: key, language: request.language, now: ProcessInfo.processInfo.systemUptime) {
                finish(key, spans: nil)
                continue
            }
            let generation = self.generation
            let marker = board.flatMap { CodeHighlightLimits.marker($0, slot: 0) }
            guard marker != nil || !requiresBoard, let proxy = proxy(generation: generation) else {
                lost(generation: generation, reason: "board unavailable")
                return
            }
            marker?.value = CodeHighlightLimits.boardSlotIdle
            active = key
            proxy.highlight(request.code, language: request.language, slot: 0) { [weak self] count in
                self?.queue.async { [weak self] in
                    guard let self = self, self.generation == generation, self.active == key else { return }
                    self.timeout?.cancel()
                    self.timeout = nil
                    var data = self.board.flatMap { CodeHighlightLimits.readReply(count, board: $0) }
                    #if DEBUG
                    if !self.requiresBoard, self.board == nil, count == 0 { data = Data() }
                    #endif
                    let spans = data.flatMap { CodeHighlightLimits.decode($0, code: request.code) }
                    if let spans = spans {
                        self.store(spans, key: key)
                        self.failurePolicy.succeeded(key: key)
                    } else {
                        self.failurePolicy.recordTransient(key: key, now: ProcessInfo.processInfo.systemUptime)
                    }
                    self.connectionFailures = 0
                    self.recoveryDeadline = nil
                    self.active = nil
                    self.finish(key, spans: spans)
                    self.pump()
                }
            }
            setTimeout(responseTimeout, generation: generation, reason: "reply timeout")
            return
        }
        scheduleIdleClose()
    }

    private var canCloseIdle: Bool {
        state == .ready && active == nil && requests.isEmpty
    }

    private func cancelIdleClose() {
        idleClose?.cancel()
        idleClose = nil
    }

    private func scheduleIdleClose() {
        cancelIdleClose()
        guard let idleTimeout, canCloseIdle else { return }
        let generation = self.generation
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == generation, self.canCloseIdle else { return }
            self.idleClose = nil
            self.closeIdle()
        }
        idleClose = item
        queue.asyncAfter(deadline: .now() + idleTimeout, execute: item)
    }

    private func closeIdle() {
        note("idle close generation=\(generation)")
        generation &+= 1
        state = .stopped
        timeout?.cancel()
        timeout = nil
        board = nil
        connectionFailures = 0
        let connection = self.connection
        self.connection = nil
        connection?.invalidate()
    }

    var isConnected: Bool {
        queue.sync { state != .stopped }
    }

    private func note(_ text: String) {
        let line = "CodeHighlightClient " + text
        lifecycleLog?(line)
        Self.log?(line)
    }

    private func setTimeout(_ interval: TimeInterval, generation: UInt64, reason: String) {
        timeout?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.lost(generation: generation, reason: reason) }
        timeout = item
        queue.asyncAfter(deadline: .now() + interval, execute: item)
    }

    private func lost(generation: UInt64, retry: Bool = true, reason: String = "interrupted") {
        guard self.generation == generation, state != .stopped else { return }
        let phase = state == .starting ? "starting" : active != nil ? "active" : "idle"
        cancelIdleClose()
        let now = ProcessInfo.processInfo.systemUptime
        var culprit = board.flatMap { CodeHighlightLimits.marker($0, slot: 0) }?.value == CodeHighlightLimits.boardSlotCulprit
        #if DEBUG
        if !requiresBoard, let testCulpritMarker { culprit = testCulpritMarker() }
        #endif
        self.generation &+= 1
        state = .stopped
        timeout?.cancel()
        timeout = nil
        connection?.invalidate()
        connection = nil
        if let active = active, let request = requests[active] {
            self.active = nil
            if culprit {
                failurePolicy.record(key: active, language: request.language, now: now)
                finish(active, spans: nil)
            }
        }
        board = nil
        connectionFailures = min(connectionFailures + 1, 6)
        nextConnectionTime = now + min(2, backoffBase * pow(2, Double(connectionFailures - 1)))
        if culprit || recoveryDeadline == nil { recoveryDeadline = now + relaunchPatience }
        if !retry || now >= recoveryDeadline! {
            for key in order { failurePolicy.recordTransient(key: key, now: now) }
            finishAll()
            recoveryDeadline = nil
        }
        note("lost generation=\(generation) phase=\(phase) reason=\(reason) poisoned=\(culprit) queued=\(order.count) failures=\(connectionFailures) retry=\(String(format: "%.2fs", max(0, nextConnectionTime - now)))")
        if !requests.isEmpty { connect() } else { recoveryDeadline = nil }
    }

    private func finish(_ key: String, spans: [CodeHighlightSpan]?) {
        guard let request = requests.removeValue(forKey: key) else { return }
        order.removeAll { $0 == key }
        for completion in request.completions {
            release(cost: request.cost)
            DispatchQueue.global(qos: .userInitiated).async { completion(spans) }
        }
    }

    private func finishAll() {
        for key in order { finish(key, spans: nil) }
    }

    private func release(cost: Int) {
        admissionLock.lock()
        admittedCount -= 1
        admittedBytes -= cost
        admissionLock.unlock()
    }

    var admittedRequestCount: Int {
        admissionLock.lock()
        defer { admissionLock.unlock() }
        return admittedCount
    }
}
