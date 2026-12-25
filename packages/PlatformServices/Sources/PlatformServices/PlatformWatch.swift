import Foundation

public final class PlatformWatch<Value: Equatable>: PlatformObservation {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var handler: ((Value) -> Void)?
    private var changes: PlatformObservation?
    private var value: Value?
    private var lastRequest: UInt64 = 0

    public init(queue: DispatchQueue, handler: @escaping (Value) -> Void) {
        self.queue = queue
        self.handler = handler
    }

    deinit { cancel() }

    public func follow(_ changes: PlatformObservation) {
        let unused: PlatformObservation? = lock.withLock {
            guard handler != nil else { return changes }
            defer { self.changes = changes }
            return self.changes
        }
        unused?.cancel()
    }

    public func refresh(_ read: (_ reply: @escaping (Value) -> Void) -> Void) {
        let request: UInt64? = lock.withLock {
            guard handler != nil else { return nil }
            lastRequest += 1
            return lastRequest
        }
        guard let request else { return }
        read { [weak self, queue] value in
            queue.async { [weak self] in self?.deliver(value, for: request) }
        }
    }

    public func cancel() {
        let stopped = lock.withLock {
            defer { (changes, handler) = (nil, nil) }
            return (changes: changes, handler: handler)
        }
        withExtendedLifetime(stopped.handler) { stopped.changes?.cancel() }
    }

    private func deliver(_ value: Value, for request: UInt64) {
        let handler: ((Value) -> Void)? = lock.withLock {
            guard request == lastRequest, value != self.value else { return nil }
            self.value = value
            return self.handler
        }
        handler?(value)
    }
}
