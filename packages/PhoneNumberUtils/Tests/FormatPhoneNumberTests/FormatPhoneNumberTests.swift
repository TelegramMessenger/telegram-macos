import XCTest
@testable import PhoneNumberFormat

final class FormatPhoneNumberTests: XCTestCase {
    private func digits(_ string: String) -> String {
        return String(string.filter { ("0"..."9").contains($0) })
    }

    func testAnonymousNumberKeepsBothLeadingZerosAsTyped() {
        XCTAssertEqual(formatPhoneNumber("+8880032 6587"), "+888 0032 6587")
    }

    func testAnonymousNumberWithoutSeparatorsKeepsItsZeros() {
        XCTAssertEqual(formatPhoneNumber("88800326587"), "+888 00326587")
        XCTAssertEqual(formatPhoneNumber("+8880001234567"), "+888 0001234567")
        XCTAssertEqual(formatPhoneNumber("+888000123"), "+888 000123")
    }

    func testFormattingNeverChangesTheDigits() {
        let inputs = [
            "+8880032 6587", "88800326587", "+888 0326587", "+8880001234567", "+888000123",
            "+79991234567", "+14155552671", "+442079460958", "+390612345678", "+998901234567",
            "+4915112345678", "42777",
        ]
        for input in inputs {
            XCTAssertEqual(digits(formatPhoneNumber(input)), digits(input), input)
        }
    }

    func testOrdinaryNumbersFormatAsBefore() {
        XCTAssertEqual(formatPhoneNumber("+888 0326587"), "+888 0326587")
        XCTAssertEqual(formatPhoneNumber("+79991234567"), "+7 999 123-45-67")
        XCTAssertEqual(formatPhoneNumber("+14155552671"), "+1 415-555-2671")
        XCTAssertEqual(formatPhoneNumber("+442079460958"), "+44 20 7946 0958")
        XCTAssertEqual(formatPhoneNumber("+390612345678"), "+39 06 1234 5678")
        XCTAssertEqual(formatPhoneNumber("+998901234567"), "+998 90 123 45 67")
        XCTAssertEqual(formatPhoneNumber("+4915112345678"), "+49 1511 2345678")
        XCTAssertEqual(formatPhoneNumber("42777"), "42777")
    }
}
