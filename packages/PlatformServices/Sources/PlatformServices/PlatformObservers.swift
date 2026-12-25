import Foundation

public final class PlatformObservers {
    private let lock = NSLock()
    private var handlers: [UUID: () -> Void] = [:]

    public init() {}

    public func add(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        lock.withLock { handlers[id] = handler }
        return PlatformBlockObservation { [self] in
            let removed = lock.withLock { handlers.removeValue(forKey: id) }
            withExtendedLifetime(removed) {}
        }
    }

    public func notify() { lock.withLock { Array(handlers.keys) }.forEach { id in lock.withLock { handlers[id] }?() } }
}
