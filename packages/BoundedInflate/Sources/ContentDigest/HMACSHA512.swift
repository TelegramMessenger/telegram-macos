import TelegramRust

public enum HMACSHA512 {
    public static func authenticate(_ bytes: [UInt8], key: [UInt8]) -> [UInt8] {
        var input = key + bytes, code = [UInt8](repeating: 0, count: 64)
        defer { input.overwrite(with: 0) }
        guard telegram_hmac_sha512(UInt64(key.count), input, input.count, &code, code.count) == TELEGRAM_RUST_DONE else {
            preconditionFailure("HMAC-SHA-512 takes every key and message")
        }
        return code
    }
}
