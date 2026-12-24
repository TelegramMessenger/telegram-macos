import Foundation

package final class WebAppBiometricOperation {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var pending: UInt64?

    package init() {}

    package func begin() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        guard pending == nil else { return nil }
        generation &+= 1
        pending = generation
        return generation
    }

    package func isCurrent(_ operation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending == operation
    }

    package func finish(_ operation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard pending == operation else { return false }
        pending = nil
        return true
    }

    package func cancel() {
        lock.lock()
        defer { lock.unlock() }
        pending = nil
    }
}
