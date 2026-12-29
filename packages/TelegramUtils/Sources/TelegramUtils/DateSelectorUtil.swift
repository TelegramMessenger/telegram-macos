import Foundation
import Localization
import LocalizedDateFormatting
import PlatformServices

public struct DateSelectorUtil {
    public static var dayFormatter: DateFormatter {
        localizedFormatter(prefix: "selector.day") { $0.setLocalizedDateFormatFromTemplate("yMMMd") }
    }

    #if canImport(Darwin)
    public static var dayFormatterRelative: DateFormatter {
        localizedFormatter(prefix: "selector.relative") {
            $0.dateStyle = .short
            $0.doesRelativeDateFormatting = true
        }
    }
    #endif

    public static var chatDateFormatter: DateFormatter { LocalizedDateFormatting.shortTimeFormatter() }
    public static var chatFullDateFormatter: DateFormatter { FormatterCache.dateFormatter("selector.full") { ($0.dateStyle, $0.timeStyle) = (.medium, .medium) } }

    private static let dayFields: Set<Calendar.Component> = [.year, .month, .day]

    public static func formatDay(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        guard calendar.dateComponents(dayFields, from: date) == calendar.dateComponents(dayFields, from: Date()) else { return dayFormatter.string(from: date) }
        #if canImport(Darwin)
        return dayFormatterRelative.string(from: date)
        #else
        let today = Date(), locale = Locale(identifier: appCurrentLanguage.languageCode)
        return Date.AnchoredRelativeFormatStyle(anchor: today, allowedFields: [.day], presentation: .named, unitsStyle: .wide, locale: locale, capitalizationContext: .beginningOfSentence).format(today)
        #endif
    }

    public static func shortFormatTime(_ date: Date) -> String { chatDateFormatter.string(from: date) }

    private static func localizedFormatter(prefix: String, configure: (DateFormatter) -> Void) -> DateFormatter {
        let locale = SystemLanguage.formats(for: appCurrentLanguage.languageCode)
        return FormatterCache.dateFormatter("\(prefix).\(locale.identifier)") {
            $0.locale = locale
            configure($0)
        }
    }
}
