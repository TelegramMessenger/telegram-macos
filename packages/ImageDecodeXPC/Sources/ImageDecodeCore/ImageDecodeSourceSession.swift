import Foundation
import ImageDecodeValidation

public protocol ImageDecodeSessionOptions {
    var incremental: Bool { get }
    var gifSession: Bool { get }
    var webPSession: Bool { get }
}

public struct ImageDecodeSessionShape {
    let width: Int
    let height: Int
    public let retainedBytes: Int

    public init(width: Int, height: Int, retainedBytes: Int) {
        (self.width, self.height, self.retainedBytes) = (width, height, retainedBytes)
    }

    public init(width: Int, height: Int, inputBytes: Int) {
        self.init(width: width, height: height, retainedBytes: inputBytes * 9 + 65536 + width * height * 12)
    }
}

public protocol ImageDecodeSessionSource: AnyObject {
    var lock: NSLock { get }
    var retention: [ImageDecodeServiceAdmission.Ticket] { get set }
    var webPFrameCount: Int? { get }
    func shape(isWebP: Bool, inputBytes: Int) -> ImageDecodeSessionShape?
}

public extension ImageDecodeSessionSource {
    func withTimedLock<T>(timeout: TimeInterval = 0.25, _ body: () throws -> T) throws -> T {
        guard lock.try() || lock.lock(before: Date(timeIntervalSinceNow: timeout)) else { throw ImageDecodeWorkingSet.Failure.busy }
        defer { lock.unlock() }
        return try body()
    }
}

public final class ImageDecodeSessionPool {
    fileprivate final class Entry {
        weak var session: ImageDecodeEvictableSession?
        init(_ session: ImageDecodeEvictableSession) { self.session = session }
    }

    public static let shared = ImageDecodeSessionPool(expiryQueue: .global(qos: .utility))
    fileprivate let gifAdmission = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 4)
    fileprivate let webPAdmission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 16)
    fileprivate let memory: ImageDecodeOutputBudget
    fileprivate let maximumBytes: Int
    fileprivate let expiryQueue: DispatchQueue
    fileprivate let lock = NSLock()
    fileprivate var sessions: [Int: Entry] = [:]
    private var lastID = 0

    public init(memory: ImageDecodeOutputBudget? = nil, maximumBytes: Int = 256 * 1024 * 1024, expiryQueue: DispatchQueue) {
        self.memory = memory ?? ImageDecodeOutputBudget(maximumBytes: maximumBytes)
        self.maximumBytes = maximumBytes
        self.expiryQueue = expiryQueue
    }

    fileprivate func nextID() -> Int {
        lock.withLock {
            lastID += 1
            return lastID
        }
    }

    fileprivate func evictWebPSession(excluding id: Int) -> Bool {
        guard lock.try() else { return false }
        let entries = Array(sessions.values)
        lock.unlock()
        let candidates = entries.compactMap { entry in entry.session.flatMap { $0.id == id ? nil : $0.evictableWebP() } }
        return candidates.sorted { $0.lastUse < $1.lastUse }.contains { $0.evict() }
    }
}

private struct ImageDecodeEviction {
    let lastUse: TimeInterval
    let evict: () -> Bool
}

private protocol ImageDecodeEvictableSession: AnyObject {
    var id: Int { get }
    func evictableWebP() -> ImageDecodeEviction?
}

public final class ImageDecodeSourceSession<Source: ImageDecodeSessionSource, Options: ImageDecodeSessionOptions>: ImageDecodeEvictableSession {
    public enum Lookup {
        case ready(Source)
        case busy
        case invalid
    }

    fileprivate let id: Int
    private let pool: ImageDecodeSessionPool
    private let lock = NSLock()
    private let clock: () -> TimeInterval
    private let makeSource: (Data, Options) throws -> Source?
    private var key: NSData?
    private var cached: Source?
    private var expires: TimeInterval = 0
    private var lastUse: TimeInterval = 0
    private let expiryTimer: DispatchSourceTimer
    public private(set) var creationCount = 0

    public init(pool: ImageDecodeSessionPool = .shared, clock: @escaping () -> TimeInterval, makeSource: @escaping (Data, Options) throws -> Source?) {
        self.pool = pool
        id = pool.nextID()
        self.clock = clock
        self.makeSource = makeSource
        expiryTimer = DispatchSource.makeTimerSource(queue: pool.expiryQueue)
        expiryTimer.schedule(deadline: .distantFuture)
        expiryTimer.setEventHandler { [weak self] in self?.clear() }
        expiryTimer.resume()
        pool.lock.withLock { pool.sessions[id] = ImageDecodeSessionPool.Entry(self) }
    }

    deinit {
        expiryTimer.cancel()
        _ = pool.lock.withLock { pool.sessions.removeValue(forKey: id) }
        pool.gifAdmission.removeWaiter(id)
        pool.webPAdmission.removeWaiter(id)
    }

    public var isHoldingSource: Bool { lock.withLock { cached != nil } }

    public func withSource<T>(_ read: (Source) -> T?) -> T? {
        guard let source = lock.withLock({ cached }) else { return nil }
        return source.lock.withLock { read(source) }
    }

    private func clear() {
        lock.lock()
        if clock() >= expires {
            key = nil
            cached = nil
        }
        lock.unlock()
    }

    private func touch(_ source: Source) {
        lastUse = clock()
        let lifetime: TimeInterval = source.webPFrameCount.map { $0 == 1 ? 1 : 5 } ?? 120
        expires = lastUse + lifetime
        expiryTimer.schedule(deadline: .now() + lifetime)
    }

    fileprivate func evictableWebP() -> ImageDecodeEviction? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        guard let source = cached, let frameCount = source.webPFrameCount, frameCount == 1 || clock() - lastUse >= 1 else { return nil }
        let lastUse = lastUse
        return ImageDecodeEviction(lastUse: lastUse) { self.evict(source, lastUse: lastUse) }
    }

    private func evict(_ source: Source, lastUse: TimeInterval) -> Bool {
        guard lock.try() else { return false }
        defer { lock.unlock() }
        guard cached === source, self.lastUse == lastUse, source.lock.try() else { return false }
        cached = nil
        key = nil
        expiryTimer.schedule(deadline: .distantFuture)
        source.lock.unlock()
        return true
    }

    public func source(data: Data, options: Options) -> Lookup {
        guard lock.try() else { return .busy }
        defer { lock.unlock() }
        if clock() >= expires {
            cached = nil
            key = nil
        }
        if !options.incremental, let cached = cached, key?.isEqual(to: data) == true {
            touch(cached)
            return .ready(cached)
        }
        let made: Source
        do {
            guard let source = try makeSource(data, options) else { return .invalid }
            made = source
        } catch ImageDecodeWorkingSet.Failure.busy {
            return .busy
        } catch {
            return .invalid
        }
        creationCount += 1
        let isWebP = options.webPSession && made.webPFrameCount != nil
        guard isWebP || options.gifSession, let shape = made.shape(isWebP: isWebP, inputBytes: data.count),
              ImageDecodeLimits.validOutput(width: shape.width, height: shape.height), shape.retainedBytes <= pool.maximumBytes else { return .invalid }
        cached = nil
        key = nil
        let admission = isWebP ? pool.webPAdmission : pool.gifAdmission
        func reserve() -> [ImageDecodeServiceAdmission.Ticket]? {
            guard let ticket = admission.reserve(owner: id, bytes: 1), let memory = pool.memory.reserve(bytes: shape.retainedBytes) else { return nil }
            return [ticket, memory]
        }
        var retention = reserve()
        while retention == nil, options.webPSession, pool.evictWebPSession(excluding: id) { retention = reserve() }
        guard let retention = retention else { return .busy }
        made.retention = retention
        key = data as NSData
        cached = made
        touch(made)
        return .ready(made)
    }

    public func requireSource(data: Data, options: Options) throws -> Source? {
        switch source(data: data, options: options) {
        case let .ready(value): return value
        case .busy: throw ImageDecodeWorkingSet.Failure.busy
        case .invalid: return nil
        }
    }
}

public final class ImageDecodeSourceSessions<Source: ImageDecodeSessionSource, Options: ImageDecodeSessionOptions> {
    public typealias Session = ImageDecodeSourceSession<Source, Options>
    public static var maximumCount: Int { 64 }
    private let lock = NSLock()
    private let makeSession: () -> Session
    private var sessions: [UInt64: Session] = [:]

    public init(makeSession: @escaping () -> Session) { self.makeSession = makeSession }

    public var count: Int { lock.withLock { sessions.count } }

    public func session(_ id: UInt64) -> Session {
        lock.withLock {
            if let session = sessions[id] { return session }
            if sessions.count >= Self.maximumCount { sessions = sessions.filter { $0.value.isHoldingSource } }
            let session = makeSession()
            if sessions.count < Self.maximumCount { sessions[id] = session }
            return session
        }
    }

    public func end(_ ids: [UInt64]) {
        let ended = lock.withLock { ids.compactMap { sessions.removeValue(forKey: $0) } }
        withExtendedLifetime(ended) {}
    }
}
