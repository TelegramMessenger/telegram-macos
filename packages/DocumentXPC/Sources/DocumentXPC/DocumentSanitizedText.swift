import Foundation

public enum DocumentTextPolicy {
    public static let maximumInputBytes = 2_097_152
    public static let maximumTextUnits = 400_000
    public static let maximumRuns = 20_000

    public static func safeLink(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 8192,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }),
              let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https", "tg"].contains(scheme) else { return nil }
        if scheme != "tg", url.host?.isEmpty != false { return nil }
        return value
    }
}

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

extension DocumentAttributedText {
    public var isSanitized: Bool {
        isValid && text.utf16.count <= DocumentTextPolicy.maximumTextUnits && !text.contains("\u{fffc}") && runs.count <= DocumentTextPolicy.maximumRuns && runs.allSatisfy {
            $0.attachment == nil && ($0.link == nil || DocumentTextPolicy.safeLink($0.link) != nil)
        }
    }
}
