import Foundation

extension CoreL10n {
    private struct DiagnosticTemplate {
        let key: String
        let expression: NSRegularExpression
        let positions: [Int]
        let specificity: Int
    }

    private static let diagnosticTemplates: [DiagnosticTemplate] = {
        guard let url = bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: "en.lproj"),
              let data = try? Data(contentsOf: url),
              let strings = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String],
              let placeholder = try? NSRegularExpression(pattern: #"%(\d+)\$@|%%"#) else { return [] }
        return strings.filter { key, _ in
            ["diagnostic.", "claude.progress.", "harnessError.", "agentLink."].contains(where: key.hasPrefix)
        }.compactMap { key, english in
            let source = english as NSString
            var pattern = "\\A"
            var positions: [Int] = []
            var cursor = 0
            var specificity = 0
            for match in placeholder.matches(in: english, range: NSRange(location: 0, length: source.length)) {
                let literal = source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                pattern += NSRegularExpression.escapedPattern(for: literal)
                specificity += literal.count
                if match.range(at: 1).location != NSNotFound {
                    positions.append(Int(source.substring(with: match.range(at: 1)))! - 1)
                    pattern += "([\\s\\S]*?)"
                } else {
                    pattern += "%"
                }
                cursor = NSMaxRange(match.range)
            }
            let suffix = source.substring(from: cursor)
            pattern += NSRegularExpression.escapedPattern(for: suffix) + "\\z"
            specificity += suffix.count
            guard positions.isEmpty || specificity >= 6, let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
            return DiagnosticTemplate(key: key, expression: expression, positions: positions, specificity: specificity)
        }.sorted { $0.specificity == $1.specificity ? $0.key < $1.key : $0.specificity > $1.specificity }
    }()

    private static let diagnosticPluralPositions: [String: Set<Int>] = {
        guard let url = bundle.url(forResource: "Localizable", withExtension: "stringsdict", subdirectory: "en.lproj"),
              let data = try? Data(contentsOf: url),
              let entries = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]],
              let expression = try? NSRegularExpression(pattern: #"%(\d+)\$#@count@"#) else { return [:] }
        return entries.mapValues { entry in
            let format = entry["NSStringLocalizedFormatKey"] as? String ?? ""
            let text = format as NSString
            return Set(expression.matches(in: format, range: NSRange(location: 0, length: text.length)).compactMap { match in
                Int(text.substring(with: match.range(at: 1))).map { $0 - 1 }
            })
        }
    }()

    public static func diagnostic(_ value: String, language: String? = nil) -> String {
        diagnostic(value, language: language, depth: 0)
    }

    private static func diagnostic(_ value: String, language: String?, depth: Int) -> String {
        guard depth < 8 else { return value }
        let source = value as NSString
        for template in diagnosticTemplates {
            guard let match = template.expression.firstMatch(in: value, range: NSRange(location: 0, length: source.length)) else { continue }
            var arguments = [CVarArg](repeating: "", count: (template.positions.max() ?? -1) + 1)
            for (capture, position) in template.positions.enumerated() {
                let raw = source.substring(with: match.range(at: capture + 1))
                if let number = Int64(raw), String(number) == raw {
                    arguments[position] = diagnosticPluralPositions[template.key]?.contains(position) == true ? Int(number) : argument(number, locale: formatLocale(language: language))
                } else {
                    arguments[position] = diagnostic(raw, language: language, depth: depth + 1)
                }
            }
            return string(template.key, language: language, arguments: arguments)
        }
        return value
    }
}
