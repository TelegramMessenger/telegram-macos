import XCTest
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramHelpers

final class PhoneNumberAppActionsTests: XCTestCase {
    func testAccountPatternsFormatMatchingNumbersAndLeaveOthersToTheGenericFormatterUnchanged() {
        let configuration = CountriesConfiguration(countries: [Country(id: "XA", name: "Lab", localizedName: nil, countryCodes: [Country.CountryCode(code: "888", prefixes: [], patterns: ["XXXX XXXX"])], hidden: false)])
        XCTAssertEqual(formatPhoneNumber(countries: configuration, number: "88812345678"), "+888 1234 5678")
        XCTAssertEqual(formatPhoneNumber(countries: configuration, number: "+88812345678"), "+888 1234 5678")
        for number in ["+4915123456789", "4915123456789", "+999123", "999123"] {
            XCTAssertEqual(formatPhoneNumber(countries: configuration, number: number), formatPhoneNumber(number), number)
        }
    }

    func testCountryFlags() {
        XCTAssertEqual(["TG", "GB", "XG", "XV", "FT", "GBR"].map(emojiFlagForISOCountryCode), ["🇹🇬", "🇬🇧", "🛰️", "🌍", "💎", ""])
    }
}
