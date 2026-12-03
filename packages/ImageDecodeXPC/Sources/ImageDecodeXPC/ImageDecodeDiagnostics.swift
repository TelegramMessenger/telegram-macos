#if DEBUG || LOOM_BENCH
import Foundation

public final class ImageDecodeDiagnostics {
    public struct Snapshot {
        public fileprivate(set) var replies = 0
        public fileprivate(set) var repliesOnMain = 0
        public fileprivate(set) var surfaceReplies = 0
        public fileprivate(set) var pixelReplies = 0
        public fileprivate(set) var maxReplyQueueDelay: TimeInterval = 0
        public fileprivate(set) var maxValidationDuration: TimeInterval = 0
    }

    private let lock = NSLock()
    private var current = Snapshot()

    public init() {}

    public func snapshot(reset: Bool = false) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let result = current
        if reset { current = Snapshot() }
        return result
    }

    func recordReply(surface: Bool, pixels: Bool) -> TimeInterval {
        let received = ProcessInfo.processInfo.systemUptime
        let onMain = Thread.isMainThread
        lock.lock()
        current.replies += 1
        if onMain { current.repliesOnMain += 1 }
        if surface { current.surfaceReplies += 1 }
        if pixels { current.pixelReplies += 1 }
        lock.unlock()
        return received
    }

    func recordQueueDelay(since received: TimeInterval) {
        let delay = ProcessInfo.processInfo.systemUptime - received
        lock.lock()
        current.maxReplyQueueDelay = max(current.maxReplyQueueDelay, delay)
        lock.unlock()
    }

    func recordValidationDuration(_ duration: TimeInterval) {
        lock.lock()
        current.maxValidationDuration = max(current.maxValidationDuration, duration)
        lock.unlock()
    }
}
#endif
