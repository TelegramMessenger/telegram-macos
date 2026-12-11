import XCTest
import LoomCore
import TelegramCore
@testable import PhoneInputComponents

final class AuthPhoneFieldsStateTests: XCTestCase {
    private let us = Country(id: "US", name: "United States", localizedName: "United States", countryCodes: [Country.CountryCode(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let uk = Country(id: "GB", name: "United Kingdom", localizedName: "United Kingdom", countryCodes: [Country.CountryCode(code: "44", prefixes: [], patterns: ["XXXX XXXXXX"])], hidden: false)
    private let secret = Country(id: "XX", name: "Atlantis", localizedName: "Atlantis", countryCodes: [Country.CountryCode(code: "999", prefixes: [], patterns: ["XXX"])], hidden: true)

    func testTheCountryMenuListsVisibleCountriesByName() {
        let fields = AuthPhoneFields()
        fields.setCountries([us, secret, uk])
        let ids = fields.countryMenu.compactMap { value -> String? in
            if case let .record(record) = value { return record["id"]?.asString }
            return nil
        }
        XCTAssertEqual(ids, ["GB", "US"])
    }

    func testSelectingACountryRefreshesTheStateAndNotifies() {
        let fields = AuthPhoneFields()
        fields.setCountries([us, uk])
        var changes = 0
        fields.onChange = { changes += 1 }
        fields.selectCountry(id: "GB")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(fields.model.code, "+44")
        XCTAssertEqual(fields.model.selected, uk)
        let state = fields.stateValues()
        XCTAssertEqual(state["countryName"], .string(uk.emojiName))
        XCTAssertEqual(state["typed"], .bool(false))
    }

    func testTheSubmissionValueIsEmptyUntilANumberIsTyped() {
        let fields = AuthPhoneFields()
        fields.setCountries([us, uk])
        fields.selectCountry(id: "GB")
        XCTAssertEqual(fields.submissionValue, "")
        _ = fields.model.numberEdited("7911123456", caret: nil)
        XCTAssertEqual(fields.submissionValue, "+447911 123456")
    }

    func testSubmitSendsTheCodeAndNumberAndIsIgnoredWhileLocked() {
        let fields = AuthPhoneFields()
        fields.setCountries([us])
        fields.selectCountry(id: "US")
        var submitted: [String] = []
        fields.onSubmit = { submitted.append($0) }
        fields.submit()
        XCTAssertEqual(submitted, ["+1"])
        fields.locked = true
        fields.submit()
        XCTAssertEqual(submitted, ["+1"])
    }
}
