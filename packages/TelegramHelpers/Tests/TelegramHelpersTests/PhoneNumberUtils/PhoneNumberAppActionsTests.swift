import libphonenumber
import XCTest
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramHelpers

final class PhoneNumberAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.phoneNumberCurrentCountriesConfiguration)
        super.tearDown()
    }

    func testPhoneNumberAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Atomic<CountriesConfiguration>>.phoneNumberCurrentCountriesConfiguration.name, "phoneNumberUtils.currentCountriesConfiguration")
        XCTAssertFalse(AppActions.isRegistered(.phoneNumberCurrentCountriesConfiguration))
        AppActions.register(.phoneNumberCurrentCountriesConfiguration) { _, _ in Atomic(value: CountriesConfiguration(countries: [])) }
        XCTAssertTrue(AppActions.isRegistered(.phoneNumberCurrentCountriesConfiguration))
        AppActions.unregister(.phoneNumberCurrentCountriesConfiguration)
        XCTAssertFalse(AppActions.isRegistered(.phoneNumberCurrentCountriesConfiguration))
    }

    func testAccountPatternsFormatMatchingNumbersAndLeaveOthersToTheGenericFormatterUnchanged() {
        let configuration = CountriesConfiguration(countries: [Country(id: "XA", name: "Lab", localizedName: nil, countryCodes: [Country.CountryCode(code: "888", prefixes: [], patterns: ["XXXX XXXX"])], hidden: false)])
        XCTAssertEqual(formatPhoneNumber(countries: configuration, number: "88812345678"), "+888 1234 5678")
        XCTAssertEqual(formatPhoneNumber(countries: configuration, number: "+88812345678"), "+888 1234 5678")
        for number in ["+4915123456789", "4915123456789", "+999123", "999123"] {
            XCTAssertEqual(formatPhoneNumber(countries: configuration, number: number), formatPhoneNumber(number), number)
        }
    }

    func testCallingCodesMatchThePhoneLibrary() throws {
        let library = NBPhoneNumberUtil()
        let regions = try XCTUnwrap(library.getSupportedRegions() as? [String])
        XCTAssertGreaterThan(regions.count, 200)
        for region in regions {
            let code = try XCTUnwrap(library.getCountryCode(forRegion: region)).stringValue
            XCTAssertEqual(phoneNumberCallingCode(code + "5550100"), code, region)
        }
        XCTAssertEqual(["", "0123456", "7", "44", "888"].map(phoneNumberCallingCode), [nil, nil, nil, nil, nil])
    }

    func testCountryFlags() {
        XCTAssertEqual(["TG", "GB", "XG", "XV", "FT", "GBR"].map(emojiFlagForISOCountryCode), ["🇹🇬", "🇬🇧", "🛰️", "🌍", "💎", ""])
    }
}
