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

    package var isOpen: Bool { lock.withLock { open } }

    package func begin() -> UUID? {
        lock.withLock {
            guard open, pending == nil else { return nil }
            pending = UUID()
            return pending
        }
    }

    package func isCurrent(_ id: UUID) -> Bool { lock.withLock { open && pending == id } }

    @discardableResult
    package func markPaying(_ id: UUID) -> Bool {
        lock.withLock {
            guard open, pending == id else { return false }
            paying = true
            return true
        }
    }

    @discardableResult
    package func finish(_ id: UUID, paid: Bool = false) -> Bool {
        lock.withLock {
            guard pending == id else { return false }
            (pending, paying) = (nil, false)
            if paid { open = false }
            return true
        }
    }

    @discardableResult
    package func close() -> StarPurchaseSessionClose {
        lock.withLock {
            guard open else { return .alreadyClosed }
            open = false
            if pending != nil, paying { return .detached }
            pending = nil
            return .cancelled
        }
    }
}
