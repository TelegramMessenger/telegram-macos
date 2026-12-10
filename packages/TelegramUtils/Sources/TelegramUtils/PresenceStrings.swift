import Cocoa
import Postbox
import TelegramCore
import DateUtils
import TGUIKit
import MapKit
import CalendarUtils
import Strings
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Localization
import LocalizedDateFormatting
import SwiftSignalKit
#if SHARE
import TelegramThemeShare
import TelegramContextShare
#else
import TelegramTheme
import TelegramContext
#endif


public func stringForTimestamp(day: Int32, month: Int32, year: Int32) -> String {
    return String(format: "%d.%02d.%02d", day, month, year - 100)
}

public func stringForTime(hours: Int32, minutes: Int32) -> String {
    return String(format: "%d:%02d", hours, minutes)
}

public enum UserPresenceDay {
    case today
    case yesterday
}

public func stringForUserPresence(day: UserPresenceDay, hours: Int32, minutes: Int32) -> String {
    let dayString: String
    switch day {
    case .today:
        dayString = L.peer.statusToday
    case .yesterday:
        dayString = L.peer.statusYesterday
    }
    return L.peer.statusLastSeenAt(dayString, stringForTime(hours: hours, minutes: minutes))
}

public func userPresenceText(_ presence: TelegramUserPresence, timeDifference: TimeInterval, relativeTo timestamp: Int32, expanded: Bool = false, customTheme: UserPresenceColors? = nil) -> (String, Bool, NSColor) {

    switch presence.status {
    case .none:
        return (L.peer.statusLongTimeAgo, false, customTheme?.grayTextColor ?? theme.colors.grayText)
    case let .present(statusTimestamp):
        let statusTimestampInt: Int = Int(statusTimestamp)
        let statusTimestamp = Int32(min(statusTimestampInt - Int(timeDifference), Int(INT32_MAX)))
        if statusTimestamp > timestamp {
            return (L.peer.statusOnline, true, customTheme?.accentColor ?? theme.colors.accent)
        } else {
            let difference = timestamp - statusTimestamp
            if difference < 59 {
                return (L.peer.statusJustNow, false, customTheme?.grayTextColor ?? theme.colors.grayText)
            } else if difference < 60 * 60 && !expanded {
                let minutes = max(difference / 60, 1)

                return (L.peer.statusMinAgo(Int(minutes)), false, customTheme?.grayTextColor ?? theme.colors.grayText)
            } else {
                var t: time_t = time_t(statusTimestamp)
                var timeinfo: tm = tm()
                localtime_r(&t, &timeinfo)

                var now: time_t = time_t(timestamp)
                var timeinfoNow: tm = tm()
                localtime_r(&now, &timeinfoNow)

                if timeinfo.tm_year != timeinfoNow.tm_year {
                    return ("\(L.time.lastSeen) \(stringForTimestamp(day: timeinfo.tm_mday, month: timeinfo.tm_mon + 1, year: timeinfo.tm_year))", false, customTheme?.grayTextColor ?? theme.colors.grayText)
                }

                let dayDifference = timeinfo.tm_yday - timeinfoNow.tm_yday
                if dayDifference == 0 || dayDifference == -1 {
                    let day: UserPresenceDay
                    if dayDifference == 0 {
                        if expanded {
                            day = .today
                        } else {
                            let minutes = difference / (60 * 60)

                            return (L.lastSeen.hoursAgo(Int(minutes)), false, customTheme?.grayTextColor ?? theme.colors.grayText)
                        }
                    } else {
                        day = .yesterday
                    }
                    return (stringForUserPresence(day: day, hours: timeinfo.tm_hour, minutes: timeinfo.tm_min), false, customTheme?.grayTextColor ?? theme.colors.grayText)
                } else {
                    return ("\(L.time.lastSeen) \(stringForTimestamp(day: timeinfo.tm_mday, month: timeinfo.tm_mon + 1, year: timeinfo.tm_year))", false, customTheme?.grayTextColor ?? theme.colors.grayText)
                }
            }
        }
    case .recently:
        let activeUntil = Int32(clamping: Int64(presence.lastActivity) - Int64(timeDifference) + 30)
        if activeUntil >= timestamp {
            return (L.peer.statusOnline, true, customTheme?.accentColor ?? theme.colors.accent)
        } else {
            return (L.peer.statusRecently, false, customTheme?.grayTextColor ?? theme.colors.grayText)
        }
    case .lastWeek:
        return (L.peer.statusLastWeek, false, customTheme?.grayTextColor ?? theme.colors.grayText)
    case .lastMonth:
        return (L.peer.statusLastMonth, false, customTheme?.grayTextColor ?? theme.colors.grayText)
    }
}

public func stringForRelativeSymbolicTimestamp(relativeTimestamp: Int32, relativeTo timestamp: Int32, medium: Bool = false) -> String {
    var t: time_t = time_t(relativeTimestamp)
    var timeinfo: tm = tm()
    localtime_r(&t, &timeinfo)

    var now: time_t = time_t(timestamp)
    var timeinfoNow: tm = tm()
    localtime_r(&now, &timeinfoNow)

    let dayDifference = timeinfo.tm_yday - timeinfoNow.tm_yday

    let hours = timeinfo.tm_hour
    let minutes = timeinfo.tm_min

    if dayDifference == 0 {
        return L.time.todayAt(stringForShortTimestamp(hours: hours, minutes: minutes))
    } else {
        if medium {
            return stringForMediumDate(timestamp: relativeTimestamp)
        } else {
            return stringForFullDate(timestamp: relativeTimestamp)
        }
    }
}



public func stringForShortTimestamp(hours: Int32, minutes: Int32) -> String {
    return LocalizedDateFormatting.stringForShortTimestamp(hours: hours, minutes: minutes)
}

public func stringForDuration(_ duration: Int32) -> String {
    return String.durationTransformed(elapsed: Int(duration))
}

public func stringForFullDate(timestamp: Int32) -> String {
    return LocalizedDateFormatting.stringForFullDate(timestamp: timestamp)
}

public func stringForDate(timestamp: Int32) -> String {
    return LocalizedDateFormatting.stringForDate(timestamp: timestamp)
}

public extension Date {

    var isToday: Bool {
        return CalendarUtils.isSameDate(self, date: Date(), checkDay: true)
    }
    var isTomorrow: Bool {
        return Calendar.current.isDateInTomorrow(self)
    }
}


public func stringForMediumDate(timestamp: Int32) -> String {
    var t: time_t = Int(timestamp)
    var timeinfo = tm()
    localtime_r(&t, &timeinfo);

    let date = Date(timeIntervalSince1970: TimeInterval(timestamp))

    if date.isToday || date.timeIntervalSince1970 < Date().timeIntervalSince1970 {
        return DateUtils.string(forLastSeen: timestamp)
    }

    let time = LocalizedDateFormatting.shortTimeFormatter().string(from: date)

    if date.isTomorrow {
        return L.time.tomorrowAt(time)
    }



    switch timeinfo.tm_mon + 1 {
    case 1:
        return L.time.preciseMediumDateM1("\(timeinfo.tm_mday)", time)
    case 2:
        return L.time.preciseMediumDateM2("\(timeinfo.tm_mday)", time)
    case 3:
        return L.time.preciseMediumDateM3("\(timeinfo.tm_mday)", time)
    case 4:
        return L.time.preciseMediumDateM4("\(timeinfo.tm_mday)", time)
    case 5:
        return L.time.preciseMediumDateM5("\(timeinfo.tm_mday)", time)
    case 6:
        return L.time.preciseMediumDateM6("\(timeinfo.tm_mday)", time)
    case 7:
        return L.time.preciseMediumDateM7("\(timeinfo.tm_mday)", time)
    case 8:
        return L.time.preciseMediumDateM8("\(timeinfo.tm_mday)", time)
    case 9:
        return L.time.preciseMediumDateM9("\(timeinfo.tm_mday)", time)
    case 10:
        return L.time.preciseMediumDateM10("\(timeinfo.tm_mday)", time)
    case 11:
        return L.time.preciseMediumDateM11("\(timeinfo.tm_mday)", time)
    case 12:
        return L.time.preciseMediumDateM12("\(timeinfo.tm_mday)", time)
    default:
        return ""
    }
}

private var sharedDistanceFormatter: MKDistanceFormatter?
public func stringForDistance(distance: CLLocationDistance) -> String {
    let distanceFormatter: MKDistanceFormatter
    if let currentDistanceFormatter = sharedDistanceFormatter {
        distanceFormatter = currentDistanceFormatter
    } else {
        distanceFormatter = MKDistanceFormatter()
        distanceFormatter.unitStyle = .full
        sharedDistanceFormatter = distanceFormatter
    }

    return distanceFormatter.string(fromDistance: distance)
}



public func formatBirthdayToString(day: Int, month: Int, year: Int?) -> String? {
    let calendar = Calendar(identifier: .gregorian)
    let dateYear = year ?? CalendarUtils.yearForNoYear
    guard let date = calendar.date(from: DateComponents(year: dateYear, month: month, day: day)) else { return nil }
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    guard components.year == dateYear, components.month == month, components.day == day else { return nil }

    let dateFormatter = FormatterCache.dateFormatter(year == nil ? "birthday.day" : "birthday.date", { formatter in
        formatter.locale = Locale.current
        formatter.calendar = calendar
        formatter.timeZone = TimeZone.current
        if year == nil {
            formatter.dateFormat = "MMM d"
        } else {
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
        }
    })
    return dateFormatter.string(from: date)
}


public func formatDHm(from seconds: Int32) -> String {
    let d = seconds / 86_400
    let h = (seconds % 86_400) / 3_600
    let m = (seconds % 3_600) / 60

    var parts: [String] = []

    let ds = L.format.timeoutShortDay
    let hs = L.format.timeoutShortHour
    let ms = L.format.timeoutShortMinute

    if d > 0 { parts.append("\(d)\(ds)") }
    if h > 0 || d > 0 { parts.append("\(h)\(hs)") }
    parts.append("\(m)\(ms)")

    return parts.joined(separator: " ")
}

public struct UserPresenceColors {
    public let grayTextColor: NSColor
    public let accentColor: NSColor

    public init(grayTextColor: NSColor, accentColor: NSColor) {
        self.grayTextColor = grayTextColor
        self.accentColor = accentColor
    }
}
