import Foundation
import TelegramRust

public enum DocumentMarkdownHTML {
    public struct Block: Equatable {
        public let text: String
        public let code: Bool
    }

    public static func blocks(_ html: String) -> [Block] {
        decodeBlocks(Array(html.utf8))
    }

    private static func decodeBlocks(_ bytes: [UInt8]) -> [Block] {
        guard let raw = telegram_document_text_html_blocks(0, bytes, bytes.count).bytes else { return [] }
        var reader = DocumentTextBytes(bytes: raw)
        guard let count = reader.u32() else { return [] }
        var result: [Block] = []
        result.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let isCode = reader.u8(), let textBytes = reader.slice() else { return [] }
            result.append(Block(text: String(decoding: textBytes, as: UTF8.self), code: isCode != 0))
        }
        return result
    }
}
