import Foundation

public final class DesktopObservers<State, Event: Equatable> {
    private let lock = NSLock()
    private var state: State
    private var observers: [UInt64: (event: Event, handler: () -> Void)] = [:]
    private var lastID: UInt64 = 0

    public init(_ state: State) { self.state = state }

    public func read<Value>(_ body: (State) -> Value) -> Value { lock.withLock { body(state) } }

    public func observe(_ event: Event, _ handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64 = lock.withLock {
            lastID += 1
            observers[lastID] = (event, handler)
            return lastID
        }
        return PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            let removed = self.lock.withLock { self.observers.removeValue(forKey: id) }
            withExtendedLifetime(removed) {}
        }
    }

    public func change(_ body: (inout State) -> [Event]) -> [UInt64] {
        lock.withLock {
            body(&state).flatMap { event in observers.filter { $0.value.event == event }.keys.sorted() }
        }
    }

    public func notify(_ ids: [UInt64]) {
        ids.forEach { id in lock.withLock { observers[id]?.handler }?() }
    }
}
