import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Localization
import SwiftSignalKit
#if SHARE
import TelegramThemeShare
import TelegramContextShare
#else
import TelegramTheme
import TelegramContext
#endif

public func autoremoveLocalized(_ ttl: Int, roundToCeil: Bool = false) -> String {
    var localized: String = ""
     if ttl <= 59 {
        localized = L.timer.seconds(ttl)
    } else if ttl <= 3599 {
        localized = L.timer.minutes(ttl / 60)
    } else if ttl <= 86399 {
        localized = L.timer.hours(ttl / 60 / 60)
    } else if ttl <= 604799 {
        if roundToCeil {
            localized = L.timer.days(Int(ceil(Float(ttl) / 60 / 60 / 24)))
        } else {
            localized = L.timer.days(ttl / 60 / 60 / 24)
        }
    } else {
        if roundToCeil {
            localized = L.timer.weeks(Int(ceil(Float(ttl) / 60 / 60 / 24 / 7)))
        } else {
            let weeks = ttl / 60 / 60 / 24 / 7
            if weeks >= 4 {
                localized = L.timer.months(weeks / 4)
            } else {
                localized = L.timer.weeks(weeks)
            }
        }
    }
    return localized
}

public func shortTimeIntervalString(value: Int32) -> String {
    if value < 60 {
        return L.messageTimer.shortSeconds("\(max(1, value))")
    } else if value < 60 * 60 {
        return L.messageTimer.shortMinutes("\(max(1, value / 60))")
    } else if value < 60 * 60 * 24 {
        return L.messageTimer.shortHours("\(max(1, value / (60 * 60)))")
    } else if value <= 60 * 60 * 24 * 7 {
        return L.messageTimer.shortDays("\(max(1, value / (60 * 60 * 24)))")
    } else {
        let weeks = max(1, value / (60 * 60 * 24 * 7))
        if weeks < 4 {
            return L.messageTimer.shortWeeks("\(weeks)")
        } else {
            return L.messageTimer.shortMonths("\(weeks / 4)")
        }
    }
}

public func slowModeTooltipText(_ timeout: Int32) -> String {
    let minutes = timeout / 60
    let seconds = timeout % 60
    return L.channel.slowModeToolTip(minutes < 10 ? "0\(minutes)" : "\(minutes)", seconds < 10 ? "0\(seconds)" : "\(seconds)")
}

public enum TimeIntervalUnit: String {
    case seconds, minutes, hours, days, weeks, months, years

    public static func components(for value: Int, months: Bool = false) -> (unit: Self, count: Int) {
        if value < 60 { return (.seconds, value) }
        if value < 3600 { return (.minutes, value / 60) }
        if value < 86400 { return (.hours, value / 3600) }
        if value < 7 * 86400 { return (.days, value / 86400) }
        if value < 30 * 86400 { return (.weeks, value / (7 * 86400)) }
        if value < 360 * 86400 || months { return (.months, value / (30 * 86400)) }
        return (.years, max(1, value / (365 * 86400)))
    }
}

public func timeIntervalString(_ value: Int, months: Bool = false) -> String {
    let (unit, count) = TimeIntervalUnit.components(for: value, months: months)
    switch unit {
    case .seconds: return L.timer.seconds(count)
    case .minutes: return L.timer.minutes(count)
    case .hours: return L.timer.hours(count)
    case .days: return L.timer.days(count)
    case .weeks: return L.timer.weeks(count)
    case .months: return L.timer.months(count)
    case .years: return L.timer.years(count)
    }
}

public func timerText(_ durationValue: Int, addminus: Bool = true) -> String {

    let duration = abs(durationValue)
    let days = Int(duration) / (3600 * 24)
    let hours = (Int(duration) - (days * 3600 * 24)) / 3600
    let minutes = Int(duration) / 60 % 60
    let seconds = Int(duration) % 60



    var formatted: String
    if days >= 1 {
        formatted = timeIntervalString(duration)
    } else if days != 0 {
        formatted = String(format:"%d:%02i:%02i:%02i", days, hours, minutes, seconds)
    } else if hours != 0 {
        formatted = String(format:"%02i:%02i:%02i", hours, minutes, seconds)
    } else {
        formatted = String(format:"%02i:%02i", minutes, seconds)
    }
    if addminus {
        return durationValue < 0 ? "-" + formatted : formatted
    } else {
        return formatted
    }
}
