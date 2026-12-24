import Foundation

public final class DocumentCancellation {
    public init() {}
    private let lock = NSLock()
    private var cancelled = false
    private var action: (() -> Void)?

    public func cancel() {
        lock.lock()
        cancelled = true
        let action = self.action
        self.action = nil
        lock.unlock()
        action?()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func install(_ action: @escaping () -> Void) {
        lock.lock()
        let cancelled = self.cancelled
        if !cancelled { self.action = action }
        lock.unlock()
        if cancelled { action() }
    }
}
