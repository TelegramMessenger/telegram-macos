import Foundation
import PlatformServices

public protocol PortalInhibitBus: AnyObject {
    func inhibitIdle(token: String, reason: String, reply: @escaping (_ handle: String?) -> Void)
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
    func close(handle: String)
}

public final class PortalDisplayAwake {
    typealias Schedule = (TimeInterval, @escaping () -> Void) -> Void
    private let bus: PortalInhibitBus
    private let schedule: Schedule

    public convenience init(bus: PortalInhibitBus) {
        self.init(bus: bus) { delay, action in
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: DispatchWorkItem(block: action))
        }
    }

    init(bus: PortalInhibitBus, schedule: @escaping Schedule) {
        self.bus = bus
        self.schedule = schedule
    }

    public func request(reason: String) -> PlatformObservation {
        let request = PortalInhibitRequest(bus: bus, reason: reason, schedule: schedule)
        request.start()
        return PlatformBlockObservation { request.cancel() }
    }
}

private final class PortalInhibitRequest {
    private enum State: Equatable {
        case idle
        case asking(token: String)
        case waiting(token: String)
        case held(handle: String)
        case cancelled
    }

    private let bus: PortalInhibitBus
    private let reason: String
    private let schedule: PortalDisplayAwake.Schedule
    private let lock = NSLock()
    private var state = State.idle
    private var loss: PlatformObservation?

    init(bus: PortalInhibitBus, reason: String, schedule: @escaping PortalDisplayAwake.Schedule) {
        self.bus = bus
        self.reason = reason
        self.schedule = schedule
    }

    func start() {
        let loss = bus.onServiceLoss { [weak self] in self?.askAgain() }
        lock.withLock { self.loss = loss }
        ask { $0 == .idle }
    }

    func cancel() {
        let (previous, loss): (State, PlatformObservation?) = lock.withLock {
            defer { (state, self.loss) = (.cancelled, nil) }
            return (state, self.loss)
        }
        loss?.cancel()
        if case let .held(handle) = previous { bus.close(handle: handle) }
    }

    private func askAgain() {
        ask(canRetry: true) { if case .held = $0 { return true } else { return false } }
    }

    private func ask(canRetry: Bool = false, when isReady: (State) -> Bool) {
        let token = "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let isAsking: Bool = lock.withLock {
            guard isReady(state) else { return false }
            state = .asking(token: token)
            return true
        }
        guard isAsking else { return }
        bus.inhibitIdle(token: token, reason: reason) { [weak self, weak bus] handle in
            guard let self, self.receive(handle, for: token, canRetry: canRetry) else {
                if let handle { bus?.close(handle: handle) }
                return
            }
            if canRetry, handle == nil {
                self.schedule(1) { [weak self] in self?.ask { $0 == .waiting(token: token) } }
            }
        }
    }

    private func receive(_ handle: String?, for token: String, canRetry: Bool) -> Bool {
        lock.withLock {
            guard state == .asking(token: token) else { return false }
            state = handle.map { .held(handle: $0) } ?? (canRetry ? .waiting(token: token) : .idle)
            return true
        }
    }
}
