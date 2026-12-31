import TelegramRust

public enum PlatformDeflate {
    public static func compress(_ bytes: [UInt8], isRaw: Bool = false) -> [UInt8]? {
        telegram_deflate(isRaw ? 1 : 0, bytes, bytes.count).bytes
    }
}
