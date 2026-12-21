import Foundation

public enum LocalizedDateFormatting {
    private static let preciseDateByMonth: [(String, String, String) -> String] = [
        L.time.preciseDateM1, L.time.preciseDateM2, L.time.preciseDateM3,
        L.time.preciseDateM4, L.time.preciseDateM5, L.time.preciseDateM6,
        L.time.preciseDateM7, L.time.preciseDateM8, L.time.preciseDateM9,
        L.time.preciseDateM10, L.time.preciseDateM11, L.time.preciseDateM12,
    ]

    public static func stringForShortTimestamp(hours: Int32, minutes: Int32) -> String {
        guard let date = Calendar.current.date(from: DateComponents(hour: Int(hours), minute: Int(minutes))) else { return "" }
        return shortTimeFormatter().string(from: date)
    }

    public static func shortTimeFormatter() -> DateFormatter {
        FormatterCache.dateFormatter("time.short") {
            $0.dateStyle = .none
            $0.timeStyle = .short
        }
    }

    public static func stringForFullDate(timestamp: Int32) -> String {
        let info = localTime(timestamp)
        return stringForPreciseDate(info, year: "\(2000 + info.tm_year - 100)")
    }

    public static func stringForDate(timestamp: Int32) -> String {
        stringForPreciseDate(localTime(timestamp), year: "")
    }

    private static func localTime(_ timestamp: Int32) -> tm {
        var t = time_t(timestamp)
        var info = tm()
        localtime_r(&t, &info)
        return info
    }

    private static func stringForPreciseDate(_ timeinfo: tm, year: String) -> String {
        let index = Int(timeinfo.tm_mon)
        guard preciseDateByMonth.indices.contains(index) else { return "" }
        return preciseDateByMonth[index]("\(timeinfo.tm_mday)", year, stringForShortTimestamp(hours: Int32(timeinfo.tm_hour), minutes: Int32(timeinfo.tm_min)))
    }
}
