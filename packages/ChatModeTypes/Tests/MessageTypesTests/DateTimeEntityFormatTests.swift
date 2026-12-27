import Foundation
import FoundationUtils
@testable import MessageTypes
import TelegramCore
import XCTest

final class DateTimeEntityFormatTests: XCTestCase {
    func testShortDateEntityFormatsYearsWithoutNegativeNumbers() {
        let format: MessageTextEntityType.DateTimeFormat = .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false)
        let dates: [(date: Int32, expectedTwoDigit: String, expectedFourDigit: String)] = [
            (86_400, "70", "1970"),
            (803_174_400, "95", "1995"),
            (930_000_000, "99", "1999"),
            (946_771_200, "00", "2000"),
        ]
        for entry in dates {
            let formatted = formatDateTimeEntity(format: format, date: entry.date)
            XCTAssertFalse(formatted.contains("/-"), "unexpected negative year in \(formatted)")
            XCTAssertFalse(formatted.contains(".-"), "unexpected negative year in \(formatted)")
            XCTAssertFalse(formatted.contains("--"), "unexpected negative year in \(formatted)")
            let trimmed = formatted.hasSuffix(".") ? String(formatted.dropLast()) : formatted
            XCTAssertTrue(
                trimmed.hasSuffix(entry.expectedTwoDigit) || trimmed.hasSuffix(entry.expectedFourDigit) || trimmed.hasPrefix(entry.expectedFourDigit),
                "expected year \(entry.expectedTwoDigit)/\(entry.expectedFourDigit) in \(formatted)"
            )
        }
    }

    func testShortDateFollowsTheOrderOfTheRegion() {
        var date = tm()
        (date.tm_year, date.tm_mon, date.tm_mday) = (126, 4, 7)
        for (template, expected) in [("y-MM-dd", "2026-05-07"), ("y. M. d.", "2026.05.07."), ("M/d/y", "05/07/26"), ("d. M. y", "07.05.2026.")] {
            XCTAssertEqual(stringForEntityShortDate(timeinfo: date, format: DateUtils.ShortDate(template)), expected)
        }
    }
}
