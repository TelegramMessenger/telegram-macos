import Foundation

public enum HiddenSpacePhrase {
    public static let minimumLength = 8
    public static let maximumByteCount = 1024

    public static func normalize(_ text: String) -> String? {
        let folded = text.precomposedStringWithCompatibilityMapping
        let words = folded.split(whereSeparator: { $0.isWhitespace })
        let joined = words.joined(separator: " ")
        guard joined.count >= minimumLength, joined.utf8.count <= maximumByteCount else {
            return nil
        }
        return joined
    }

    static func normalizedBytes(_ text: String) -> SecretBytes? {
        guard let normalized = normalize(text) else {
            return nil
        }
        var bytes = Array(normalized.utf8)
        defer {
            bytes.withUnsafeMutableBytes { SecretBytes.wipe($0) }
        }
        return bytes.withUnsafeBytes { SecretBytes(copying: $0) }
    }
}
