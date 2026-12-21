import XCTest
import TelegramCore
@testable import AuthUI

final class AuthPhoneFieldsStateTests: XCTestCase {
    private let us = Country(id: "US", name: "United States", localizedName: "United States", countryCodes: [Country.CountryCode(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let uk = Country(id: "GB", name: "United Kingdom", localizedName: "United Kingdom", countryCodes: [Country.CountryCode(code: "44", prefixes: [], patterns: ["XXXX XXXXXX"])], hidden: false)

    func testSelectingACountryRefreshesTheStateAndNotifies() {
        let fields = AuthPhoneFields()
        fields.setCountries([us, uk])
        var changes = 0
        fields.onChange = { changes += 1 }
        fields.selectCountry(id: "GB")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(fields.model.code, "+44")
        XCTAssertEqual(fields.model.selected, uk)
        XCTAssertFalse(fields.typed)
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
