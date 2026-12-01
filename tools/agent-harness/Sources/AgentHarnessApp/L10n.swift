import Foundation
import AppKit
import CoreGraphics

internal enum L10n {
    static func directional(_ rect: CGRect, in width: CGFloat, rtl: Bool) -> CGRect {
        guard rtl else { return rect }
        return CGRect(x: width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    static func directionalText(_ value: NSAttributedString, rtl: Bool? = nil) -> NSAttributedString {
        guard rtl ?? (formatLocale().language.characterDirection == .rightToLeft), value.length > 0 else { return value }
        let result = NSMutableAttributedString(attributedString: value)
        value.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: value.length)) { style, range, _ in
            let paragraph = (style as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            paragraph.baseWritingDirection = .rightToLeft
            result.addAttribute(.paragraphStyle, value: paragraph, range: range)
        }
        return result
    }

    static let languages = ["en", "ru", "uk", "es", "it", "fa"]

    static func resourceBundle(in application: Bundle) -> Bundle? {
        guard let url = application.resourceURL?.appendingPathComponent("AgentHarness_AgentHarnessApp.bundle") else { return nil }
        return Bundle(url: url)
    }

    static let bundle: Bundle = resourceBundle(in: .main) ?? Bundle.module

    static func formatLocale(language: String? = nil) -> Locale {
        let language = language ?? bundle.preferredLocalizations.first ?? "en"
        let region = Locale.current.region?.identifier
        return Locale(identifier: language + (region.map { "_" + $0 } ?? ""))
    }

    static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        string(key, arguments: arguments)
    }

    static func string(_ key: String, language: String? = nil, arguments: [CVarArg] = [], resourceBundle: Bundle = bundle) -> String {
        let preferred = language ?? resourceBundle.preferredLocalizations.first ?? "en"
        let selected = Bundle.preferredLocalizations(from: languages, forPreferences: [preferred]).first ?? "en"
        let english = resourceBundle.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
        let localized = resourceBundle.url(forResource: selected, withExtension: "lproj").flatMap(Bundle.init(url:))
        let fallback = english?.localizedString(forKey: key, value: key, table: nil) ?? key
        let format = localized?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: formatLocale(language: selected), arguments: arguments)
    }

    static func percent(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = formatLocale()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? argument(value * 100)
    }

    static func argument(_ value: Any) -> String {
        if let number = value as? NSNumber {
            let formatter = NumberFormatter()
            formatter.locale = formatLocale()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 6
            return formatter.string(from: number) ?? number.stringValue
        }
        return String(describing: value)
    }
}
