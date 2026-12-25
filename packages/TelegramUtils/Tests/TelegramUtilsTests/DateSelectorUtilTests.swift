import Foundation
import Localization
import PlatformServices
import TelegramCore
import TelegramUtils
import XCTest

final class DateSelectorUtilTests: XCTestCase {
    func testFixedDateAndTimeFormattersKeepTheirStyles() {
        let cases: [(DateFormatter, DateFormatter.Style, DateFormatter.Style, String?)] = [
            (DateSelectorUtil.chatDateFormatter, .none, .short, nil),
            (DateSelectorUtil.chatFullDateFormatter, .medium, .medium, nil),
            (DateSelectorUtil.mediaMediumDate, .medium, .none, nil),
            (DateSelectorUtil.mediaDate, .none, .none, "MMMM yyyy"),
            (DateSelectorUtil.mediaFileDate, .none, .none, "MMM d, yyyy"),
            (DateSelectorUtil.timerShortFormatter, .none, .short, nil)
        ]
        for (formatter, date, time, pattern) in cases {
            XCTAssertEqual(formatter.dateStyle, date)
            XCTAssertEqual(formatter.timeStyle, time)
            if let pattern { XCTAssertEqual(formatter.dateFormat, pattern) }
            XCTAssertEqual(formatter.locale.identifier, SystemLanguage.formats.identifier)
        }
    }

    func testRelativeDayStartsAtLocalMidnight() {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        for identifier in ["UTC", "Asia/Dubai", "America/Los_Angeles", "Pacific/Kiritimati"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            let calendar = Calendar(identifier: .gregorian)
            let start = calendar.startOfDay(for: Date())
            let end = calendar.date(byAdding: .day, value: 1, to: start)!
            let day = DateFormatter()
            day.locale = Locale(identifier: appCurrentLanguage.languageCode)
            day.dateFormat = "MMM d, yyyy"
            for date in [start.addingTimeInterval(-1), start, end.addingTimeInterval(-1), end] {
                let expected = date >= start && date < end ? "Today" : day.string(from: date)
                XCTAssertEqual(DateSelectorUtil.formatDay(date), expected, identifier)
            }
        }
    }

    func testDayAndRelativeDayFollowTheCurrentLanguage() {
        func install(_ code: String) {
            let component = LocalizationComponent(languageCode: code, localizedName: code == "en" ? "English" : code, localization: .init(version: 1, entries: []), customPluralizationCode: nil)
            applyUILocalization(.init(primaryComponent: component, secondaryComponent: nil))
        }
        defer { install("en") }
        let past = Date(timeIntervalSince1970: 1_600_000_000)
        let today = Date()
        for (code, name) in [("en", "Today"), ("fr", "Aujourd’hui"), ("de", "Heute"), ("ru", "Сегодня"), ("ar", "اليوم"), ("ja", "今日"), ("en", "Today")] {
            install(code)
            let day = DateFormatter()
            day.locale = Locale(identifier: code)
            day.dateFormat = "MMM d, yyyy"
            XCTAssertEqual(DateSelectorUtil.formatDay(past), day.string(from: past))
            XCTAssertEqual(DateSelectorUtil.formatDay(today).lowercased(), name.lowercased())
        }
    }
}
