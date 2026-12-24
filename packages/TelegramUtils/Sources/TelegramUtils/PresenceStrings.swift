import Foundation
import FoundationUtils
import LocalizedDateFormatting
import Strings
import TelegramCore
import PlatformServices
import TelegramTheme

private func paddedPresenceField(_ value: Int) -> String {
    (0 ... 9).contains(value) ? "0\(value)" : "\(value)"
}

private func localTime(_ timestamp: Int32) -> tm {
    var t = time_t(timestamp)
    var info = tm()
    localtime_r(&t, &info)
    return info
}

public func stringForTimestamp(day: Int32, month: Int32, year: Int32) -> String {
    "\(day).\(paddedPresenceField(Int(month))).\(paddedPresenceField(Int(year) - 100))"
}

func stringForTime(hours: Int32, minutes: Int32) -> String {
    "\(hours):\(paddedPresenceField(Int(minutes)))"
}

enum UserPresenceDay {
    case today
    case yesterday
}

func stringForUserPresence(day: UserPresenceDay, hours: Int32, minutes: Int32) -> String {
    L.peer.statusLastSeenAt(day == .today ? L.peer.statusToday : L.peer.statusYesterday, stringForTime(hours: hours, minutes: minutes))
}

public func userPresenceText(_ presence: TelegramUserPresence, timeDifference: TimeInterval, relativeTo timestamp: Int32, expanded: Bool = false, customTheme: UserPresenceColors? = nil) -> (String, Bool, PlatformColor) {
    let gray = customTheme?.grayTextColor ?? theme.colors.grayText
    let accent = customTheme?.accentColor ?? theme.colors.accent
    switch presence.status {
    case .none:
        return (L.peer.statusLongTimeAgo, false, gray)
    case let .present(statusTimestamp):
        let local = Double(statusTimestamp) - timeDifference.rounded(.towardZero)
        let statusTimestamp = Int32(max(Double(Int32.min), min(Double(Int32.max), local)))
        if statusTimestamp > timestamp { return (L.peer.statusOnline, true, accent) }
        let difference = Int(timestamp) - Int(statusTimestamp)
        if difference < 59 { return (L.peer.statusJustNow, false, gray) }
        if difference < 3600 && !expanded { return (L.peer.statusMinAgo(max(difference / 60, 1)), false, gray) }
        let timeinfo = localTime(statusTimestamp)
        let timeinfoNow = localTime(timestamp)
        let sameYear = timeinfo.tm_year == timeinfoNow.tm_year
        let today = sameYear && timeinfo.tm_yday == timeinfoNow.tm_yday
        if today && !expanded { return (L.lastSeen.hoursAgo(difference / 3600), false, gray) }
        let yesterday = sameYear
            ? timeinfo.tm_yday + 1 == timeinfoNow.tm_yday
            : timeinfoNow.tm_yday == 0 && timeinfo.tm_year + 1 == timeinfoNow.tm_year && timeinfo.tm_mon == 11 && timeinfo.tm_mday == 31
        if today || yesterday {
            return (stringForUserPresence(day: today ? .today : .yesterday, hours: timeinfo.tm_hour, minutes: timeinfo.tm_min), false, gray)
        }
        return ("\(L.time.lastSeen) \(stringForTimestamp(day: timeinfo.tm_mday, month: timeinfo.tm_mon + 1, year: timeinfo.tm_year))", false, gray)
    case .recently:
        let activeUntil = Int32(clamping: Int64(presence.lastActivity) - Int64(timeDifference) + 30)
        return activeUntil >= timestamp ? (L.peer.statusOnline, true, accent) : (L.peer.statusRecently, false, gray)
    case .lastWeek:
        return (L.peer.statusLastWeek, false, gray)
    case .lastMonth:
        return (L.peer.statusLastMonth, false, gray)
    }
}

public func stringForRelativeSymbolicTimestamp(relativeTimestamp: Int32, relativeTo timestamp: Int32, medium: Bool = false) -> String {
    let timeinfo = localTime(relativeTimestamp)
    let timeinfoNow = localTime(timestamp)
    if timeinfo.tm_year == timeinfoNow.tm_year && timeinfo.tm_yday == timeinfoNow.tm_yday {
        return L.time.todayAt(stringForShortTimestamp(hours: timeinfo.tm_hour, minutes: timeinfo.tm_min))
    }
    return medium ? stringForMediumDate(timestamp: relativeTimestamp) : stringForFullDate(timestamp: relativeTimestamp)
}

public func stringForShortTimestamp(hours: Int32, minutes: Int32) -> String {
    LocalizedDateFormatting.stringForShortTimestamp(hours: hours, minutes: minutes)
}

public func stringForDuration(_ duration: Int32) -> String {
    String.durationTransformed(elapsed: Int(duration))
}

public func stringForFullDate(timestamp: Int32) -> String {
    LocalizedDateFormatting.stringForFullDate(timestamp: timestamp)
}

public func stringForDate(timestamp: Int32) -> String {
    LocalizedDateFormatting.stringForDate(timestamp: timestamp)
}

public extension Date {
    var isToday: Bool { Calendar(identifier: .gregorian).isDateInToday(self) }
    var isTomorrow: Bool { Calendar.current.isDateInTomorrow(self) }
}

private let mediumDateByMonth: [(String, String) -> String] = [
    L.time.preciseMediumDateM1, L.time.preciseMediumDateM2, L.time.preciseMediumDateM3,
    L.time.preciseMediumDateM4, L.time.preciseMediumDateM5, L.time.preciseMediumDateM6,
    L.time.preciseMediumDateM7, L.time.preciseMediumDateM8, L.time.preciseMediumDateM9,
    L.time.preciseMediumDateM10, L.time.preciseMediumDateM11, L.time.preciseMediumDateM12,
]

public func stringForMediumDate(timestamp: Int32) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
    if date.isToday || date.timeIntervalSince1970 < Date().timeIntervalSince1970 {
        return DateUtils.string(forLastSeen: timestamp)
    }
    let time = LocalizedDateFormatting.shortTimeFormatter().string(from: date)
    if date.isTomorrow { return L.time.tomorrowAt(time) }
    let timeinfo = localTime(timestamp)
    let monthIndex = Int(timeinfo.tm_mon)
    guard mediumDateByMonth.indices.contains(monthIndex) else { return "" }
    return mediumDateByMonth[monthIndex]("\(timeinfo.tm_mday)", time)
}

public func stringForDistance(distance: Double) -> String {
    Platform.current.distanceString(meters: distance)
}

public extension TelegramBirthday {
    var formatted: String { formatBirthdayToString(day: Int(day), month: Int(month), year: year.flatMap(Int.init)) ?? "" }
}

func formatBirthdayToString(day: Int, month: Int, year: Int?, locale: Locale = .current) -> String? {
    guard let utc = TimeZone(secondsFromGMT: 0) else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let dateYear = year ?? TelegramBirthday.yearForNoYear
    guard let date = calendar.date(from: DateComponents(year: dateYear, month: month, day: day)) else { return nil }
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    guard components.year == dateYear, components.month == month, components.day == day else { return nil }
    let dateFormatter = FormatterCache.dateFormatter((year == nil ? "birthday.day." : "birthday.date.") + locale.identifier) { formatter in
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = utc
        if year == nil {
            formatter.setLocalizedDateFormatFromTemplate("MMMd")
        } else {
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
        }
    }
    return dateFormatter.string(from: date)
}

public struct UserPresenceColors {
    public let grayTextColor: PlatformColor
    public let accentColor: PlatformColor
    public init(grayTextColor: PlatformColor, accentColor: PlatformColor) {
        self.grayTextColor = grayTextColor
        self.accentColor = accentColor
    }
}
