import XCTest
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import PhoneNumberUtils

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
}
