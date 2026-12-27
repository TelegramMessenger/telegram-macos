import DocumentMessages
import Foundation
import TelegramRust

public struct DocumentMarkdownArticle {
    public let message: Data
    public let bytes: [UInt8]

    public init?(message: Data, refusing links: [String] = []) {
        var table = DocumentWireWriter(data: Data())
        for link in links { table.string(link) }
        var input = [UInt8](table.data)
        input += message
        guard let bytes = telegram_markdown_article(UInt64(table.data.count), input, input.count).bytes else { return nil }
        self.message = message
        self.bytes = bytes
    }
}
