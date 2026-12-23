import LoomCore
import TelegramCore
import XCTest
@testable import AuthUI

final class AuthCountryValuesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testCountriesCarryTheirNamesFlagsAndDialingPatterns() throws {
        let canada = Country(id: "CA", name: "Canada", localizedName: nil, countryCodes: [.init(code: "1", prefixes: ["403", "416"], patterns: ["XXX XXX XXXX"])], hidden: false)
        let test = Country(id: "TG", name: "Test", localizedName: nil, countryCodes: [.init(code: "999", prefixes: [], patterns: [])], hidden: true)
        let values = try XCTUnwrap(AuthStepsHost().countryValues([canada, test]).asList)
        XCTAssertEqual(values.map { field($0, "id") }, ["CA", "TG"])
        XCTAssertEqual(values.map { field($0, "englishName") }, ["Canada", "Test"])
        XCTAssertEqual(values.map { field($0, "hidden") }, [false, true])
        XCTAssertEqual(values.map { field($0, "flag") }, ["🇨🇦", "🛰️"])
        let codes: Value = .list([.record(["code": .string("1"), "patterns": .list([.string("XXX XXX XXXX")]), "prefixes": .list([.string("403"), .string("416")])])])
        XCTAssertEqual(field(values[0], "codes"), codes)
        XCTAssertEqual(field(values[1], "name"), "Test")
    }

    private func field(_ value: Value, _ name: String) -> Value? {
        guard case let .record(fields) = value else { return nil }
        return fields[name]
    }
}
