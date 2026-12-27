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
