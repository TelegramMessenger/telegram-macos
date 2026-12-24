import Foundation

package enum StarPurchaseSessionClose: Equatable {
    case cancelled
    case detached
    case alreadyClosed
}

package final class StarPurchaseSession {
    private let lock = NSLock()
    private var open = true
    private var pending: UUID?
    private var paying = false

    package init() {}

    package var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return open
    }

    package func begin() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard open, pending == nil else { return nil }
        let id = UUID()
        pending = id
        return id
    }

    package func isCurrent(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return open && pending == id
    }

    @discardableResult
    package func markPaying(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard open, pending == id else { return false }
        paying = true
        return true
    }

    @discardableResult
    package func finish(_ id: UUID, paid: Bool = false) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard pending == id else { return false }
        pending = nil
        paying = false
        if paid { open = false }
        return true
    }

    @discardableResult
    package func close() -> StarPurchaseSessionClose {
        lock.lock()
        defer { lock.unlock() }
        guard open else { return .alreadyClosed }
        open = false
        if pending != nil, paying {
            return .detached
        }
        pending = nil
        return .cancelled
    }
}
