import Foundation

/// How long chat preparation may block waiting for widgets to reach their exact height: a few
/// widgets per batch are worth waiting for, a long history is not (its rows take remembered
/// heights and update when their background boot finishes).
package enum TwidgetPrepareBudget {
    package static var window: TimeInterval = 0.25
    package static var perWindow: TimeInterval = 0.06
    private static let lock = NSLock()
    private static var windowStart: TimeInterval = 0
    private static var used: TimeInterval = 0

    package static func take(_ wanted: TimeInterval) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if now - windowStart > window {
            windowStart = now
            used = 0
        }
        return max(0, min(wanted, perWindow - used))
    }

    package static func spent(_ elapsed: TimeInterval) {
        lock.lock()
        used += elapsed
        lock.unlock()
    }
}
