import Foundation

public enum DocumentSVGPreflight {
    public static func isAcceptable(_ data: Data, allowsDoctype: Bool = false) -> Bool {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8),
              !text.contains("<!ENTITY"), allowsDoctype || !text.contains("<!DOCTYPE") else { return false }
        let document = text.drop { $0 == "\u{feff}" || $0.isWhitespace }
        guard document.hasPrefix("<?xml") else { return true }
        guard let end = document.range(of: "?>") else { return false }
        let declaration = document[..<end.lowerBound]
        guard let encodingKey = declaration.range(of: "encoding") else { return true }
        let assignment = declaration[encodingKey.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard assignment.first == "=" else { return false }
        let quoted = assignment.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quote = quoted.first, quote == "\"" || quote == "'",
              let endQuote = quoted.dropFirst().firstIndex(of: quote) else { return false }
        let encoding = quoted[quoted.index(after: quoted.startIndex) ..< endQuote].lowercased()
        return ["utf-8", "utf8", "us-ascii", "ascii"].contains(encoding)
    }
}
