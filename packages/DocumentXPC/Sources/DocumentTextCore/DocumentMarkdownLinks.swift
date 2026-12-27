import TelegramRust

enum DocumentMarkdownLinks {
    static func encoded(_ written: [UInt8]) -> String {
        guard let raw = telegram_document_text_encode_link(0, written, written.count).bytes else { return "" }
        return String(decoding: raw, as: UTF8.self)
    }
}
