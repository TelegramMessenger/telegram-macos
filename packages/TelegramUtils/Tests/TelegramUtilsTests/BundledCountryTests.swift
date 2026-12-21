import Foundation
@testable import TelegramUtils
import XCTest

final class BundledCountryTests: XCTestCase {
    func testEachBundledLineProducesOneCountryWithoutAPhoneMask() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let file = directory.appendingPathComponent("../../../../Resources/data/PhoneCountries.txt")
        let text = try String(contentsOf: file, encoding: .utf8)
        let rows = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let countries = bundledCountries(from: text)
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(countries.count, rows.count)
        for (country, row) in zip(countries, rows) {
            let code = try XCTUnwrap(country.countryCodes.first)
            XCTAssertEqual("\(code.code);\(country.id);\(country.name)", row)
            XCTAssertEqual(country.countryCodes.count, 1)
            XCTAssertTrue(code.patterns.isEmpty)
        }
    }

    func testSharedCallingCodesAndFinalLineWithoutNewline() {
        let countries = bundledCountries(from: "1;US;USA\r\n1;CA;Canada\n383;XK;Kosovo")
        XCTAssertEqual(countries.map(\.id), ["US", "CA", "XK"])
        XCTAssertEqual(countries.flatMap(\.countryCodes).map(\.code), ["1", "1", "383"])
        XCTAssertEqual(countries.map(\.name), ["USA", "Canada", "Kosovo"])
    }

    func testInvalidLineDoesNotConsumeTheNextCountry() {
        let countries = bundledCountries(from: "1;US\nabc;XX;Ignored\n44;GB;United Kingdom\r\n")
        XCTAssertEqual(countries.map(\.id), ["GB"])
        XCTAssertEqual(countries.first?.name, "United Kingdom")
    }

    func testSkipsExtraAndEmptyFieldsWithoutChangingValidText() {
        let text = "\n;US;USA\r1;;Canada\r1;GB;\n1;A;B;C\r\n003;Å;Åland\r\r+1;CA; Canada "
        let countries = bundledCountries(from: text)
        XCTAssertEqual(countries.map(\.id), ["Å", "CA"])
        XCTAssertEqual(countries.flatMap(\.countryCodes).map(\.code), ["003", "+1"])
        XCTAssertEqual(countries.map(\.name), ["Åland", " Canada "])
        XCTAssertTrue(bundledCountries(from: "").isEmpty)
    }

    func testCountryStorageStaysCloseToRowCount() {
        let count = 999
        let countries = bundledCountries(from: String(repeating: "1;US;USA\r\n", count: count))
        XCTAssertEqual(countries.count, count)
        XCTAssertLessThanOrEqual(countries.capacity, count + count / 4)
    }
}
