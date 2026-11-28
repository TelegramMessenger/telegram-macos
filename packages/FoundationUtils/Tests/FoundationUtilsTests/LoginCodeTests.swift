import XCTest
@testable import FoundationUtils

final class LoginCodeTests: XCTestCase {
    private func hidden(_ text: String) -> [String] {
        return loginCodeRanges(in: text).map { (text as NSString).substring(with: $0) }
    }

    func testDigitCodesAreHidden() {
        XCTAssertEqual(hidden("Login code: 12345. Do not give this code to anyone, even if they say they are from Telegram!"), ["12345"])
        XCTAssertEqual(hidden("Код для входа в Telegram: 54321. Не давайте этот код никому."), ["54321"])
        XCTAssertEqual(hidden("Your code for Example is 123-456"), ["123-456"])
        XCTAssertEqual(hidden("12345678"), ["12345678"])
        XCTAssertEqual(hidden("12345"), ["12345"])
    }

    func testTextCodesAreHidden() {
        XCTAssertEqual(hidden("Your login code: J9cK2Lp_aXq\n\nDo not give this code to anyone."), ["J9cK2Lp_aXq"])
        XCTAssertEqual(hidden("Login code: XBzykWpTs. Do not give this code to anyone."), ["XBzykWpTs"])
        XCTAssertEqual(hidden("Login code: QWERT."), ["QWERT"])
        XCTAssertEqual(hidden("Код: aB3dE"), ["aB3dE"])
        XCTAssertEqual(hidden("Use AB12CD to sign in"), ["AB12CD"])
    }

    func testOrdinaryWordsStayVisible() {
        XCTAssertEqual(hidden("New login. Device: Telegram Desktop, 5.12\nLocation: Moscow, Russia"), [])
        XCTAssertEqual(hidden("120 new TDesktop strings available for translation!"), ["120"])
        XCTAssertEqual(hidden("Please confirm: Telegram wants access"), [])
        XCTAssertEqual(hidden("Hello 👩🏽‍💻 world"), [])
    }

    func testRangesAreUTF16AndMerged() {
        let text = "👩🏽‍💻 code: A1B2C3D4"
        let ranges = loginCodeRanges(in: text)
        XCTAssertEqual(ranges.count, 1)
        XCTAssertEqual((text as NSString).substring(with: ranges[0]), "A1B2C3D4")
        XCTAssertEqual(text.spoiler(ranges[0]).contains("A1B2"), false)
    }
}
