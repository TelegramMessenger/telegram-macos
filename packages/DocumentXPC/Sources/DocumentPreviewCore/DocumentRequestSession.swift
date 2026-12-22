import Foundation

public final class DocumentRequestLane {
    private static let maximumPending = 15
    private let lock = NSLock()
    private var running = false
    private var pending: [(DispatchQueue, () -> Void)] = []

    public init() {}

    func submit(on queue: DispatchQueue, _ operation: @escaping () -> Void) -> Bool {
        lock.lock()
        if running {
            guard pending.count < Self.maximumPending else { lock.unlock(); return false }
            pending.append((queue, operation))
            lock.unlock()
        } else {
            running = true
            lock.unlock()
            queue.async(execute: operation)
        }
        return true
    }

    func finish() {
        lock.lock()
        let next: (DispatchQueue, () -> Void)?
        if pending.isEmpty {
            running = false
            next = nil
        } else {
            next = pending.removeFirst()
        }
        lock.unlock()
        if let (queue, operation) = next { queue.async(execute: operation) }
    }
}

public final class DocumentRequestSession {
    private let lock = NSLock()
    private var active: Int64?
    private var cancelled = false
    private var invalidated = false
    private var cancellation: (() -> Void)?

    public init() {}

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public var isIdle: Bool { locked { active == nil && !invalidated } }
    public var isInvalidated: Bool { locked { invalidated } }

    public func isActive(_ request: Int64) -> Bool {
        locked { active == request && !cancelled && !invalidated }
    }

    public func begin(_ request: Int64) -> Bool {
        locked {
            guard active == nil, !invalidated else { return false }
            active = request
            cancelled = false
            return true
        }
    }

    public func run<T>(in lane: DocumentRequestLane, on queue: DispatchQueue, discarded: @escaping () -> Void = {}, body: @escaping () -> T?, reply: @escaping (T?) -> Void) {
        let admitted = lane.submit(on: queue) { [self] in
            let result = locked { !cancelled && !invalidated } ? body() : nil
            let deliver: Bool = locked {
                let deliver = !cancelled && !invalidated
                if !deliver { discarded() }
                active = nil
                cancellation = nil
                return deliver
            }
            lane.finish()
            reply(deliver ? result : nil)
        }
        if !admitted {
            locked { active = nil }
            reply(nil)
        }
    }

    public func register(_ cancellation: (() -> Void)?) {
        let cancel: Bool = locked {
            self.cancellation = cancellation
            return cancelled || invalidated
        }
        if cancel { cancellation?() }
    }

    public func cancel(_ request: Int64) {
        let cancellation: (() -> Void)? = locked {
            guard active == request else { return nil }
            cancelled = true
            return self.cancellation
        }
        cancellation?()
    }

    public func invalidate() {
        let cancellation: (() -> Void)? = locked {
            invalidated = true
            cancelled = true
            return self.cancellation
        }
        cancellation?()
    }
}
