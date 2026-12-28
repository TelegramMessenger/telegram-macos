import DocumentContactCore
import DocumentRecords
import DocumentTextCore
import Foundation
import PhoneNumbers

public enum DocumentImporter {
    public static func text(_ data: Data, format: DocumentTextFormat) -> DocumentAttributedText? {
        switch format {
        case .html, .sanitizedHTML: return DocumentHTMLParser.importText(data: data, sanitized: format.isSanitized)
        case .rtf, .sanitizedRTF: return DocumentRTFParser.importText(data: data, sanitized: format.isSanitized)
        case .sanitizedRTFD: return DocumentRTFParser.importText(data: data, sanitized: true, flat: true)
        default: return nil
        }
    }

    public static func contact(_ data: Data) -> DocumentContact? {
        DocumentVCardParser.contact(data) { PhoneNumber($0)?.international ?? $0 }
    }

    public static func inlineMarkdown(_ data: Data, format: DocumentTextFormat, lockdown: DocumentMarkdownLockdown? = nil) -> DocumentInlineMarkdown? {
        guard format.isInlineMarkdown else { return nil }
        return DocumentInlineMarkdownParser.parse(data: data, arriving: format == .streamingMarkdown, display: format != .outgoingMarkdown, lockdown: lockdown)
    }
}
