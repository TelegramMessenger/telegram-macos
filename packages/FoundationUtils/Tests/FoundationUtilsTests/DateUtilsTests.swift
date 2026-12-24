@testable import FoundationUtils
import Foundation
import XCTest

final class DateUtilsTests: XCTestCase {
    private let texts = ["Time.today": "today", "Time.yesterday": "yesterday", "Time.at": "at", "Time.justnow": "just now", "Time.agoMinute": "{date} minute ago", "Time.agoMinutes": "{date} minutes ago",
                         "Time.agoHour": "{date} hour ago", "Time.agoHours": "{date} hours ago"]
    private let styles = [DateStyle(uses12hFormat: true, monthFirst: true, separator: "/"), DateStyle(uses12hFormat: false, monthFirst: false, separator: "."), DateStyle(uses12hFormat: true, monthFirst: false, separator: "-")]

    override func tearDown() {
        unsetenv("TZ")
        tzset()
    }

    private func text(_ key: String) -> String { texts[key] ?? key }

    private func local(_ time: Int) -> tm {
        var time = time_t(time), parts = tm()
        localtime_r(&time, &parts)
        return parts
    }

    private enum Label: CaseIterable { case list, lastSeen, relative }

    private func old(_ label: Label, _ timestamp: Int32, _ now: Int, _ style: DateStyle) -> String {
        let date = local(Int(timestamp)), today = local(now), separator = style.separator, isMorning = date.tm_hour < 12
        let day = style.monthFirst ? String(format: "%d\(separator)%d\(separator)%02d", date.tm_mon + 1, date.tm_mday, date.tm_year - 100) : String(format: "%d\(separator)%02d\(separator)%02d", date.tm_mday, date.tm_mon + 1, date.tm_year - 100)
        let hour = isMorning ? (date.tm_hour == 0 ? 12 : date.tm_hour) : (date.tm_hour - 12 == 0 ? 12 : date.tm_hour - 12)
        let time = style.uses12hFormat ? String(format: isMorning ? "%d:%02d AM" : "%d:%02d PM", hour, date.tm_min) : String(format: "%02d:%02d", date.tm_hour, date.tm_min)
        if date.tm_year != today.tm_year { return day }
        let days = date.tm_yday - today.tm_yday, minutes = (now - Int(timestamp)) / 60, hours = (now - Int(timestamp)) / 3600
        switch label {
        case .list:
            if days == 0 { return time }
            return days > -7 && days <= -1 ? "Weekday.Short" + ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][Int(date.tm_wday)] : day
        case .lastSeen:
            return days == 0 || days == -1 ? "\(days == 0 ? "today" : "yesterday") at \(time)" : day
        case .relative:
            if days == 0, hours <= 23 {
                if minutes < 1 { return "just now" }
                if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
                return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
            }
            return days == 0 || days == -1 ? (days == 0 ? "" : "yesterday ") + "at \(time)" : day
        }
    }

    func testLabelsMatchTheOldCodeInManyZonesAndMoments() {
        var random = SystemRandomNumberGenerator(), compared = 0
        for zone in ["UTC", "America/New_York", "Asia/Kolkata", "Pacific/Chatham", "Australia/Lord_Howe", "America/Sao_Paulo"] {
            setenv("TZ", zone, 1)
            tzset()
            for index in 0 ..< 1500 {
                let now = Int.random(in: 0 ... 2_100_000_000, using: &random), span = [90, 7200, 200_000, 900_000, 40_000_000][index % 5]
                let timestamp = index % 50 == 0 ? [Int32.min, -1, 0, .max][index / 50 % 4] : Int32(clamping: now + Int.random(in: -span ... span / 4, using: &random))
                let style = styles[index % styles.count]
                XCTAssertEqual(style.listDate(timestamp, now: now, text), old(.list, timestamp, now, style), "\(zone) \(timestamp) \(now)")
                XCTAssertEqual(style.lastSeen(timestamp, now: now, text), old(.lastSeen, timestamp, now, style), "\(zone) \(timestamp) \(now)")
                XCTAssertEqual(style.relativeLastSeen(timestamp, now: now, text), old(.relative, timestamp, now, style), "\(zone) \(timestamp) \(now)")
                compared += 3
            }
        }
        XCTAssertEqual(compared, 27_000)
    }

    func testTheStyleComesFromTheLocale() {
        for (name, uses12h, monthFirst, separator) in [("en_US", true, true, "/"), ("de_DE", false, false, "."), ("en_GB", false, false, "/"), ("nl_NL", false, false, "-")] {
            let style = DateStyle(Locale(identifier: name))
            XCTAssertEqual([style.uses12hFormat, style.monthFirst], [uses12h, monthFirst], name)
            XCTAssertEqual(style.separator, separator, name)
        }
    }

    func testTheTextsComeFromTheApp() {
        let before = DateUtils.localize
        defer { DateUtils.localize = before }
        DateUtils.localize = { "<\($0)>" }
        XCTAssertEqual(DateUtils.string(forRelativeLastSeen: Int32(Date().timeIntervalSince1970)), "<Time.justnow>")
    }
}
