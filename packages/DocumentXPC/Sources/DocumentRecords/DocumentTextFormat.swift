public enum DocumentTextFormat: Int32, Codable {
    case rtf = 1, rtfd, html, markdown
    case sanitizedRTF, sanitizedRTFD, sanitizedHTML, sanitizedMarkdown
    case inlineMarkdown, streamingMarkdown
    case preparedMarkdown
    case outgoingMarkdown
}

extension DocumentTextFormat {
    public var isSanitized: Bool {
        switch self {
        case .sanitizedRTF, .sanitizedRTFD, .sanitizedHTML, .sanitizedMarkdown: return true
        default: return false
        }
    }

    public var isInlineMarkdown: Bool {
        switch self {
        case .inlineMarkdown, .streamingMarkdown, .outgoingMarkdown: return true
        default: return false
        }
    }

    public var maximumBytes: Int {
        isSanitized || isInlineMarkdown ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes
    }

    public var sourceFormat: DocumentTextFormat {
        switch self {
        case .sanitizedRTF: return .rtf
        case .sanitizedRTFD: return .rtfd
        case .sanitizedHTML: return .html
        case .sanitizedMarkdown: return .markdown
        default: return self
        }
    }
}
