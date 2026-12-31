import Foundation
import LoomApp
import LoomTelegram

package struct LoomPluginTexts {
    private static let maxKeyBytes = 128
    private static let maxTextBytes = 4096
    private let languages: [(texts: [String: String], forms: LoomPluralForms)]

    package init(_ files: [String: [String: String]], locale: Locale) {
        let parts = locale.identifier.prefix { $0 != "@" }.split { $0 == "-" || $0 == "_" }
        var names = parts.indices.map { parts[...$0].joined(separator: "-") }
        if parts.first?.lowercased() == "zh", !parts.contains(where: { $0.count == 4 }) {
            names.insert(["HK", "MO", "TW"].contains(parts.last?.uppercased()) ? "zh-Hant" : "zh-Hans", at: 1)
        }
        languages = [names, ["en"]].map { names in
            let texts = names.reduce(into: [String: String]()) { texts, name in
                texts.merge(Self.texts(of: name, in: files)) { _, specific in specific }
            }
            return (texts, LoomPluralForms(language: names.last ?? ""))
        }
    }

    private static func texts(of language: String, in files: [String: [String: String]]) -> [String: String] {
        let path = "l10n/\(language).json"
        let texts = files[path] ?? files.first { $0.key.lowercased() == path.lowercased() }?.value ?? [:]
        return texts.filter { $0.key.utf8.count <= maxKeyBytes && $0.value.utf8.count <= maxTextBytes }
    }

    package subscript(key: String) -> String? {
        languages.lazy.compactMap { $0.texts[key] }.first
    }

    package func plural(_ key: String, _ values: [Value]) -> String? {
        guard key.hasSuffix("_other"), let count = values.first?.asInt else { return nil }
        let stem = key.dropLast("_other".count)
        for language in languages {
            if let text = language.forms.suffixes(for: count).lazy.compactMap({ language.texts[stem + $0] }).first {
                return LoomText.fill(text, values.map(\.text))
            }
        }
        return nil
    }
}
