import Foundation

public enum DateUtils {
    private struct Format {
        let uses12hFormat: Bool
        let separator: String
        let monthFirst: Bool

        init(locale: Locale = .current) {
            let formatter = DateFormatter()
            (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (locale, .none, .medium)
            let time = formatter.string(from: Date())
            let date = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) ?? ""
            let separator = [".", "/", "-"].first(where: date.contains) ?? "."
            let halves: [String?] = [formatter.amSymbol, formatter.pmSymbol]
            uses12hFormat = halves.contains { half in half.map { time.contains($0) } ?? false }
            monthFirst = date.contains("M\(separator)d")
            self.separator = separator
        }
    }

    private static let format = Format()
    private static var localize: (String) -> String? = { _ in nil }

    public static func setDateLocalizationFunc(_ localize: @escaping (String) -> String?) { self.localize = localize }

    public static func uses12hFormat() -> Bool { format.uses12hFormat }
    public static func monthFirst() -> Bool { format.monthFirst }
    public static func dateSeparator() -> String { format.separator }

    public static func string(forMessageListDate timestamp: Int32, now: time_t = time(nil)) -> String {
        let date = local(time_t(timestamp)), days = daysBetween(local(now), date)
        if days == 0 { return clock(date) }
        guard (-6 ... -1).contains(days) else { return day(date) }
        return text(["Weekday.ShortSunday", "Weekday.ShortMonday", "Weekday.ShortTuesday", "Weekday.ShortWednesday",
                     "Weekday.ShortThursday", "Weekday.ShortFriday", "Weekday.ShortSaturday"][Int(date.tm_wday)])
    }

    public static func string(forLastSeen timestamp: Int32, now: time_t = time(nil)) -> String {
        let date = local(time_t(timestamp)), days = daysBetween(local(now), date)
        guard days == 0 || days == -1 else { return day(date) }
        return [text(days == 0 ? "Time.today" : "Time.yesterday"), text("Time.at"), clock(date)].joined(separator: " ")
    }

    public static func string(forRelativeLastSeen timestamp: Int32, now: time_t = time(nil)) -> String {
        let date = local(time_t(timestamp)), days = daysBetween(local(now), date)
        guard days == 0 || days == -1 else { return day(date) }
        guard days == 0 else { return [text("Time.yesterday"), text("Time.at"), clock(date)].joined(separator: " ") }
        let minutes = (Int(now) - Int(timestamp)) / 60, hours = minutes / 60
        if minutes < 1 { return text("Time.justnow") }
        let key = minutes < 60 ? (minutes == 1 ? "Time.agoMinute" : "Time.agoMinutes") : (hours == 1 ? "Time.agoHour" : "Time.agoHours")
        return text(key).replacingOccurrences(of: "{date}", with: String(minutes < 60 ? minutes : hours))
    }

    private static func text(_ key: String) -> String { localize(key) ?? NSLocalizedString(key, comment: "") }

    private static func local(_ timestamp: time_t) -> tm {
        var timestamp = timestamp, result = tm()
        #if os(Windows)
        localtime_s(&result, &timestamp)
        #else
        localtime_r(&timestamp, &result)
        #endif
        return result
    }

    private static func daysBetween(_ now: tm, _ date: tm) -> Int32 {
        if date.tm_year == now.tm_year { return date.tm_yday - now.tm_yday }
        guard date.tm_year + 1 == now.tm_year else { return .min }
        let year = date.tm_year + 1900, isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return date.tm_yday - (isLeap ? 366 : 365) - now.tm_yday
    }

    private static func padded(_ value: Int32) -> String { (0 ... 9).contains(value) ? "0\(value)" : "\(value)" }

    private static func clock(_ date: tm) -> String {
        guard format.uses12hFormat else { return "\(padded(date.tm_hour)):\(padded(date.tm_min))" }
        return "\((date.tm_hour + 11) % 12 + 1):\(padded(date.tm_min)) \(date.tm_hour < 12 ? "AM" : "PM")"
    }

    private static func day(_ date: tm) -> String {
        let month = date.tm_mon + 1, year = padded(date.tm_year - 100)
        return (format.monthFirst ? ["\(month)", "\(date.tm_mday)", year] : ["\(date.tm_mday)", padded(month), year]).joined(separator: format.separator)
    }
}
