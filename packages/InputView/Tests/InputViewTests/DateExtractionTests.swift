import Foundation
import XCTest
@testable import InputView

final class DateExtractionTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 0)

    private func matched(_ text: String) -> [String] {
        extractDates(from: text, referenceDate: referenceDate).map { (text as NSString).substring(with: NSRange($0.range)) }
    }

    func testRussianYearIsNotDetectedAsHour() {
        XCTAssertTrue(matched("через 1 год").isEmpty)
        XCTAssertEqual(matched("через 1 год = через 60 минут"), ["через 60 минут"])
    }

    func testRussianUkrainianAndBelarusianHoursAreDetected() {
        XCTAssertEqual(matched("через 1 час"), ["через 1 час"])
        XCTAssertEqual(matched("через 2 години"), ["через 2 години"])
        XCTAssertEqual(matched("за годину"), ["за годину"])
        XCTAssertEqual(matched("через 5 годин"), ["через 5 годин"])
        XCTAssertEqual(matched("праз 1 гадзіну"), ["праз 1 гадзіну"])
    }

    func testNextMonthDayIsClampedToTheLengthOfThatMonth() {
        let calendar = Calendar.current
        let january = calendar.date(from: DateComponents(year: 2025, month: 1, day: 15))!
        let dates = extractDates(from: "next month on the 31", referenceDate: january)
        XCTAssertEqual(dates.count, 1)
        let components = calendar.dateComponents([.year, .month, .day], from: dates[0].date)
        XCTAssertEqual(components.month, 2)
        XCTAssertEqual(components.day, 28)
    }
}
