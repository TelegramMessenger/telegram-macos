import DocumentContactCore
import DocumentMessages
import DocumentRecords
import DocumentTextCore
import Foundation

public struct DocumentImporter {
    private let formatPhone: (String) -> String?

    public init(formatPhone: @escaping (String) -> String?) {
        self.formatPhone = formatPhone
    }

    public func reply(to data: Data) -> Data {
        DocumentImportRequest(data).map(reply)?.encode() ?? DocumentImportReply.rejected.encode()
    }

    public func reply(to request: DocumentImportRequest) -> DocumentImportReply {
        guard request.isValid else { return .rejected }
        switch request {
        case let .text(data, format, lockdown) where format.isInlineMarkdown:
            return Self.inlineMarkdown(data, format: format, lockdown: lockdown).map(DocumentImportReply.inlineMarkdown) ?? .rejected
        case let .text(data, format, _) where format.sourceFormat == .html:
            return DocumentHTMLParser.importText(data: data, sanitized: format.isSanitized).map(DocumentImportReply.text) ?? .rejected
        case let .text(data, format, _) where format.sourceFormat == .rtf:
            return DocumentRTFParser.importText(data: data, sanitized: format.isSanitized).map(DocumentImportReply.text) ?? .rejected
        case let .text(data, .sanitizedRTFD, _):
            guard let rtf = try? Self.flatRTFDText(data) else { return .rejected }
            return DocumentRTFParser.importText(data: rtf, sanitized: true).map(DocumentImportReply.text) ?? .rejected
        case .text:
            return .rejected
        case let .contact(data):
            return DocumentVCardParser.contact(data, formatPhone: formatPhone).map(DocumentImportReply.contact) ?? .rejected
        }
    }

    private static func flatRTFDText(_ data: Data) throws -> Data? {
        var reader = DocumentWireReader(data: data, offset: 4)
        guard data.starts(with: "rtfd".utf8), try reader.integer() == 0, try reader.integer() == 3 else { return nil }
        let count = try reader.integer()
        guard count > 0, count <= (data.count - reader.offset) / 8 else { return nil }
        var document: Int?
        for index in 0 ..< count {
            let name = try reader.content(limit: data.count)
            guard !name.isEmpty else { return nil }
            if name.elementsEqual("TXT.rtf".utf8) {
                guard document == nil else { return nil }
                document = index
            }
        }
        guard let document else { return nil }

        var start = reader.offset + 4 * count
        var text: Data?
        for index in 0 ..< count {
            let length = try reader.integer()
            guard length > 0, length <= data.count - start else { return nil }
            if index == document {
                let first = data.startIndex + start
                text = data[first ..< first + length]
            }
            start += length
        }
        guard start == data.count, let text else { return nil }

        var file = DocumentWireReader(data: text, offset: 0)
        guard try file.integer() == 1 else { return nil }
        var size = try file.integer()
        if size == 0x8000_0000 {
            size = try file.integer()
            _ = try file.content(limit: text.count)
        }
        guard size == text.count - file.offset else { return nil }
        return text.suffix(size)
    }

    public static func inlineMarkdown(_ data: Data, format: DocumentTextFormat, lockdown: DocumentMarkdownLockdown? = nil) -> DocumentInlineMarkdown? {
        guard format.isInlineMarkdown else { return nil }
        return DocumentInlineMarkdownParser.parse(data: data, arriving: format == .streamingMarkdown, display: format != .outgoingMarkdown, lockdown: lockdown)
    }
}
