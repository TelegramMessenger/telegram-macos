import Foundation

public final class PortableSampleRequests {
    private let lock = NSLock()
    private var request: (queue: DispatchQueue, block: () -> Void)?
    private var turn = 0
    private var isScheduled = false
    private var flushes = 0
    private var running: [ObjectIdentifier: Int] = [:]

    public init() {}

    public var isOutdated: Bool {
        lock.withLock { running[ObjectIdentifier(Thread.current)].map { $0 != flushes } ?? false }
    }

    public func flushed() {
        lock.withLock {
            flushes += 1
            let thread = ObjectIdentifier(Thread.current)
            if running[thread] != nil { running[thread] = flushes }
        }
    }

    public func request(on queue: DispatchQueue, using block: @escaping () -> Void) {
        lock.withLock {
            request = (queue, block)
            turn += 1
            isScheduled = false
        }
    }

    public func stop() {
        let dropped = lock.withLock {
            turn += 1
            isScheduled = false
            defer { request = nil }
            return request
        }
        withExtendedLifetime(dropped) {}
    }

    public func ask(while isReady: () -> Bool) {
        guard isReady() else { return }
        let due: (queue: DispatchQueue, turn: Int)? = lock.withLock {
            guard let request, !isScheduled else { return nil }
            isScheduled = true
            return (request.queue, turn)
        }
        guard let due else { return }
        due.queue.async { [weak self] in
            self?.run(due.turn)
        }
    }

    private func run(_ asked: Int) {
        let thread = ObjectIdentifier(Thread.current)
        let block: (() -> Void)? = lock.withLock {
            guard turn == asked, let request else { return nil }
            isScheduled = false
            running[thread] = flushes
            return request.block
        }
        guard let block else { return }
        block()
        lock.withLock { running[thread] = nil }
    }
}
