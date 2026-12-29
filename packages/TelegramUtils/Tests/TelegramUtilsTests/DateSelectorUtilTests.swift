import Foundation
import Localization
import PlatformServices
import TelegramCore
import TelegramUtils
import XCTest
#if os(Windows)
import CRT
#endif

final class DateSelectorUtilTests: XCTestCase {
    func testFixedDateAndTimeFormattersKeepTheirStyles() {
        let cases: [(DateFormatter, DateFormatter.Style, DateFormatter.Style)] = [
            (DateSelectorUtil.chatDateFormatter, .none, .short),
            (DateSelectorUtil.chatFullDateFormatter, .medium, .medium)
        ]
        for (formatter, date, time) in cases {
            XCTAssertEqual(formatter.dateStyle, date)
            XCTAssertEqual(formatter.timeStyle, time)
            XCTAssertEqual(formatter.locale.identifier, SystemLanguage.formats.identifier)
        }
    }

    func testTheTimeOfAMessageFollowsTheZoneOfTheSystem() throws {
        func setSystemZone(_ name: String?) {
            #if os(Windows)
            _ = _putenv_s("TZ", name ?? "")
            #else
            if let name { setenv("TZ", name, 1) } else { unsetenv("TZ") }
            #endif
            NSTimeZone.resetSystemTimeZone()
        }
        let previous = ProcessInfo.processInfo.environment["TZ"]
        defer { setSystemZone(previous) }
        NSTimeZone.default = .autoupdatingCurrent
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        for identifier in ["Asia/Dubai", "America/Los_Angeles", "Asia/Tokyo"] {
            setSystemZone(identifier)
            let time = shortTimeReference(try XCTUnwrap(TimeZone(identifier: identifier))).string(from: date), clock = Calendar.current.dateComponents([.hour, .minute], from: date)
            XCTAssertEqual(DateSelectorUtil.chatDateFormatter.string(from: date), time, identifier)
            XCTAssertEqual(DateSelectorUtil.shortFormatTime(date), time, identifier)
            XCTAssertEqual(stringForShortTimestamp(hours: Int32(clock.hour!), minutes: Int32(clock.minute!)), time, identifier)
        }
    }

    private func expectedDay(_ date: Date) -> String {
        let day = DateFormatter()
        day.locale = SystemLanguage.formats(for: appCurrentLanguage.languageCode)
        day.setLocalizedDateFormatFromTemplate("yMMMd")
        return day.string(from: date)
    }

    func testRelativeDayStartsAtLocalMidnight() {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        for identifier in ["UTC", "Asia/Dubai", "America/Los_Angeles", "Pacific/Kiritimati"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            let day = Calendar(identifier: .gregorian).dateInterval(of: .day, for: Date())!
            for date in [day.start.addingTimeInterval(-1), day.start, day.end.addingTimeInterval(-1), day.end] {
                let expected = date >= day.start && date < day.end ? "Today" : expectedDay(date)
                XCTAssertEqual(DateSelectorUtil.formatDay(date), expected, identifier)
            }
        }
    }

    private func install(_ code: String) {
        let component = LocalizationComponent(languageCode: code, localizedName: code == "en" ? "English" : code, localization: .init(version: 1, entries: []), customPluralizationCode: nil)
        applyUILocalization(.init(primaryComponent: component, secondaryComponent: nil))
    }

    #if os(Linux) || os(Windows)
    func testDistancesBirthdaysAndDaysFollowTheAppLanguage() {
        defer { install("en"); SystemLanguage.refresh() }
        let birthday = TelegramBirthday(day: 5, month: 1, year: nil)
        install("en")
        SystemLanguage.refresh(SystemLanguage(preferred: ["ru-RU"]))
        XCTAssertTrue(["5 kilometres", "5 kilometers"].contains(stringForDistance(distance: 5000)), "English kilometres")
        XCTAssertTrue(birthday.formatted.contains("Jan"))
        install("zz")
        XCTAssertTrue(["0 metres", "0 meters"].contains(stringForDistance(distance: 0.5)), "English metres")
        SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"]))
        install("ru")
        XCTAssertEqual([1609, 3215, 8047].map(stringForDistance), ["1 миля", "2 мили", "5 миль"])
        XCTAssertTrue(birthday.formatted.contains("янв"))
        for (region, code, text) in [("en-US", "en", "May 3, 2021"), ("en-GB", "en", "3 May 2021"), ("de-DE", "de", "3. Mai 2021"), ("en-US", "ru", "3 мая 2021\u{A0}г."), ("ja-JP", "ja", "2021年5月3日")] {
            SystemLanguage.refresh(SystemLanguage(preferred: [region]))
            install(code)
            XCTAssertEqual(DateSelectorUtil.formatDay(DateComponents(calendar: Calendar(identifier: .gregorian), year: 2021, month: 5, day: 3).date!), text)
        }
    }
    #endif

    func testDayAndRelativeDayFollowTheCurrentLanguage() {
        defer { install("en") }
        let past = Date(timeIntervalSince1970: 1_600_000_000)
        for (code, name) in [("en", "Today"), ("fr", "Aujourd’hui"), ("de", "Heute"), ("ru", "Сегодня"), ("ar", "اليوم"), ("ja", "今日"), ("en", "Today")] {
            install(code)
            XCTAssertEqual(DateSelectorUtil.formatDay(past), expectedDay(past), code)
            XCTAssertEqual(DateSelectorUtil.formatDay(Date()).lowercased(), name.lowercased())
        }
    }
}
