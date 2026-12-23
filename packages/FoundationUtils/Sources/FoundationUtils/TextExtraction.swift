import Foundation

public func extractAnchor(from text: String, matching url: String) -> String? {
    let escapedURL = NSRegularExpression.escapedPattern(for: url)

    let pattern = #"\#(escapedURL)(#(?:[\p{L}\p{M}\p{N}_-]|%[0-9A-Fa-f]{2})+)?"#

    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

    guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }

    if match.numberOfRanges > 1, let anchorRange = Range(match.range(at: 1), in: text) {
        return String(text[anchorRange].dropFirst())
    }

    return nil
}
