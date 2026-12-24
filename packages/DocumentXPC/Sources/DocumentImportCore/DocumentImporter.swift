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
        case .text:
            return .rejected
        case let .contact(data):
            return DocumentVCardParser.contact(data, formatPhone: formatPhone).map(DocumentImportReply.contact) ?? .rejected
        }
    }

    public static func inlineMarkdown(_ data: Data, format: DocumentTextFormat, lockdown: DocumentMarkdownLockdown? = nil) -> DocumentInlineMarkdown? {
        guard format.isInlineMarkdown else { return nil }
        return DocumentInlineMarkdownParser.parse(data: data, arriving: format == .streamingMarkdown, display: format != .outgoingMarkdown, lockdown: lockdown)
    }
}
