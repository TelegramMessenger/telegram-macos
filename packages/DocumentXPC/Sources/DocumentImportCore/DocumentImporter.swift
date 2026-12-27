import DocumentContactCore
import DocumentMessages
import DocumentRecords
import DocumentTextCore
import Foundation
import PhoneNumbers

public enum DocumentImporter {
    public static func text(_ data: Data, format: DocumentTextFormat) -> DocumentAttributedText? {
        switch format {
        case .html, .sanitizedHTML: return DocumentHTMLParser.importText(data: data, sanitized: format.isSanitized)
        case .rtf, .sanitizedRTF: return DocumentRTFParser.importText(data: data, sanitized: format.isSanitized)
        case .sanitizedRTFD: return (try? flatRTFDText(data)).flatMap { DocumentRTFParser.importText(data: $0, sanitized: true) }
        default: return nil
        }
    }

    public static func contact(_ data: Data) -> DocumentContact? {
        DocumentVCardParser.contact(data) { PhoneNumber($0)?.international ?? $0 }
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
