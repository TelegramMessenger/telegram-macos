import Foundation
import PlatformServices

public protocol FprintBus: AnyObject {
    func defaultDevice(reply: @escaping (_ device: String?) -> Void)
    func enrolledFingers(device: String, reply: @escaping (_ fingers: [String]) -> Void)
    func claim(device: String, reply: @escaping (_ accepted: Bool) -> Void)
    func startVerification(device: String, reply: @escaping (_ accepted: Bool) -> Void)
    func stopVerification(device: String, reply: @escaping () -> Void)
    func release(device: String, reply: @escaping () -> Void)
    func onStatus(device: String, _ handler: @escaping (_ result: String, _ done: Bool) -> Void) -> PlatformObservation
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class FprintUserVerification: PlatformUserVerification {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let attempts = 3
    public static let timeout: TimeInterval = 30

    private let bus: FprintBus
    private let schedule: Schedule
    private let deliver: (@escaping () -> Void) -> Void
    private let state: PlatformVerificationState<PlatformBiometry?>
    private let prompts = PlatformPromptQueue()

    public init(bus: FprintBus, schedule: @escaping Schedule = FprintUserVerification.scheduleOnBackgroundQueue, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.schedule = schedule
        self.deliver = deliver
        state = PlatformVerificationState(nil) { [weak bus] reply in
            bus?.defaultDevice { device in
                guard let device else { return reply(PlatformBiometry.none) }
                bus?.enrolledFingers(device: device) { reply(PlatformBiometry(kind: .fingerprint, isAvailable: !$0.isEmpty)) }
            }
        }
    }

    public static let scheduleOnBackgroundQueue: Schedule = PlatformBlockObservation.scheduleOnBackgroundQueue

    public var biometry: PlatformBiometry { state.current ?? .none }

    public var isAvailable: Bool { state.current?.isAvailable ?? true }

    public func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        let request = FprintRequest(bus: bus, schedule: schedule, deliver: deliver, completion: completion)
        guard method == .biometrics else {
            request.finish(.failure(.unavailable))
            return PlatformBlockObservation { request.cancel() }
        }
        request.limitTime()
        prompts.add(request.start)
        return PlatformBlockObservation { request.cancel() }
    }
}

private final class FprintRequest {
    private enum Phase {
        case waiting, idle, claiming, starting, verifying, stopping, closed
    }

    private let bus: FprintBus
    private let schedule: FprintUserVerification.Schedule
    private let prompt: PlatformPromptTurn<Result<Void, PlatformUserVerificationError>>
    private let lock = NSLock()
    private var phase = Phase.waiting
    private var restarts = false
    private var attempts = FprintUserVerification.attempts
    private var device = ""

    init(bus: FprintBus, schedule: @escaping FprintUserVerification.Schedule, deliver: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) {
        (self.bus, self.schedule) = (bus, schedule)
        prompt = PlatformPromptTurn(deliver: deliver, completion: completion)
    }

    func limitTime() {
        prompt.keep(schedule(FprintUserVerification.timeout) { [weak self] in self?.finish(.failure(.failed)) })
    }

    func start(_ turn: PlatformObservation) {
        guard prompt.begin(turn) else { return close() }
        let isOpen = lock.withLock {
            guard prompt.isOpen else { return false }
            phase = .idle
            return true
        }
        guard isOpen else { return close() }
        prompt.keep(bus.onServiceLoss { [weak self] in self?.lose() })
        bus.defaultDevice { [self] in found($0) }
    }

    func cancel() { prompt.cancel(afterCancel: { [self] _ in endActivePhase() }) }

    func finish(_ result: Result<Void, PlatformUserVerificationError>) {
        prompt.finish(result, afterCancel: { [self] _ in endActivePhase() })
    }

    private func endActivePhase() {
        let phase = lock.withLock { self.phase }
        if phase == .idle { close() }
        if phase == .verifying { stop() }
    }

    private func found(_ device: String?) {
        guard let device else {
            close()
            return finish(.failure(.unavailable))
        }
        let isOpen: Bool = lock.withLock {
            guard prompt.isOpen, phase == .idle else { return false }
            self.device = device
            phase = .claiming
            return true
        }
        guard isOpen else { return close() }
        bus.claim(device: device) { [self] in claimed($0) }
    }

    private func claimed(_ accepted: Bool) {
        guard accepted else {
            close()
            return finish(.failure(.unavailable))
        }
        prompt.keep(bus.onStatus(device: device) { [weak self] result, done in self?.update(result, done: done) })
        begin()
    }

    private func begin() {
        let isOpen: Bool = lock.withLock {
            guard phase != .closed, prompt.isOpen else { return false }
            restarts = false
            phase = .starting
            return true
        }
        guard isOpen else { return release() }
        bus.startVerification(device: device) { [self] in started($0) }
    }

    private func started(_ accepted: Bool) {
        guard accepted else {
            release()
            return finish(.failure(.unavailable))
        }
        let stops: Bool = lock.withLock {
            guard phase == .starting else { return false }
            phase = .verifying
            return !prompt.isOpen || restarts
        }
        if stops { stop() }
    }

    private func update(_ result: String, done: Bool) {
        guard lock.withLock({ !restarts && (phase == .starting || phase == .verifying) }) else { return }
        switch result {
        case "verify-match": finish(.success(()))
        case "verify-no-match": retry()
        case "verify-disconnected": finish(.failure(.unavailable))
        case "verify-retry-scan", "verify-swipe-too-short", "verify-finger-not-centered", "verify-remove-and-retry", "verify-too-fast": break
        default: if done || result == "verify-unknown-error" { finish(.failure(.failed)) }
        }
    }

    private func retry() {
        let next: (failed: Bool, stops: Bool) = lock.withLock {
            guard prompt.isOpen, !restarts, phase == .starting || phase == .verifying else { return (false, false) }
            attempts -= 1
            guard attempts > 0 else { return (true, false) }
            restarts = true
            return (false, phase == .verifying)
        }
        if next.failed { finish(.failure(.failed)) }
        if next.stops { stop() }
    }

    private func stop() {
        let stops: Bool = lock.withLock {
            guard phase == .verifying else { return false }
            phase = .stopping
            return true
        }
        guard stops else { return }
        bus.stopVerification(device: device) { [self] in begin() }
    }

    private func release() {
        guard lock.withLock({ phase != .closed }) else { return }
        bus.release(device: device) { [self] in close() }
    }

    private func lose() {
        close()
        finish(.failure(.unavailable))
    }

    private func close() {
        lock.withLock { phase = .closed }
        prompt.close()
    }
}
