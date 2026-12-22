extension DocumentTextFormat {
    public var isSanitized: Bool {
        switch self {
        case .sanitizedRTF, .sanitizedRTFD, .sanitizedHTML, .sanitizedMarkdown: return true
        default: return false
        }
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
