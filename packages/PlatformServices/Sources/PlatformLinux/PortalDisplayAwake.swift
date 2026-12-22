import Foundation
import PlatformServices

public protocol PortalInhibitBus: AnyObject {
    func inhibitIdle(token: String, reason: String, reply: @escaping (_ handle: String?) -> Void)
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
    func close(handle: String)
}

public final class PortalDisplayAwake {
    private let bus: PortalInhibitBus

    public init(bus: PortalInhibitBus) { self.bus = bus }

    public func request(reason: String) -> PlatformObservation {
        let request = PortalInhibitRequest(bus: bus, reason: reason)
        request.start()
        return PlatformBlockObservation { request.cancel() }
    }
}

private final class PortalInhibitRequest {
    private enum State: Equatable {
        case idle
        case asking(token: String)
        case held(handle: String)
        case cancelled
    }

    private let bus: PortalInhibitBus
    private let reason: String
    private let lock = NSLock()
    private var state = State.idle
    private var loss: PlatformObservation?

    init(bus: PortalInhibitBus, reason: String) {
        self.bus = bus
        self.reason = reason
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
        ask { if case .held = $0 { return true } else { return false } }
    }

    private func ask(when isReady: (State) -> Bool) {
        let token = "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let isAsking: Bool = lock.withLock {
            guard isReady(state) else { return false }
            state = .asking(token: token)
            return true
        }
        guard isAsking else { return }
        bus.inhibitIdle(token: token, reason: reason) { [weak self, weak bus] handle in
            let isKept = self?.receive(handle, for: token) ?? false
            if !isKept, let handle { bus?.close(handle: handle) }
        }
    }

    private func receive(_ handle: String?, for token: String) -> Bool {
        lock.withLock {
            guard state == .asking(token: token) else { return false }
            state = handle.map { .held(handle: $0) } ?? .idle
            return true
        }
    }
}
