import Foundation
import ImageDecodeValidation
import TelegramRust

public final class ImageDecodeOutputBudget {
    private let lock = NSLock()
    private let maximumBytes: Int
    private var bytes = 0

    public init(maximumBytes: Int = ImageDecodeLimits.maximumPendingBytes) {
        self.maximumBytes = maximumBytes
    }

    public static func allocationBytes(rowBytes: Int, height: Int, alignment: Int) -> Int? {
        var layout = SIMD4<Int64>(Int64(rowBytes), Int64(height), Int64(alignment), 0)
        var bytes: Int64 = 0
        guard telegram_image_wire_decode_reply(3, &layout, 24, &bytes, 8) == TELEGRAM_RUST_DONE else { return nil }
        return Int(bytes)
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
