import TelegramRust

public extension PlatformPixels {
    static func averaged(_ pixels: [UInt8], from source: (width: Int, height: Int), to target: (width: Int, height: Int), rounded: Bool) -> [UInt8] {
        precondition(min(source.width, source.height, target.width, target.height) > 0 && pixels.count == source.width * source.height * 4)
        var result = [UInt8](repeating: 0, count: target.width * target.height * 4)
        let key = UInt64(source.width) | UInt64(target.width) << 31 | (rounded ? 1 << 62 : 0)
        precondition(telegram_picture_averaged(key, pixels, pixels.count, &result, result.count) == TELEGRAM_RUST_DONE)
        return result
    }
}
