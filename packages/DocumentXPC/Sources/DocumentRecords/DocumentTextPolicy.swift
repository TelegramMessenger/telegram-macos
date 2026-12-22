import Foundation

public enum DocumentTextPolicy {
    public static let maximumInputBytes = 2_097_152
    public static let maximumTextUnits = 400_000
    public static let maximumRuns = 20_000
    public static let linkSeparators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    public static func safeLink(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 8192,
              !value.unicodeScalars.contains(where: linkSeparators.contains),
              let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https", "tg"].contains(scheme) else { return nil }
        if scheme != "tg", url.host?.isEmpty != false { return nil }
        return value
    }
}

extension DocumentAttributedText {
    public var isSanitized: Bool {
        isValid && text.utf16.count <= DocumentTextPolicy.maximumTextUnits && !text.contains("\u{fffc}") && runs.count <= DocumentTextPolicy.maximumRuns && runs.allSatisfy {
            $0.attachment == nil && ($0.link == nil || DocumentTextPolicy.safeLink($0.link) != nil)
        }
    }
}
