import Foundation
import Localization

public enum LocalizedDateFormatting {
    public static func stringForShortTimestamp(hours: Int32, minutes: Int32) -> String {
        var components = DateComponents()
        components.hour = Int(hours)
        components.minute = Int(minutes)
        components.timeZone = TimeZone.current
        guard let date = Calendar.current.date(from: components) else {
            return ""
        }
        return shortTimeFormatter().string(from: date)
    }

    public static func shortTimeFormatter() -> DateFormatter {
        return FormatterCache.dateFormatter("time.short", { formatter in
            formatter.dateStyle = .none
            formatter.timeStyle = .short
        })
    }

    public static func stringForFullDate(timestamp: Int32) -> String {
        var t: time_t = Int(timestamp)
        var timeinfo = tm()
        localtime_r(&t, &timeinfo)
        return stringForPreciseDate(timeinfo, year: "\(2000 + timeinfo.tm_year - 100)")
    }

    public static func stringForDate(timestamp: Int32) -> String {
        var t: time_t = Int(timestamp)
        var timeinfo = tm()
        localtime_r(&t, &timeinfo)
        return stringForPreciseDate(timeinfo, year: "")
    }

    private static func stringForPreciseDate(_ timeinfo: tm, year: String) -> String {
        let month = timeinfo.tm_mon + 1
        guard month >= 1 && month <= 12 else {
            return ""
        }
        let day = "\(timeinfo.tm_mday)"
        let time = stringForShortTimestamp(hours: Int32(timeinfo.tm_hour), minutes: Int32(timeinfo.tm_min))
        switch month {
        case 1: return L.time.preciseDateM1(day, year, time)
        case 2: return L.time.preciseDateM2(day, year, time)
        case 3: return L.time.preciseDateM3(day, year, time)
        case 4: return L.time.preciseDateM4(day, year, time)
        case 5: return L.time.preciseDateM5(day, year, time)
        case 6: return L.time.preciseDateM6(day, year, time)
        case 7: return L.time.preciseDateM7(day, year, time)
        case 8: return L.time.preciseDateM8(day, year, time)
        case 9: return L.time.preciseDateM9(day, year, time)
        case 10: return L.time.preciseDateM10(day, year, time)
        case 11: return L.time.preciseDateM11(day, year, time)
        default: return L.time.preciseDateM12(day, year, time)
        }
    }
}
