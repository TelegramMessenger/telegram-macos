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
}
