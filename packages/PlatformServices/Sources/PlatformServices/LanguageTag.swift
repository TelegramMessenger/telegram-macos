import Foundation

package enum PlatformLanguageTag {
    package static func normalized(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf8.count <= 85,
              raw.unicodeScalars.allSatisfy({ scalar in
                  let value = scalar.value
                  return (65 ... 90).contains(value) || (97 ... 122).contains(value) || (48 ... 57).contains(value) || scalar == "-" || scalar == "_"
              }) else { return nil }
        let parts = raw.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "_" }.map(String.init)
        guard let first = parts.first,
              2 ... 3 ~= first.count,
              Self.isASCIILetters(first),
              parts.dropFirst().allSatisfy({ (1 ... 8).contains($0.count) }),
              parts.last?.count != 1 else { return nil }
        let primary = first.lowercased()
        guard !["und", "mul", "mis", "zxx"].contains(primary) else { return nil }
        var formatted = [primary]
        var hasScript = false
        var inExtension = false
        for (offset, part) in parts.dropFirst().enumerated() {
            let lower = part.lowercased()
            if part.count == 1 {
                inExtension = true
                formatted.append(lower)
            } else if !inExtension, offset == 0, part.count == 4, Self.isASCIILetters(part) {
                hasScript = true
                formatted.append(String(lower.prefix(1)).uppercased() + lower.dropFirst())
            } else if !inExtension, (offset == 0 || (offset == 1 && hasScript)), part.count == 2, Self.isASCIILetters(part) {
                formatted.append(lower.uppercased())
            } else {
                formatted.append(lower)
            }
        }
        return formatted.joined(separator: "-")
    }

    package static func languageCode(_ raw: String) -> String? {
        normalized(raw).flatMap { Locale(identifier: $0).languageCode?.lowercased() }
    }

    private static func isASCIILetters(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (65 ... 90).contains($0.value) || (97 ... 122).contains($0.value) }
    }
}
