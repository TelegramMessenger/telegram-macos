import XCTest
@testable import InputTextView

final class DigitsOnlyFilterTests: XCTestCase {
    func testMissingAndEmptyCharactersAreDistinct() {
        XCTAssertFalse(digitsOnlyFilterAllows(nil))
        XCTAssertTrue(digitsOnlyFilterAllows(""))
    }

    func testAcceptsASCIIDigitsAndDelete() {
        for input in ["0123456789", "\u{7f}", "1\u{7f}2"] {
            XCTAssertTrue(digitsOnlyFilterAllows(input))
        }
    }

    func testRejectsOtherCharactersAnywhereInTheInput() {
        for input in ["1a2", "+7", "0 ", "\n", "\u{8}", "١", "９"] {
            XCTAssertFalse(digitsOnlyFilterAllows(input))
        }
    }
}
