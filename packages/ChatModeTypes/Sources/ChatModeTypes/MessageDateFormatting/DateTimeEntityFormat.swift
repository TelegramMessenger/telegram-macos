import Foundation
import TelegramCore
import LocalizedDateFormatting

public func formatDateTimeEntity(format: MessageTextEntityType.DateTimeFormat, date: Int32) -> String {
    let currentTimestamp = Int64(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
    switch format {
    case .relative:
        let value = RelativeDateTimeEntityValue(date: date, timestamp: currentTimestamp)
        switch (value.isPast, value.unit) {
        case (true, .seconds):
            return L.formattedDate.secondsAgo(value.value)
        case (true, .minutes):
            return L.formattedDate.minutesAgo(value.value)
        case (true, .hours):
            return L.formattedDate.hoursAgo(value.value)
        case (true, .days):
            return L.formattedDate.daysAgo(value.value)
        case (false, .seconds):
            return L.formattedDate.inSeconds(value.value)
        case (false, .minutes):
            return L.formattedDate.inMinutes(value.value)
        case (false, .hours):
            return L.formattedDate.inHours(value.value)
        case (false, .days):
            return L.formattedDate.inDays(value.value)
        }
    case let .full(timeFormat, dateFormat, dayOfWeek):
        var t: time_t = Int(date)
        var timeinfo = tm()
        localtime_r(&t, &timeinfo)

        var string = ""
        if dayOfWeek {
            string = stringForDayOfWeek(day: Int32(timeinfo.tm_wday), short: dateFormat == .short)
        }
        if let dateFormat {
            if !string.isEmpty {
                string += " "
            }
            switch dateFormat {
            case .short:
                string += stringForEntityShortDate(timeinfo: timeinfo)
            case .long:
                string += stringForEntityLongDate(timeinfo: timeinfo)
            }
        }
        if let timeFormat {
            let timeString: String
            switch timeFormat {
            case .short:
                timeString = LocalizedDateFormatting.stringForShortTimestamp(hours: Int32(timeinfo.tm_hour), minutes: Int32(timeinfo.tm_min))
            case .long:
                timeString = stringForEntityLongTime(date: date)
            }
            if !string.isEmpty {
                string = L.time.atPreciseDate(string, timeString)
            } else {
                string = timeString
            }
        }
        return string
    }
}

private func stringForDayOfWeek(day: Int32, short: Bool) -> String {
    switch day {
    case 0: return short ? L.weekday.shortSunday : L.weekday.sunday
    case 1: return short ? L.weekday.shortMonday : L.weekday.monday
    case 2: return short ? L.weekday.shortTuesday : L.weekday.tuesday
    case 3: return short ? L.weekday.shortWednesday : L.weekday.wednesday
    case 4: return short ? L.weekday.shortThursday : L.weekday.thursday
    case 5: return short ? L.weekday.shortFriday : L.weekday.friday
    case 6: return short ? L.weekday.shortSaturday : L.weekday.saturday
    default: return ""
    }
}

private func stringForEntityLongTime(date: Int32) -> String {
    let formatter = FormatterCache.dateFormatter("time.medium", { formatter in
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
    })
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(date)))
}

private struct ShortDateFormatLayout {
    let template: String?
    let separator: String
    let suffix: String
    let requiresFullYear: Bool
    let monthFirst: Bool
}

private final class ShortDateFormatCache {
    private let lock = NSLock()
    private var cached: ShortDateFormatLayout?

    func layout(for template: String?) -> ShortDateFormatLayout {
        lock.lock()
        if let cached, cached.template == template {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var separator = "/"
        var suffix = ""
        var requiresFullYear = false
        var monthFirst = false
        if let format = template {
            for candidate in [". ", ".", "/", "-"] {
                if format.contains(candidate) {
                    if candidate == ". " {
                        suffix = "."
                        separator = "."
                        requiresFullYear = true
                    } else {
                        separator = candidate
                    }
                    break
                }
            }
            monthFirst = format.contains("M\(separator)d")
        }
        let result = ShortDateFormatLayout(
            template: template,
            separator: separator,
            suffix: suffix,
            requiresFullYear: requiresFullYear,
            monthFirst: monthFirst
        )
        lock.lock()
        cached = result
        lock.unlock()
        return result
    }
}

private let shortDateFormatCache = ShortDateFormatCache()

private let twoDigitNumbers: [String] = (0 ..< 100).map { value in
    let tens = Character(UnicodeScalar(48 + value / 10)!)
    let ones = Character(UnicodeScalar(48 + value % 10)!)
    return String([tens, ones])
}

@inline(__always)
private func appendPaddedInt(_ value: Int, to output: inout String) {
    if value >= 0 && value < 100 {
        output += twoDigitNumbers[value]
    } else {
        output += String(value)
    }
}

private func stringForEntityShortDate(timeinfo: tm) -> String {
    let layout = shortDateFormatCache.layout(for: FormatterCache.dateFormat(fromTemplate: "MdY"))
    let day = Int(timeinfo.tm_mday)
    let month = Int(timeinfo.tm_mon + 1)
    let fullYear = Int(timeinfo.tm_year) + 1900
    let year = layout.requiresFullYear ? fullYear : ((fullYear % 100) + 100) % 100
    var output = ""
    output.reserveCapacity(12)
    if layout.monthFirst {
        appendPaddedInt(month, to: &output)
        output += layout.separator
        appendPaddedInt(day, to: &output)
    } else {
        appendPaddedInt(day, to: &output)
        output += layout.separator
        appendPaddedInt(month, to: &output)
    }
    output += layout.separator
    appendPaddedInt(year, to: &output)
    if !layout.suffix.isEmpty {
        output += layout.suffix
    }
    return output
}

private func stringForEntityLongDate(timeinfo: tm) -> String {
    let dayString = "\(timeinfo.tm_mday)"
    let yearString = "\(2000 + timeinfo.tm_year - 100)"
    switch timeinfo.tm_mon + 1 {
    case 1: return L.formattedDate.longDateM1(dayString, yearString)
    case 2: return L.formattedDate.longDateM2(dayString, yearString)
    case 3: return L.formattedDate.longDateM3(dayString, yearString)
    case 4: return L.formattedDate.longDateM4(dayString, yearString)
    case 5: return L.formattedDate.longDateM5(dayString, yearString)
    case 6: return L.formattedDate.longDateM6(dayString, yearString)
    case 7: return L.formattedDate.longDateM7(dayString, yearString)
    case 8: return L.formattedDate.longDateM8(dayString, yearString)
    case 9: return L.formattedDate.longDateM9(dayString, yearString)
    case 10: return L.formattedDate.longDateM10(dayString, yearString)
    case 11: return L.formattedDate.longDateM11(dayString, yearString)
    case 12: return L.formattedDate.longDateM12(dayString, yearString)
    default: return ""
    }
}
