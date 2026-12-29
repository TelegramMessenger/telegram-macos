import Foundation
import TelegramRust

public enum ExportPassword {
    public static func secureRandomBytes(_ count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: count)
        var index = 0
        while index < count {
            var value = generator.next()
            for _ in 0 ..< 8 where index < count {
                bytes[index] = UInt8(truncatingIfNeeded: value)
                value >>= 8
                index += 1
            }
        }
        return bytes
    }

    public static func generate() throws -> String {
        let pool = try secureRandomBytes(4096)
        if let bytes = telegram_export_new_password(0, pool, pool.count).bytes {
            return String(decoding: bytes, as: UTF8.self)
        }
        throw ExportArchiveError.randomUnavailable(-1)
    }
}
