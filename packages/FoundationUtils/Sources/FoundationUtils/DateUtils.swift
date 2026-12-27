import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public enum DateUtils {
    public struct ShortDate {
        public let separator, suffix: String
        public let yearFirst, monthFirst: Bool

        public init(_ pattern: String) {
            separator = [".", "-"].first(where: pattern.contains) ?? "/"
            suffix = pattern.contains(". ") ? "." : ""
            yearFirst = pattern.prefix { $0 != "M" && $0 != "d" }.contains("y")
            monthFirst = pattern.prefix { $0 != "d" }.contains("M")
        }

        public func string(day: String, month: String, year: String) -> String {
            let (first, second, third) = yearFirst ? (year, month, day) : monthFirst ? (month, day, year) : (day, month, year)
            return "\(first)\(separator)\(second)\(separator)\(third)"
        }
    }

    struct Format {
        let uses12hFormat: Bool
        let shortDate: ShortDate

        init(locale: Locale) {
            uses12hFormat = DateUtils.uses12hFormat(in: locale)
            shortDate = ShortDate(DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "")
        }
    }

    private static let formats = SystemFormats { Format(locale: $0) }
    private static var format: Format { formats.value }
    private static var localize: (String) -> String? = { _ in nil }

    public static func setDateLocalizationFunc(_ localize: @escaping (String) -> String?) { self.localize = localize }

    public static func uses12hFormat() -> Bool { format.uses12hFormat }
    public static func uses12hFormat(in locale: Locale) -> Bool { DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: locale)?.contains { "aB".contains($0) } ?? false }
    public static var shortDate: ShortDate { format.shortDate }

    public static func string(forMessageListDate timestamp: Int32, now: time_t = time(nil)) -> String {
        let date = localTime(timestamp), days = daysBetween(localTime(now), date)
        if days == 0 { return clock(date) }
        guard (-6 ... -1).contains(days) else { return day(date) }
        return text(["Weekday.ShortSunday", "Weekday.ShortMonday", "Weekday.ShortTuesday", "Weekday.ShortWednesday",
                     "Weekday.ShortThursday", "Weekday.ShortFriday", "Weekday.ShortSaturday"][Int(date.tm_wday)])
    }

    public static func string(forLastSeen timestamp: Int32, now: time_t = time(nil)) -> String {
        let date = localTime(timestamp), days = daysBetween(localTime(now), date)
        guard days == 0 || days == -1 else { return day(date) }
        return [text(days == 0 ? "Time.today" : "Time.yesterday"), text("Time.at"), clock(date)].joined(separator: " ")
    }

    public static func string(forRelativeLastSeen timestamp: Int32, now: time_t = time(nil)) -> String {
        let date = localTime(timestamp), days = daysBetween(localTime(now), date)
        guard days == 0 || days == -1 else { return day(date) }
        guard days == 0 else { return [text("Time.yesterday"), text("Time.at"), clock(date)].joined(separator: " ") }
        let minutes = (Int(now) - Int(timestamp)) / 60, hours = minutes / 60
        if minutes < 1 { return text("Time.justnow") }
        let key = minutes < 60 ? (minutes == 1 ? "Time.agoMinute" : "Time.agoMinutes") : (hours == 1 ? "Time.agoHour" : "Time.agoHours")
        return text(key).replacingOccurrences(of: "{date}", with: String(minutes < 60 ? minutes : hours))
    }

    private static func text(_ key: String) -> String { localize(key) ?? NSLocalizedString(key, comment: "") }

    public static func localTime(_ timestamp: some BinaryInteger) -> tm {
        #if os(Windows)
        return local(time_t(timestamp))
        #else
        var timestamp = time_t(timestamp), result = tm()
        localtime_r(&timestamp, &result)
        return result
        #endif
    }

    #if os(Windows)
    static func local(_ timestamp: time_t, in zone: DYNAMIC_TIME_ZONE_INFORMATION? = nil) -> tm {
        let first: time_t = -11_644_473_600, last = time_t.max / 10_000_000 + first
        let ticks = (min(max(timestamp, first), last) - first) * 10_000_000
        var moment = FILETIME(dwLowDateTime: DWORD(truncatingIfNeeded: ticks), dwHighDateTime: DWORD(truncatingIfNeeded: ticks >> 32))
        var utc = SYSTEMTIME(), local = SYSTEMTIME(), zone = zone
        let isLocal = FileTimeToSystemTime(&moment, &utc)
            && (zone == nil ? SystemTimeToTzSpecificLocalTimeEx(nil, &utc, &local) : SystemTimeToTzSpecificLocalTimeEx(&zone!, &utc, &local))
        if !isLocal { local = utc }
        let year = Int32(local.wYear), month = Int32(local.wMonth), day = Int32(local.wDay)
        let yearDay = 275 * month / 9 - (month < 3 ? 0 : isLeap(year) ? 1 : 2) + day - 31
        return tm(tm_sec: Int32(local.wSecond), tm_min: Int32(local.wMinute), tm_hour: Int32(local.wHour), tm_mday: day, tm_mon: month - 1,
                  tm_year: year - 1900, tm_wday: Int32(local.wDayOfWeek), tm_yday: yearDay, tm_isdst: -1)
    }
    #endif

    private static func isLeap(_ year: Int32) -> Bool { year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) }

    private static func daysBetween(_ now: tm, _ date: tm) -> Int32 {
        if date.tm_year == now.tm_year { return date.tm_yday - now.tm_yday }
        guard date.tm_year + 1 == now.tm_year else { return .min }
        return date.tm_yday - (isLeap(date.tm_year + 1900) ? 366 : 365) - now.tm_yday
    }

    private static let twoDigits = (0 ..< 100).map { $0 < 10 ? "0\($0)" : "\($0)" }

    public static func padded(_ value: Int32) -> String { twoDigits.indices.contains(Int(value)) ? twoDigits[Int(value)] : "\(value)" }

    private static func clock(_ date: tm) -> String { clock(hours: date.tm_hour, minutes: date.tm_min) }

    public static func clock(hours: Int32, minutes: Int32) -> String {
        guard format.uses12hFormat else { return "\(padded(hours)):\(padded(minutes))" }
        return "\((hours + 11) % 12 + 1):\(padded(minutes)) \(hours < 12 ? "AM" : "PM")"
    }

    public static func day(_ date: tm) -> String { day(date, shortDate) }

    static func day(_ date: tm, _ format: ShortDate) -> String {
        let day = date.tm_mday, month = date.tm_mon + 1
        guard format.yearFirst else { return format.string(day: "\(day)", month: format.monthFirst ? "\(month)" : padded(month), year: padded(date.tm_year % 100)) }
        return format.string(day: padded(day), month: padded(month), year: "\(date.tm_year + 1900)") + format.suffix
    }
}
