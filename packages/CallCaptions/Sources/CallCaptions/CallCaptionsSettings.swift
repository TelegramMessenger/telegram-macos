import Foundation
import Localization

public enum CallCaptionsSettings {
    private static let enabledKey = "callCaptions.enabled"
    private static let languageKey = "callCaptions.language"

    public static var isEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
        }
    }

    public static var language: String? {
        get {
            return UserDefaults.standard.string(forKey: languageKey)
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: languageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: languageKey)
            }
        }
    }

    public static func normalizedLanguage(_ code: String) -> String {
        let lowered = code.lowercased()
        if let separator = lowered.firstIndex(where: { $0 == "-" || $0 == "_" }) {
            return String(lowered[..<separator])
        }
        return lowered
    }

    static func choice(packLanguages: [[String]], selected: String?, appLanguage: String, systemLanguages: [String]) -> (String, [String], Int)? {
        var preferred: [String] = []
        for language in [normalizedLanguage(appLanguage)] + systemLanguages.map(normalizedLanguage) + ["en"] where !preferred.contains(language) {
            preferred.append(language)
        }
        let pack: (String) -> Int? = { language in
            return packLanguages.indices.filter { packLanguages[$0].contains(language) }.min(by: { packLanguages[$0].count < packLanguages[$1].count })
        }
        let primary: String
        if let selected = selected.map(normalizedLanguage), pack(selected) != nil {
            primary = selected
        } else if let first = preferred.first(where: { pack($0) != nil }) {
            primary = first
        } else if let fallback = packLanguages.first?.first {
            primary = fallback
        } else {
            return nil
        }
        guard let index = pack(primary) else {
            return nil
        }
        let second = preferred.first(where: { $0 != primary && packLanguages[index].contains($0) })
        return (primary, [primary] + (second.map { [$0] } ?? []), index)
    }
}
