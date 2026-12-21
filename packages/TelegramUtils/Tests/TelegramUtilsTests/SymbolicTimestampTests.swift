import Foundation
import TelegramUtils
import XCTest

final class SymbolicTimestampTests: XCTestCase {
    private func noon(_ year: Int, _ month: Int, _ day: Int) throws -> Int32 {
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
        return Int32(date.timeIntervalSince1970)
    }

    func testAnniversaryDoesNotReadToday() throws {
        let event = try noon(2022, 6, 3)
        let reference = try noon(2023, 6, 3)
        XCTAssertEqual(stringForRelativeSymbolicTimestamp(relativeTimestamp: event, relativeTo: reference), stringForFullDate(timestamp: event))
        XCTAssertEqual(stringForRelativeSymbolicTimestamp(relativeTimestamp: event, relativeTo: reference, medium: true), stringForMediumDate(timestamp: event))
    }

    func testEqualDayNumbersAcrossLeapYearUseFullDate() throws {
        let event = try noon(2024, 2, 29)
        let reference = try noon(2025, 3, 1)
        XCTAssertEqual(stringForRelativeSymbolicTimestamp(relativeTimestamp: event, relativeTo: reference), stringForFullDate(timestamp: event))
    }

    func testTodayUsesLocalDayWithinYear() throws {
        let event = try noon(2025, 1, 1)
        let today = stringForRelativeSymbolicTimestamp(relativeTimestamp: event, relativeTo: event + 3600)
        XCTAssertNotEqual(today, stringForFullDate(timestamp: event))
        XCTAssertEqual(stringForRelativeSymbolicTimestamp(relativeTimestamp: event, relativeTo: event, medium: true), today)
        XCTAssertEqual(stringForRelativeSymbolicTimestamp(relativeTimestamp: event, relativeTo: event + 86400), stringForFullDate(timestamp: event))
    }
}
