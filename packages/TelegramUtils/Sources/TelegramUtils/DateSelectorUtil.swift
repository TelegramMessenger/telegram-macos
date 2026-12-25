import Foundation
import Localization
import LocalizedDateFormatting
import PlatformServices

public struct DateSelectorUtil {
    public static var dayFormatter: DateFormatter {
        localizedFormatter(prefix: "selector.day") { $0.dateFormat = "MMM d, yyyy" }
    }

    #if canImport(Darwin)
    public static var dayFormatterRelative: DateFormatter {
        localizedFormatter(prefix: "selector.relative") {
            $0.dateStyle = .short
            $0.doesRelativeDateFormatting = true
        }
    }
    #endif

    public static let chatDateFormatter = makeDateFormatter(dateStyle: .none, timeStyle: .short, usesLocalZone: true)
    public static let chatFullDateFormatter = makeDateFormatter(dateStyle: .medium, timeStyle: .medium, usesLocalZone: true)
    public static let mediaMediumDate = makeDateFormatter(dateStyle: .medium, usesLocalZone: true)
    public static let mediaDate = makeDateFormatter(pattern: "MMMM yyyy", usesLocalZone: true)
    public static let mediaFileDate = makeDateFormatter(pattern: "MMM d, yyyy", usesLocalZone: true)
    public static let timerShortFormatter = makeDateFormatter(timeStyle: .short)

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

    public static func shortFormatTime(_ date: Date) -> String { timerShortFormatter.string(from: date) }

    private static func localizedFormatter(prefix: String, configure: (DateFormatter) -> Void) -> DateFormatter {
        let code = appCurrentLanguage.languageCode
        return FormatterCache.dateFormatter("\(prefix).\(code)") {
            $0.locale = Locale(identifier: code)
            configure($0)
        }
    }

    private static func makeDateFormatter(dateStyle: DateFormatter.Style? = nil, timeStyle: DateFormatter.Style? = nil, pattern: String? = nil, usesLocalZone: Bool = false) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        if let dateStyle { formatter.dateStyle = dateStyle }
        if let timeStyle { formatter.timeStyle = timeStyle }
        if usesLocalZone { formatter.timeZone = NSTimeZone.local }
        if let pattern { formatter.dateFormat = pattern }
        return formatter
    }
}
