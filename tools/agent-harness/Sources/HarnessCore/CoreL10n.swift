import Foundation

public enum CoreL10n {
    public struct Message: Equatable {
        public let english: String
        public let localized: String
    }

    public static func message(_ key: String, language: String? = nil, _ arguments: Any...) -> Message {
        let locale = formatLocale(language: language)
        let english: [CVarArg] = arguments.map { ($0 as? Message)?.english ?? String(describing: $0) }
        let localized: [CVarArg] = arguments.map { ($0 as? Message)?.localized ?? argument($0, locale: locale) }
        return Message(english: string(key, language: "en", arguments: english), localized: string(key, language: language, arguments: localized))
    }

    public static let languages = ["en", "ru", "uk", "es", "it", "fa"]

    public static func resourceBundle(in application: Bundle) -> Bundle? {
        guard let url = application.resourceURL?.appendingPathComponent("AgentHarness_HarnessCore.bundle") else { return nil }
        return Bundle(url: url)
    }

    public static let bundle: Bundle = resourceBundle(in: .main) ?? Bundle.module

    public static func formatLocale(language: String? = nil) -> Locale {
        let language = language ?? bundle.preferredLocalizations.first ?? "en"
        let region = Locale.current.region?.identifier
        return Locale(identifier: language + (region.map { "_" + $0 } ?? ""))
    }

    public static var isRightToLeft: Bool {
        formatLocale().language.characterDirection == .rightToLeft
    }

    public static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        string(key, arguments: arguments)
    }

    public static func string(_ key: String, language: String? = nil, arguments: [CVarArg] = [], resourceBundle: Bundle = bundle) -> String {
        let preferred = language ?? resourceBundle.preferredLocalizations.first ?? "en"
        let selected = Bundle.preferredLocalizations(from: languages, forPreferences: [preferred]).first ?? "en"
        let english = resourceBundle.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
        let localized = resourceBundle.url(forResource: selected, withExtension: "lproj").flatMap(Bundle.init(url:))
        let fallback = english?.localizedString(forKey: key, value: key, table: nil) ?? key
        let format = localized?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: formatLocale(language: selected), arguments: arguments)
    }

    public static func status(_ value: String) -> String {
        let key = "common.status." + (value == "running again" ? "runningAgain" : value)
        let translated = tr(key)
        return translated == key ? value : translated
    }

    public static func argument(_ value: Any, locale: Locale = CoreL10n.formatLocale()) -> String {
        if let number = value as? NSNumber {
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 6
            return formatter.string(from: number) ?? number.stringValue
        }
        return String(describing: value)
    }
}
