import Foundation
import PlatformServices
import TelegramCore
@testable import TelegramUtils
import XCTest

final class BirthdayFormattingTests: XCTestCase {
    func testBirthdaysKeepTheirCalendarDayAcrossViewerTimeZones() throws {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let reference = DateFormatter()
        reference.locale = SystemLanguage.formats
        reference.calendar = calendar
        reference.timeZone = calendar.timeZone
        reference.dateStyle = .medium
        let december = try XCTUnwrap(calendar.date(from: DateComponents(year: 2011, month: 12, day: 30)))
        let expectedDate = reference.string(from: december)
        reference.setLocalizedDateFormatFromTemplate("MMMd")
        let leapDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2000, month: 2, day: 29)))
        let expectedDay = reference.string(from: leapDay)

        for zone in ["UTC", "Pacific/Chatham", "Pacific/Apia", "Pacific/Kiritimati", "America/Los_Angeles"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            XCTAssertEqual(formatBirthdayToString(day: 30, month: 12, year: 2011), expectedDate, zone)
            XCTAssertEqual(formatBirthdayToString(day: 29, month: 2, year: nil), expectedDay, zone)
            XCTAssertNil(formatBirthdayToString(day: 29, month: 2, year: 2001), zone)
            XCTAssertNil(formatBirthdayToString(day: 31, month: 4, year: nil), zone)
        }
    }

    func testABirthdayWithoutAYearHasTheOrderOfItsLanguage() {
        for (locale, text) in [("en_US", "Jan 5"), ("en_GB", "5 Jan"), ("de_DE", "5. Jan."), ("fr_FR", "5 janv."), ("ja_JP", "1月5日")] {
            XCTAssertEqual(formatBirthdayToString(day: 5, month: 1, year: nil, locale: Locale(identifier: locale)), text)
        }
    }

    func testAHiddenYearStaysHiddenAfterThePicker() throws {
        for (year, expected): (Int32?, Int32?) in [(nil, nil), (1, nil), (1995, 1995)] {
            let picked = try XCTUnwrap(TelegramBirthday(day: 3, month: 6, year: year).dateForPicker)
            XCTAssertEqual(picked.birthday, TelegramBirthday(day: 3, month: 6, year: expected))
        }
    }
}
