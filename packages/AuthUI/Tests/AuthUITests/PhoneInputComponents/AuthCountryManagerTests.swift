import XCTest
import TelegramCore
@testable import AuthUI
final class AuthCountryManagerTests: XCTestCase {
    private let canadaVoIP = Country(id: "CP", name: "Canada VoIP", localizedName: nil, countryCodes: [.init(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: true)
    private let canada = Country(id: "CA", name: "Canada", localizedName: nil, countryCodes: [.init(code: "1", prefixes: ["403", "416", "604"], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let bahamas = Country(id: "BS", name: "Bahamas", localizedName: nil, countryCodes: [.init(code: "1", prefixes: ["242"], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let kazakhstan = Country(id: "KZ", name: "Kazakhstan", localizedName: nil, countryCodes: [.init(code: "7", prefixes: ["6", "7"], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let russia = Country(id: "RU", name: "Russian Federation", localizedName: nil, countryCodes: [.init(code: "7", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let saintHelena = Country(id: "SH", name: "Saint Helena", localizedName: nil, countryCodes: [.init(code: "247", prefixes: [], patterns: []), .init(code: "290", prefixes: [], patterns: ["XX XXX"])], hidden: false)
    private let usa = Country(id: "US", name: "USA", localizedName: nil, countryCodes: [.init(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)

    private var countries: [Country] {
        [canadaVoIP, canada, bahamas, kazakhstan, russia, saintHelena, usa]
    }

    func testMatchesTheLongestCallingCodeAndAreaPrefix() {
        let manager = Auth_CountryManager(countries)
        XCTAssertEqual(manager.match(digits: "12025550123")?.country.id, "US")
        XCTAssertEqual(manager.match(digits: "14165550123")?.country.id, "CA")
        XCTAssertEqual(manager.match(digits: "12425551234")?.country.id, "BS")
        XCTAssertEqual(manager.match(digits: "79161234567")?.country.id, "RU")
        XCTAssertEqual(manager.match(digits: "77011234567")?.country.id, "KZ")
        XCTAssertEqual(manager.match(digits: "1", code: "1")?.country.id, "US")
        XCTAssertEqual(manager.match(digits: "9991234")?.code.code, "999")
        XCTAssertNil(manager.match(digits: "0" + String(repeating: "5", count: 10_000)))
    }

    func testAPickedCountryIsKeptWithoutAnAreaCodeMatch() {
        let manager = Auth_CountryManager(countries)
        XCTAssertEqual(manager.match(digits: "12025550123", preferred: ["1": "CA"])?.country.id, "CA")
        XCTAssertEqual(manager.match(digits: "12425551234", preferred: ["1": "CA"])?.country.id, "BS")
    }

    func testReturnsTheMatchedCodeOfACountryWithSeveralCodes() {
        let manager = Auth_CountryManager(countries)
        XCTAssertEqual(manager.match(digits: "29012345")?.code.code, "290")
        XCTAssertEqual(manager.match(digits: "2471234")?.code.code, "247")
    }

    func testTheNumberFieldFollowsTheAreaCodeWithoutRewritingTheCallingCode() {
        let model = AuthPhoneInputModel()
        model.setCountries(countries)
        _ = model.codeEdited("+1")
        _ = model.numberEdited("2025550123", caret: nil)
        XCTAssertEqual(model.selected?.id, "US")
        _ = model.numberEdited("4165550123", caret: nil)
        XCTAssertEqual(model.selected?.id, "CA")
        XCTAssertEqual(model.code, "+1")
    }

    func testALaterDialingCodeOfACountryMatchesTheTypedPrefix() {
        let manager = Auth_CountryManager(countries)
        XCTAssertEqual(manager.items(byCodeNumber: "29", checkAll: true).map(\.id), ["SH"])
        XCTAssertEqual(manager.items(byCodeNumber: "290", checkAll: true).map(\.id), ["SH"])
        let model = AuthPhoneInputModel()
        model.setCountries(countries)
        XCTAssertEqual(model.codeEdited("+290").focus, .number)
    }

    func testFormatsAndShowsThePatternOfTheMatchedCode() {
        let model = AuthPhoneInputModel()
        model.setCountries(countries)
        _ = model.codeEdited("+29012345")
        XCTAssertEqual(model.code, "+290")
        XCTAssertEqual(model.number, "12 345")
        XCTAssertEqual(model.selected?.id, "SH")
        _ = model.codeEdited("+290")
        XCTAssertEqual(model.numberPattern, "XX XXX")
    }

    func testLocalizedNamesUseTheLocaleAndFoldTheSortKey() {
        let austria = Country(id: "AT", name: "Austria", localizedName: nil, countryCodes: [], hidden: false)
        let names = Auth_CountryManager.localizedNames(for: austria, locale: Locale(identifier: "de_DE"), anonymousNumbersName: "Collectible Numbers")
        XCTAssertEqual(names.display, "Österreich")
        XCTAssertEqual(names.sort, "osterreich")
    }

    func testLocalizedNamesPreserveTheTestEntryAndUseTheFragmentLabel() {
        let locale = Locale(identifier: "de_DE")
        let testEntry = Country(id: "TG", name: "Test", localizedName: nil, countryCodes: [.init(code: "999", prefixes: [], patterns: [])], hidden: false)
        let fragment = Country(id: "FT", name: "Fragment", localizedName: nil, countryCodes: [], hidden: false)
        XCTAssertEqual(Auth_CountryManager.localizedNames(for: testEntry, locale: locale, anonymousNumbersName: "Collectible Numbers").display, "Test")
        XCTAssertEqual(Auth_CountryManager.localizedNames(for: fragment, locale: locale, anonymousNumbersName: "Collectible Numbers").display, "Collectible Numbers")
    }
}
