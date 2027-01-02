import Foundation
import TelegramRust

public struct DocumentMarkdownArticle {
    public let message: Data
    public let bytes: [UInt8]

    public init?(message: Data, refusing links: [String] = []) {
        var input: [UInt8] = []
        for link in links {
            guard link.utf8.count <= UInt32.max else { return nil }
            input.append(counted: link.utf8)
        }
        let tableBytes = input.count
        input += message
        guard let bytes = telegram_markdown_article(UInt64(tableBytes), input, input.count).bytes else { return nil }
        self.message = message
        self.bytes = bytes
    }
}
