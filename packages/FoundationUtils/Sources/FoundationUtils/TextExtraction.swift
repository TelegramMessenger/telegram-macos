import Foundation

public func extractAnchor(from text: String, matching url: String) -> String? {
    let escapedURL = NSRegularExpression.escapedPattern(for: url)

    let pattern = "\(escapedURL)(#[a-zA-Z0-9_-]+)?"

    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

    let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))

    guard let match = matches.first else { return nil }

    if match.numberOfRanges > 1, let anchorRange = Range(match.range(at: 1), in: text) {
        return String(text[anchorRange].dropFirst())
    }

    return nil
}
