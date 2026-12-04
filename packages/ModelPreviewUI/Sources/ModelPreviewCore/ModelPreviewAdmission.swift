import Foundation
import Darwin

public final class ModelPreviewAdmission {
    private let lock = NSLock()
    private let maximumRequests: Int
    private let maximumReplyBytes: Int
    private var requests = 0
    private var replyBytes = 0

    public init(maximumRequests: Int = ModelPreviewServiceInterface.maximumRequests, maximumReplyBytes: Int = ModelPreviewServiceInterface.maximumReplyBytes) {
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
        guard bytes >= 0, bytes <= maximumReplyBytes - replyBytes else { return false }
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
        private var replied = false
        private var released = false
        private var bytes = 0

        fileprivate init(_ owner: ModelPreviewAdmission) {
            self.owner = owner
        }

        func reserveReply(bytes count: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !replied, !released, bytes == 0, owner.retainReply(count) else { return false }
            bytes = count
            return true
        }

        public func reply(_ data: Data?, error: String?, maximumBytes: Int = ModelPreviewServiceInterface.maximumReplyBytesPerRequest) -> Result<Data, ModelPreviewRemoteError>? {
            lock.lock()
            defer { lock.unlock() }
            guard !replied, !released else { return nil }
            replied = true
            guard (error?.utf8.count ?? 0) <= ModelPreviewServiceInterface.maximumErrorBytes else { return .failure(.invalidPayload) }
            if let data = data {
                guard data.count <= min(maximumBytes, ModelPreviewServiceInterface.maximumReplyBytesPerRequest) else { return .failure(.invalidPayload) }
                if bytes == 0 {
                    guard owner.retainReply(data.count) else { return .failure(.busy) }
                    bytes = data.count
                } else if data.count != bytes {
                    return .failure(.invalidPayload)
                }
                return .success(data)
            }
            return error == "busy" ? .failure(.busy) : .failure(.service(error ?? ""))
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

public enum ModelPreviewFileDescriptor {
    public static func acceptable(_ descriptor: Int32, maximumSize: Int64) -> Bool {
        let flags = fcntl(descriptor, F_GETFL)
        var info = stat()
        return flags >= 0 && flags & O_ACCMODE == O_RDONLY
            && fstat(descriptor, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            && info.st_size > 0 && info.st_size <= maximumSize
    }
}
