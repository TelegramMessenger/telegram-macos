import Foundation
import ImageDecodeValidation

public final class ImageDecodeOutputBudget {
    private let lock = NSLock()
    private let maximumBytes: Int
    private var bytes = 0

    public init(maximumBytes: Int = ImageDecodeLimits.maximumPendingBytes) {
        self.maximumBytes = maximumBytes
    }

    public func reserve(bytes: Int) -> ImageDecodeServiceAdmission.Ticket? {
        guard reserveBytes(bytes) else { return nil }
        return ImageDecodeServiceAdmission.Ticket { [weak self] in
            self?.releaseBytes(bytes)
        }
    }

    public func reserveBytes(_ bytes: Int) -> Bool {
        lock.lock()
        guard bytes > 0, bytes <= maximumBytes - self.bytes else { lock.unlock(); return false }
        self.bytes += bytes
        lock.unlock()
        return true
    }

    public func releaseBytes(_ bytes: Int) {
        lock.lock()
        precondition(bytes > 0 && bytes <= self.bytes)
        self.bytes -= bytes
        lock.unlock()
    }
}
