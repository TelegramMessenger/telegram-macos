import Foundation
import TelegramRust

struct DocumentRTFCodePage {
    let number: Int
    private let upper: [UInt16]?
    private let openers: [UInt8]?

    init(_ requested: Int) {
        self.number = requested
        let bytes = telegram_encoding_page(UInt64(bitPattern: Int64(requested)), [], 0).bytes ?? []
        if bytes.count == 256 {
            upper = stride(from: 0, to: 256, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }
            openers = nil
        } else {
            upper = nil
            openers = bytes.count == 128 ? bytes : nil
        }
    }

    var isWide: Bool { upper == nil && openers != nil }

    func unit(_ byte: UInt8) -> UInt16 {
        guard byte >= 0x80 else { return UInt16(byte) }
        return upper?[Int(byte) - 0x80] ?? 0xfffd
    }

    func opensPair(_ byte: UInt8) -> Bool {
        guard byte >= 0x80, let openers else { return false }
        return openers[Int(byte) - 0x80] != 0
    }

    func units(_ bytes: [UInt8]) -> [UInt16] {
        guard let decoded = telegram_encoding_decode_page(UInt64(bitPattern: Int64(number)), bytes, bytes.count).bytes else { return [0xfffd] }
        return Array(String(decoding: decoded, as: UTF8.self).utf16)
    }

    static func forCharset(_ charset: Int) -> Int? {
        var raw = [UInt8](repeating: 0, count: 8)
        guard telegram_encoding_charset_page(UInt64(bitPattern: Int64(charset)), [], 0, &raw, 8) == TELEGRAM_RUST_DONE else { return nil }
        return Int(Int64(bitPattern: raw.enumerated().reduce(0) { $0 | UInt64($1.element) << ($1.offset * 8) }))
    }
}
