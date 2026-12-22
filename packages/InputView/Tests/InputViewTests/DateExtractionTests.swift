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

    func testOrdinaryWordsAfterANumberAreNotTimeUnits() {
        for text in ["see you on the 1st", "I have 5 stickers", "I got 100 stars", "buy 3 messages", "5 tags", "2 sons", "4 monkeys", "7 oysters"] {
            XCTAssertTrue(matched(text).isEmpty, text)
        }
    }

    func testGermanSpanishAndUzbekUnitsAreStillDetected() {
        XCTAssertEqual(matched("in 3 Stunden"), ["in 3 Stunden"])
        XCTAssertEqual(matched("in 2 Std."), ["in 2 Std."])
        XCTAssertEqual(matched("in 3 Tagen"), ["in 3 Tagen"])
        XCTAssertEqual(matched("en 3 meses"), ["en 3 meses"])
        XCTAssertEqual(matched("in 2 months"), ["in 2 months"])
        XCTAssertEqual(matched("ichida 10 soniya"), ["ichida 10 soniya"])
        XCTAssertEqual(matched("2 oy"), ["2 oy"])
        XCTAssertEqual(matched("2 oydan keyin"), ["2 oydan"])
        XCTAssertEqual(matched("1 mese"), ["1 mese"])
        XCTAssertEqual(matched("3 mesi"), ["3 mesi"])
        XCTAssertEqual(matched("3 mesece"), ["3 mesece"])
    }

    func testHugeMonthCountsLeadFarIntoTheFuture() {
        for count in ["1000000000000000000", "99999999999999999999", String(repeating: "9", count: 400)] {
            for text in ["in \(count) months", "\(count) months"] {
                let dates = extractDates(from: text, referenceDate: referenceDate)
                XCTAssertEqual(dates.count, 1, text)
                XCTAssertTrue(dates.allSatisfy { $0.date.timeIntervalSince1970 > Double(Int32.max) }, text)
            }
        }
    }
}
