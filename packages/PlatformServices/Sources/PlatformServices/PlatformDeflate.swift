import TelegramRust

public enum PlatformDeflate {
    public static func compress(_ bytes: [UInt8], stores: Bool = false, isRaw: Bool = false) -> [UInt8]? {
        let flags: UInt64 = (stores ? 1 : 0) | (isRaw ? 2 : 0)
        return telegram_deflate(flags, bytes, bytes.count).bytes
    }
}
