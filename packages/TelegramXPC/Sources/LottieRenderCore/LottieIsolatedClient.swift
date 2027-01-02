import Foundation
import PlatformServices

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
    public var log: ((String) -> Void)?
    weak var source: LottieFrameSource?
    private let service: () -> IsolatedService
    private let lock = NSLock()
    private var live: Set<LottieIsolatedAnimation> = []
    private var pending = 0
    private var frameBytes = 0
    private var waiting: [WaitingFrames] = []
    private var losses = 0
    private var lease: IsolatedLease?

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.lottieRender) }) {
        self.service = service
    }

    package static func policyKey(for input: Data) -> Int {
        var hasher = Hasher()
        hasher.combine(input)
        return hasher.finalize()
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
        guard options.isValid, let encoded = try? JSONEncoder().encode(options) else {
            completion(.failure(.invalidRequest))
            return nil
        }
        return submit(.open(input: input, options: encoded), key: key, while: "opening it") { [self] result in
            completion(result.flatMap { body in
                guard let animation = LottieIsolatedAnimation(body, key: key) else { return .failure(.invalidReply) }
                return lock.withLock { live.insert(animation).inserted } ? .success(animation) : .failure(.invalidReply)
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
        let service = self.service()
        lock.withLock {
            pending += 1
            if lease == nil { lease = makeLease(service) }
        }
        return service.submit(payload.operation.id, message: IsolatedMessage(payload.encode()), timeout: timeout, priority: .current) { [self] result in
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
        if let key { source?.blame(key, error, crash: losses, while: activity) }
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
}
