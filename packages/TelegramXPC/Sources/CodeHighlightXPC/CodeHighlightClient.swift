@_exported import CodeHighlightCore
import ContentDigest
import Foundation
import PlatformServices

public final class CodeHighlightClient {
    public static let shared = CodeHighlightClient(poisonFile: CodeHighlightFailurePolicy.defaultPoisonFile)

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

    private static let requestTimeout: TimeInterval = 30
    private let queue = DispatchQueue(label: "org.telegram.CodeHighlight.client", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let service: () -> IsolatedService
    private let cachesResults: Bool
    private let cacheLock = NSLock()
    private var cache: [String: (spans: [CodeHighlightSpan], cost: Int, accessed: TimeInterval, order: UInt64)] = [:]
    private var cacheSequence: UInt64 = 0
    private var cacheBytes = 0
    private var cacheExpiryTimer: DispatchSourceTimer?
    private var failurePolicy = CodeHighlightFailurePolicy()
    private var waiting: [String: [([CodeHighlightSpan]?) -> Void]] = [:]
    var cacheLimitBytes = 8 * 1024 * 1024
    var cacheLifetime: TimeInterval = 300

    public init(cachesResults: Bool = true, poisonFile: URL? = nil,
                service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.codeHighlight) }) {
        self.cachesResults = cachesResults
        self.service = service
        queue.async { [weak self] in
            self?.failurePolicy = CodeHighlightFailurePolicy(poisonFile: poisonFile)
        }
    }

    deinit {
        cacheExpiryTimer?.cancel()
        for completions in waiting.values { Self.deliver(nil, to: completions) }
    }

    public func highlight(code: String, language: String, completion: @escaping ([CodeHighlightSpan]?) -> Void) {
        guard let request = CodeHighlightRequest(code: code, language: language) else { return Self.deliver(nil, to: [completion]) }
        let key = Self.key(code: code, language: request.language)
        if let spans = cached(key: key) { return Self.deliver(spans, to: [completion]) }
        queue.async { [weak self] in
            guard let self else { return completion(nil) }
            if self.failurePolicy.contains(key: key, language: request.language, now: ProcessInfo.processInfo.systemUptime) {
                Self.deliver(nil, to: [completion])
            } else if let spans = self.cached(key: key) {
                Self.deliver(spans, to: [completion])
            } else if self.waiting[key] != nil {
                self.waiting[key]?.append(completion)
            } else {
                self.waiting[key] = [completion]
                self.service().submit(.codeHighlight, payload: request.payload, timeout: Self.requestTimeout) { [weak self] result in
                    self?.queue.async { [weak self] in self?.finish(key, request, result) }
                }
            }
        }
    }

    private static func deliver(_ spans: [CodeHighlightSpan]?, to completions: [([CodeHighlightSpan]?) -> Void]) {
        DispatchQueue.global(qos: .userInitiated).async { completions.forEach { $0(spans) } }
    }

    private func finish(_ key: String, _ request: CodeHighlightRequest, _ result: Result<Data, IsolatedServiceError>) {
        let now = ProcessInfo.processInfo.systemUptime
        var spans: [CodeHighlightSpan]?
        switch result {
        case let .success(reply):
            spans = CodeHighlightLimits.decode(reply, code: request.code)
            if let spans { store(spans, key: key) }
            failurePolicy.succeeded(key: key)
        case let .failure(error):
            Self.log?("CodeHighlightClient failed reason=\(error)")
            switch error {
            case .timeLimitExceeded: failurePolicy.record(key: key, language: request.language, now: now)
            case .connectionLost: failurePolicy.recordLoss(key: key, language: request.language, now: now)
            default: failurePolicy.recordTransient(key: key, now: now)
            }
        }
        if let completions = waiting.removeValue(forKey: key) { Self.deliver(spans, to: completions) }
    }

    public func cachedSpans(code: String, language: String) -> [CodeHighlightSpan]? {
        guard cachesResults, let key = Self.cacheKey(code: code, language: language) else { return nil }
        return cached(key: key)
    }

    public static func cacheKey(code: String, language: String) -> String? {
        CodeHighlightRequest(code: code, language: language).map { key(code: code, language: $0.language) }
    }

    static func key(code: String, language: String) -> String {
        var bytes = [UInt8]()
        bytes.reserveCapacity(language.utf8.count + 1 + code.utf8.count)
        bytes.append(contentsOf: language.utf8)
        bytes.append(0)
        bytes.append(contentsOf: code.utf8)
        return SHA256Digest.hexadecimal(SHA256Digest.hash(bytes))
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
        cacheSequence &+= 1
        cache[key] = (value.spans, value.cost, now, cacheSequence)
        return value.spans
    }

    private func store(_ spans: [CodeHighlightSpan], key: String) {
        guard cachesResults else { return }
        cacheLock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        let cost = spans.count * MemoryLayout<CodeHighlightSpan>.stride + key.utf8.count + 128
        cacheBytes -= cache[key]?.cost ?? 0
        cacheSequence &+= 1
        cache[key] = (spans, cost, now, cacheSequence)
        cacheBytes += cost
        while cacheBytes > cacheLimitBytes {
            guard let oldest = cache.min(by: { $0.value.order < $1.value.order })?.key else { break }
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
}
