@_exported import CTelegramRust

public extension TelegramRustAnswer {
    var object: UInt64? { state == TELEGRAM_RUST_DONE ? id : nil }

    var bytes: [UInt8]? {
        guard let object else { return nil }
        defer { _ = loom_bridge_free(object) }
        var bytes = [UInt8](repeating: 0, count: length)
        return loom_bridge_read(object, &bytes, length) ? bytes : nil
    }

    var lines: [[String]] {
        (bytes ?? []).split(separator: 0xFE).map { line in
            line.split(separator: 0xFF, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}

public func telegramRustFields(_ values: [String?]) -> [UInt8] {
    var input: [UInt8] = []
    for value in values { telegramRustAppend(value, to: &input) }
    return input
}

public func telegramRustAppend(_ value: String?, to input: inout [UInt8]) {
    if let value { input += value.utf8 } else { input.append(0xFE) }
    input.append(0xFF)
}
