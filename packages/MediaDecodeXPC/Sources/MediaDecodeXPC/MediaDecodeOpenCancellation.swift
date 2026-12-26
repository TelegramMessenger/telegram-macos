import Foundation

public final class MediaDecodeOpenCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var handler: (() -> Void)?

    public init() {}

    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func cancel() {
        let action: (() -> Void)? = lock.withLock {
            cancelled = true
            defer { handler = nil }
            return handler
        }
        action?()
    }

    func register(_ action: (() -> Void)?) {
        let (isCancelled, previous): (Bool, (() -> Void)?) = lock.withLock {
            if cancelled { return (true, nil) }
            defer { handler = action }
            return (false, handler)
        }
        if isCancelled { action?() }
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
    static func cancelPendingReads(_ inputs: [AnyObject]) {
        var cancelled = Set<ObjectIdentifier>()
        for input in inputs {
            guard let lifecycle = input as? MediaDecodeInputLifecycle,
                  cancelled.insert(ObjectIdentifier(lifecycle)).inserted else { continue }
            lifecycle.cancelPendingReads()
        }
    }
}
