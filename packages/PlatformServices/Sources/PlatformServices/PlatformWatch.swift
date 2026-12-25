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
        guard let request = beginRequest() else { return }
        read { [weak self, queue] value in
            queue.async { [weak self] in self?.deliver(value, for: request) }
        }
    }

    package func refreshOnQueue(_ read: @escaping () -> Value?) {
        guard let request = beginRequest() else { return }
        queue.async { [weak self] in
            guard let self, self.lock.withLock({ self.handler != nil && self.lastRequest == request }),
                  let value = read() else { return }
            self.deliver(value, for: request)
        }
    }

    package static func observeOnQueue(on queue: DispatchQueue, read: @escaping () -> Value?, follow: (@escaping () -> Void) -> PlatformObservation,
                                       _ handler: @escaping (Value) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: handler)
        let refresh: () -> Void = { [weak watch] in watch?.refreshOnQueue(read) }
        watch.follow(follow(refresh)); refresh()
        return watch
    }

    package static func observeChanges(on queue: DispatchQueue, read: @escaping (@escaping (Value) -> Void) -> Void,
                                       readFirst: Bool = false, follow: (@escaping () -> Void) -> PlatformObservation,
                                       _ handler: @escaping () -> Void) -> PlatformObservation {
        var isKnown = false
        let watch = PlatformWatch(queue: queue) { _ in if isKnown { handler() }; isKnown = true }
        let refresh: () -> Void = { [weak watch] in watch?.refresh(read) }
        if readFirst { refresh() }
        watch.follow(follow(refresh))
        if !readFirst { refresh() }
        return watch
    }

    private func beginRequest() -> UInt64? {
        lock.withLock {
            guard handler != nil else { return nil }
            lastRequest += 1
            return lastRequest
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
