import Foundation

public final class ModelPreviewAdmission {
    public static let maximumRequests = 8
    public static let maximumReplyBytesPerRequest = 128 << 20
    public static let maximumReplyBytes = 256 << 20

    private let lock = NSLock()
    private let maximumRequests: Int
    private let maximumReplyBytes: Int
    private var requests = 0
    private var replyBytes = 0

    public init(maximumRequests: Int = ModelPreviewAdmission.maximumRequests, maximumReplyBytes: Int = ModelPreviewAdmission.maximumReplyBytes) {
        self.maximumRequests = maximumRequests
        self.maximumReplyBytes = maximumReplyBytes
    }

    public func take() -> Ticket? {
        lock.lock()
        defer { lock.unlock() }
        guard requests < maximumRequests else { return nil }
        requests += 1
        return Ticket(self)
    }

    private func retainReply(_ bytes: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard bytes <= maximumReplyBytes - replyBytes else { return false }
        replyBytes += bytes
        return true
    }

    private func release(_ bytes: Int) {
        lock.lock()
        requests -= 1
        replyBytes -= bytes
        lock.unlock()
    }

    public final class Ticket {
        private let owner: ModelPreviewAdmission
        private let lock = NSLock()
        private var released = false
        private var bytes = 0

        fileprivate init(_ owner: ModelPreviewAdmission) {
            self.owner = owner
        }

        public func reserve(_ count: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !released, bytes == 0, count > 0, count <= ModelPreviewAdmission.maximumReplyBytesPerRequest, owner.retainReply(count) else { return false }
            bytes = count
            return true
        }

        public func finish() {
            lock.lock()
            guard !released else { lock.unlock(); return }
            released = true
            let bytes = self.bytes
            lock.unlock()
            owner.release(bytes)
        }

        deinit { finish() }
    }
}
