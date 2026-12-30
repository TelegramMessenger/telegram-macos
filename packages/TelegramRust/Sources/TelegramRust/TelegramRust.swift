@_exported import CTelegramRust

public extension TelegramRustAnswer {
    var object: UInt64? { state == TELEGRAM_RUST_DONE ? id : nil }

    var bytes: [UInt8]? {
        guard let object else { return nil }
        defer { _ = loom_bridge_free(object) }
        var bytes = [UInt8](repeating: 0, count: length)
        return loom_bridge_read(object, &bytes, length) ? bytes : nil
    }
}

public extension [UInt8] {
    @inlinable mutating func append<Word: FixedWidthInteger>(littleEndian word: Word) {
        for shift in stride(from: 0, to: Word.bitWidth, by: 8) { append(UInt8(truncatingIfNeeded: word >> shift)) }
    }
}
