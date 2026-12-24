import Foundation

public enum DateUtils {
    public static var localize: (String) -> String = { NSLocalizedString($0, comment: "") }
    private static let style = DateStyle(.current)

    public static var uses12hFormat: Bool { style.uses12hFormat }
    public static var monthFirst: Bool { style.monthFirst }
    public static var dateSeparator: String { style.separator }

    public static func string(forMessageListDate date: Int32) -> String { style.listDate(date, now: Int(Date().timeIntervalSince1970), localize) }
    public static func string(forLastSeen date: Int32) -> String { style.lastSeen(date, now: Int(Date().timeIntervalSince1970), localize) }
    public static func string(forRelativeLastSeen date: Int32) -> String { style.relativeLastSeen(date, now: Int(Date().timeIntervalSince1970), localize) }
}

struct DateStyle {
    private struct Moment {
        let year, month, day, hour, minute, weekday, dayOfYear: Int

        init(_ timestamp: Int) {
            var time = time_t(timestamp), parts = tm()
            #if os(Windows)
            localtime_s(&parts, &time)
            #else
            localtime_r(&time, &parts)
            #endif
            (year, month, day, dayOfYear) = (Int(parts.tm_year) + 1900, Int(parts.tm_mon) + 1, Int(parts.tm_mday), Int(parts.tm_yday))
            (hour, minute, weekday) = (Int(parts.tm_hour), Int(parts.tm_min), Int(parts.tm_wday))
        }
    }

    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    var uses12hFormat = false, monthFirst = false, separator = "."

    init(uses12hFormat: Bool, monthFirst: Bool, separator: String) { (self.uses12hFormat, self.monthFirst, self.separator) = (uses12hFormat, monthFirst, separator) }

    init(_ locale: Locale) {
        let formatter = DateFormatter()
        (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (locale, .none, .medium)
        let time = formatter.string(from: Date())
        uses12hFormat = [formatter.amSymbol, formatter.pmSymbol].compactMap { $0 }.contains { (symbol: String) in !symbol.isEmpty && time.contains(symbol) }
        let format = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) ?? ""
        separator = [".", "/", "-"].first(where: format.contains) ?? separator
        monthFirst = format.contains("M\(separator)d")
    }

    func listDate(_ timestamp: Int32, now: Int, _ localize: (String) -> String) -> String {
        let date = Moment(Int(timestamp)), today = Moment(now), days = date.dayOfYear - today.dayOfYear
        guard date.year == today.year, (-6 ... 0).contains(days) else { return day(date) }
        return days == 0 ? time(date) : localize("Weekday.Short" + Self.weekdays[date.weekday])
    }

    func lastSeen(_ timestamp: Int32, now: Int, _ localize: (String) -> String) -> String {
        let date = Moment(Int(timestamp)), today = Moment(now), days = date.dayOfYear - today.dayOfYear
        guard date.year == today.year, (-1 ... 0).contains(days) else { return day(date) }
        return "\(localize(days == 0 ? "Time.today" : "Time.yesterday")) \(localize("Time.at")) \(time(date))"
    }

    func relativeLastSeen(_ timestamp: Int32, now: Int, _ localize: (String) -> String) -> String {
        let date = Moment(Int(timestamp)), today = Moment(now), days = date.dayOfYear - today.dayOfYear
        guard date.year == today.year, (-1 ... 0).contains(days) else { return day(date) }
        let elapsed = now - Int(timestamp), minutes = elapsed / 60, hours = elapsed / 3600
        guard days == 0, hours <= 23 else { return "\(days == 0 ? "" : localize("Time.yesterday") + " ")\(localize("Time.at")) \(time(date))" }
        if minutes < 1 { return localize("Time.justnow") }
        let (key, count) = minutes < 60 ? ("Time.agoMinute", minutes) : ("Time.agoHour", hours)
        return localize(count == 1 ? key : key + "s").replacingOccurrences(of: "{date}", with: "\(count)")
    }

    private func day(_ date: Moment) -> String {
        monthFirst ? "\(date.month)\(separator)\(date.day)\(separator)\(Self.padded(date.year - 2000))" : "\(date.day)\(separator)\(Self.padded(date.month))\(separator)\(Self.padded(date.year - 2000))"
    }

    private func time(_ date: Moment) -> String {
        guard uses12hFormat else { return "\(Self.padded(date.hour)):\(Self.padded(date.minute))" }
        return "\(date.hour % 12 == 0 ? 12 : date.hour % 12):\(Self.padded(date.minute)) \(date.hour < 12 ? "AM" : "PM")"
    }

    private static func padded(_ value: Int) -> String { (0 ... 9).contains(value) ? "0\(value)" : "\(value)" }
}
