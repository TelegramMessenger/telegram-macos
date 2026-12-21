import Foundation
import ChatModeTypes
import TelegramCore
import XCTest

final class DateTimeEntityFormatTests: XCTestCase {
    func testShortDateEntityFormatsPre2000YearsWithoutNegativeNumbers() {
        let format: MessageTextEntityType.DateTimeFormat = .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false)
        let pre2000: [(date: Int32, expectedTwoDigit: String, expectedFourDigit: String)] = [
            (86_400, "70", "1970"),
            (803_174_400, "95", "1995"),
            (930_000_000, "99", "1999"),
        ]
        for entry in pre2000 {
            let formatted = formatDateTimeEntity(format: format, date: entry.date)
            XCTAssertFalse(formatted.contains("/-"), "unexpected negative year in \(formatted)")
            XCTAssertFalse(formatted.contains(".-"), "unexpected negative year in \(formatted)")
            XCTAssertFalse(formatted.contains("--"), "unexpected negative year in \(formatted)")
            let trimmed = formatted.hasSuffix(".") ? String(formatted.dropLast()) : formatted
            XCTAssertTrue(
                trimmed.hasSuffix(entry.expectedTwoDigit) || trimmed.hasSuffix(entry.expectedFourDigit),
                "expected year \(entry.expectedTwoDigit)/\(entry.expectedFourDigit) in \(formatted)"
            )
        }
        let year2000 = formatDateTimeEntity(format: format, date: 946_771_200)
        let trimmed2000 = year2000.hasSuffix(".") ? String(year2000.dropLast()) : year2000
        XCTAssertTrue(trimmed2000.hasSuffix("00") || trimmed2000.hasSuffix("2000"), "unexpected 2000 output: \(year2000)")
    }
}
