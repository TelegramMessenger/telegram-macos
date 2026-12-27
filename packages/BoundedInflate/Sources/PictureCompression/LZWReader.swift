import TelegramRust

public enum LZWReader {
    public static func expand(_ source: [UInt8], in range: Range<Int>, size: Int, isReversed: Bool = false, growsEarly: Bool = true, isCancelled: () -> Bool) -> [UInt8] {
        guard size > 0, range.lowerBound >= 0, range.upperBound <= source.count, range.lowerBound <= range.upperBound else { return [] }
        let flags: UInt64 = (isReversed ? 1 : 0) | (growsEarly ? 2 : 0)
        let input = stride(from: 0, to: 64, by: 8).map { UInt8(truncatingIfNeeded: size >> $0) } + source[range]
        guard let fast = telegram_lzw_expand(flags, input, input.count).bytes, let tag = fast.first else { return [] }
        if tag == 0 { return Array(fast.dropFirst()) }
        guard let session = telegram_lzw_open(flags, input, input.count).object else { return [] }
        defer { _ = loom_bridge_free(session) }
        var state: [UInt8] = [0]
        while telegram_lzw_step(session, [], 0, &state, 1) == TELEGRAM_RUST_DONE, state[0] != 0, !isCancelled() {}
        return telegram_lzw_take(session, [], 0).bytes ?? []
    }
}
