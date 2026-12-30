import Foundation
import PlatformServices
import TelegramRust

public struct LottieIsolatedAnimation: Hashable {
    public let id: Int64
    public let start: Int32
    public let end: Int32
    public let fps: Int32
    public let width: Int32
    public let height: Int32
    package let key: Int
}

public final class LottieIsolatedClient {
    public typealias Completion<Value> = (Result<Value, IsolatedServiceError>) -> Void

    private final class WaitingFrames {
        let animation: LottieIsolatedAnimation
        let bytes: Int
        let start: (Bool, WaitingFrames) -> Void
        let cancelled: () -> Void
        var isCancelled = false
        var handle: IsolatedRequestHandle?

        init(animation: LottieIsolatedAnimation, bytes: Int, start: @escaping (Bool, WaitingFrames) -> Void, cancelled: @escaping () -> Void) {
            self.animation = animation
            self.bytes = bytes
            self.start = start
            self.cancelled = cancelled
        }
    }

    private static let timeout: TimeInterval = 30
    package static let maximumFrameBytesInFlight = 64 << 20
    package static let failuresBeforePoisoned = 3
    public var log: ((String) -> Void)?
    package var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private let service: () -> IsolatedService
    private let policyHandle: UInt64
    private let lock = NSLock()
    private var live: Set<LottieIsolatedAnimation> = []
    private var pending = 0
    private var frameBytes = 0
    private var waiting: [WaitingFrames] = []
    private var losses = 0
    private var lease: IsolatedLease?

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.lottieRender) }) {
        self.service = service
        self.policyHandle = telegram_render_policy_open(0, [0], 0).object ?? 0
    }

    deinit { if policyHandle != 0 { _ = loom_bridge_free(policyHandle) } }

    package static func policyKey(for input: Data) -> Int {
        var hasher = Hasher()
        hasher.combine(input)
        return hasher.finalize()
    }

    package func failureCount(_ key: Int) -> Int { Int(policyQuery(2, key, clock())) }
    package func hasTerminalFailure(_ key: Int) -> Bool { policyQuery(4, key) != 0 }
    package func isPoisoned(_ key: Int) -> Bool { policyQuery(5, key, clock()) != 0 }
    package func recordCleanLoop(_ key: Int, since: TimeInterval) {
        _ = policyStep(11, key) {
            $0.put(since)
            $0.put(clock())
        }
    }

    package func recordFailure(_ key: Int, _ reason: String = "failure") {
        _ = policyEmit(9, key) {
            $0.put(false)
            $0.put(Int64(0))
            $0.put(clock())
            $0.put(reason)
        }
    }

    package func recordSlowRender(_ key: Int, duration: TimeInterval, frames: Int32) -> Bool {
        policyEmit(10, key) {
            $0.put(duration)
            $0.put(frames)
            $0.put(clock())
        }
    }

    public func isLive(_ animation: LottieIsolatedAnimation) -> Bool {
        lock.withLock { live.contains(animation) }
    }

    func identify(_ data: Data, completion: @escaping (FrameSourceKind?) -> Void) {
        submit(.identify(data.prefix(16))) { completion((try? $0.get())?.first.flatMap(FrameSourceKind.init(rawValue:))) }
    }

    public func warmUp(completion: @escaping Completion<Void> = { _ in }) {
        submit(.warmUp) { completion($0.map { _ in }) }
    }
    #if DEBUG
    public func bootstrapStatus(completion: @escaping Completion<Data>) {
        submit(.bootstrapStatus, completion: completion)
    }
    #endif

    @discardableResult
    public func open(_ input: Data, options: LottieRenderOptions = LottieRenderOptions(),
                     completion: @escaping Completion<LottieIsolatedAnimation>) -> IsolatedRequestHandle? {
        let key = Self.policyKey(for: input)
        guard options.isValid, let encoded = try? JSONEncoder().encode(options), !isPoisoned(key) else {
            completion(.failure(.invalidRequest))
            return nil
        }
        return submit(.open(input: input, options: encoded), key: key, while: "opening it") { [self] result in
            completion(result.flatMap { body in
                guard let reply = LottieOpenReply(body) else { return .failure(.invalidReply) }
                let animation = LottieIsolatedAnimation(
                    id: reply.id,
                    start: reply.start,
                    end: reply.end,
                    fps: reply.fps,
                    width: reply.width,
                    height: reply.height,
                    key: key
                )
                guard lock.withLock({ live.insert(animation).inserted }) else { return .failure(.invalidReply) }
                guard hasTerminalFailure(key) else { return .success(animation) }
                close(animation)
                return .failure(.invalidRequest)
            })
        }
    }

    @discardableResult
    public func renderBytes(_ animation: LottieIsolatedAnimation, _ batch: LottieFrameBatch, colors: [LottieColorValue] = [],
                            completion: @escaping Completion<(Data, TimeInterval)>) -> () -> Void {
        let deadline = ProcessInfo.processInfo.systemUptime + Self.timeout
        let item = WaitingFrames(animation: animation, bytes: batch.byteCount, start: { [self] isLive, slot in
            guard isLive, batch.fits(start: animation.start, end: animation.end), self.isLive(animation) else {
                if isLive { self.startFrames(freeing: batch.byteCount) }
                return completion(.failure(.invalidRequest))
            }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            let payload = LottiePayload.render(id: animation.id, batch: batch, colors: colors)
            let handle = submit(payload, key: animation.key, while: "drawing it", timeout: remaining) { [self] result in
                if case .failure(.rejected(.malformedInput)) = result {
                    lock.withLock { _ = live.remove(animation) }
                }
                self.startFrames(freeing: batch.byteCount)
                completion(result.flatMap { body in
                    guard let duration = LottieRenderReply.duration(body, frameBytes: batch.byteCount) else {
                        return .failure(.invalidReply)
                    }
                    return .success((body.prefix(batch.byteCount), duration))
                })
            }
            let cancelled = lock.withLock { () -> Bool in
                slot.handle = handle
                return slot.isCancelled
            }
            if cancelled { handle?.cancel() }
        }, cancelled: { completion(.failure(.cancelled)) })
        startFrames(freeing: 0, adding: item)
        return { [self] in cancelWaiting(item) }
    }

    private func cancelWaiting(_ item: WaitingFrames) {
        let (wasWaiting, handle) = lock.withLock { () -> (Bool, IsolatedRequestHandle?) in
            guard !item.isCancelled else { return (false, nil) }
            item.isCancelled = true
            if let index = waiting.firstIndex(where: { $0 === item }) {
                waiting.remove(at: index)
                return (true, nil)
            }
            return (false, item.handle)
        }
        if wasWaiting { item.cancelled() } else { handle?.cancel() }
    }

    private func startFrames(freeing bytes: Int, adding added: WaitingFrames? = nil) {
        let ready = lock.withLock { () -> [(WaitingFrames, Bool)] in
            frameBytes -= bytes
            if let added { waiting.append(added) }
            var ready: [(WaitingFrames, Bool)] = []
            for next in waiting {
                let isLive = live.contains(next.animation)
                guard !isLive || frameBytes == 0 || frameBytes + next.bytes <= Self.maximumFrameBytesInFlight else { break }
                if isLive { frameBytes += next.bytes }
                ready.append((next, isLive))
            }
            waiting.removeFirst(ready.count)
            return ready
        }
        ready.forEach { $0.0.start($0.1, $0.0) }
    }

    public func close(_ animation: LottieIsolatedAnimation, completion: @escaping Completion<Void> = { _ in }) {
        guard lock.withLock({ live.remove(animation) }) != nil else { return completion(.failure(.invalidRequest)) }
        submit(.close(id: animation.id), key: animation.key, while: "closing it") { completion($0.map { _ in }) }
    }

    @discardableResult
    private func submit(_ payload: LottiePayload, key: Int? = nil, while activity: String = "",
                        timeout: TimeInterval = LottieIsolatedClient.timeout, completion: @escaping Completion<Data>) -> IsolatedRequestHandle? {
        guard let body = payload.encode() else {
            completion(.failure(.invalidRequest))
            return nil
        }
        let service = self.service()
        lock.withLock {
            pending += 1
            if lease == nil { lease = makeLease(service) }
        }
        return service.submit(payload.operation.id, message: IsolatedMessage(body), timeout: timeout, priority: .current) { [self] result in
            if case let .failure(error) = result { failed(error, key, activity) }
            completion(result.map(\.data))
            let unused = lock.withLock { () -> IsolatedLease? in
                pending -= 1
                guard pending == 0, live.isEmpty else { return nil }
                defer { lease = nil }
                return lease
            }
            withExtendedLifetime(unused) {}
        }
    }

    private func failed(_ error: IsolatedServiceError, _ key: Int?, _ activity: String) {
        let losses = lock.withLock { () -> Int in
            switch error {
            case .connectionLost, .crashed, .timeLimitExceeded, .invalidReply, .protocolViolation, .unavailable: live = []
            default: break
            }
            return self.losses
        }
        guard let key else { return }
        let kind: UInt8
        switch error {
        case .crashed, .timeLimitExceeded, .invalidReply: kind = 1
        case .connectionLost, .protocolViolation: kind = 2
        default: return
        }
        _ = policyEmit(6, key, kind: kind) {
            $0.put(Int64(losses))
            $0.put(clock())
            $0.put(activity)
        }
    }

    private func makeLease(_ service: IsolatedService) -> IsolatedLease {
        service.lease { [weak self, weak service] in
            let spent = service.flatMap { self?.lost($0) }
            withExtendedLifetime(spent) {}
        }
    }

    private func lost(_ service: IsolatedService) -> IsolatedLease? {
        lock.withLock {
            losses += 1
            live = []
            defer { lease = pending > 0 ? makeLease(service) : nil }
            return lease
        }
    }

    private func policyQuery(_ op: UInt8, _ key: Int, _ now: TimeInterval? = nil) -> Int64 {
        policyStep(op, key) { if let now { $0.put(now) } }.flatMap { IsolatedReader.read(Data($0), { try $0.integer() }) } ?? 0
    }

    private func policyStep(_ op: UInt8, _ key: Int, kind: UInt8? = nil, _ fill: (inout IsolatedWriter) -> Void) -> [UInt8]? {
        guard policyHandle != 0 else { return nil }
        let input = Array(IsolatedWriter.write {
            $0.put(op)
            if let kind { $0.put(kind) }
            $0.put(Int64(key))
            fill(&$0)
        })
        return telegram_render_policy_step(policyHandle, input, input.count).bytes
    }

    private func policyEmit(_ op: UInt8, _ key: Int, kind: UInt8? = nil, _ fill: (inout IsolatedWriter) -> Void) -> Bool {
        guard let bytes = policyStep(op, key, kind: kind, fill),
              let text = IsolatedReader.read(Data(bytes), { r in try r.bool() ? try r.string(maximum: 4096) : nil }) ?? nil else { return false }
        log?(text)
        return true
    }
}
