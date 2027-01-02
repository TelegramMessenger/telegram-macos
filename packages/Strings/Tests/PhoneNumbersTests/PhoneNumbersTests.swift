import XCTest
import PhoneNumbers

final class PhoneNumbersTests: XCTestCase {
    func testBridgeReadsAndFormatsNumbersThroughRust() {
        let number = PhoneNumber("7\u{A0}(999) 123-45-67 x5")
        XCTAssertEqual(number?.callingCode, 7)
        XCTAssertEqual(number?.international, "+7 999 123-45-67 ext. 5")
        XCTAssertEqual(number?.regionCode, "RU")
        XCTAssertNil(PhoneNumber("7999")?.regionCode)
        XCTAssertNil(PhoneNumber("0123456789"))
        XCTAssertEqual(PhoneNumber.withDigitsAsTyped("8880032 6587"), "+888 0032 6587")
    }
}
