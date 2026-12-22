import Foundation

public final class MediaDecodeOpenCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var handler: (() -> Void)?

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let action = handler
        handler = nil
        lock.unlock()
        action?()
    }

    func register(_ action: (() -> Void)?) {
        lock.lock()
        if cancelled {
            lock.unlock()
            action?()
            return
        }
        let previous = handler
        handler = action
        lock.unlock()
        withExtendedLifetime(previous) {}
    }
}

public final class MediaDecodeRequest {
    private let cancellation = MediaDecodeOpenCancellation()

    public init() {}

    public var isCancelled: Bool { cancellation.isCancelled }
    public func cancel() { cancellation.cancel() }
    func onCancel(_ action: @escaping () -> Void) { cancellation.register(action) }
    func finish() { cancellation.register(nil) }
}

public protocol MediaDecodeInputLifecycle: AnyObject {
    func cancelPendingReads()
}

enum MediaDecodeInputRecovery {
    static func cancelPendingReads<Input: AnyObject>(_ inputs: [Input]) {
        var cancelled = Set<ObjectIdentifier>()
        for input in inputs {
            guard let lifecycle = input as? MediaDecodeInputLifecycle,
                  cancelled.insert(ObjectIdentifier(lifecycle)).inserted else { continue }
            lifecycle.cancelPendingReads()
        }
    }
}
