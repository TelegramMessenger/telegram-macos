import XCTest
import TelegramCore
@testable import PhoneInputComponents

final class AuthPhoneInputModelTests: XCTestCase {
    private let us = Country(id: "US", name: "United States", localizedName: "United States", countryCodes: [Country.CountryCode(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)
    private let uk = Country(id: "GB", name: "United Kingdom", localizedName: "United Kingdom", countryCodes: [Country.CountryCode(code: "44", prefixes: [], patterns: ["XXXX XXXXXX"])], hidden: false)

    private func model(selecting country: Country? = nil) -> AuthPhoneInputModel {
        let model = AuthPhoneInputModel()
        model.setCountries([us, uk])
        model.select(country, updateCode: country != nil)
        return model
    }

    func testFormatsAsYouTypeAndReportsTheFormattedNumber() {
        let model = model(selecting: us)
        let change = model.numberEdited("5551", caret: 4)
        XCTAssertEqual(model.number, "555 1")
        XCTAssertEqual(change.reported, "555 1")
        XCTAssertEqual(change.numberCaret, 5)
        XCTAssertNil(change.focus)
    }

    func testAlreadyFormattedTextKeepsTheCaretWhereItIs() {
        let model = model(selecting: us)
        let change = model.numberEdited("555 123 ", caret: 3)
        XCTAssertEqual(model.number, "555 123 ")
        XCTAssertNil(change.numberCaret)
    }

    func testEditingInTheMiddleKeepsTheCaretAfterTheSameDigit() {
        let model = model(selecting: us)
        let change = model.numberEdited("5955 123", caret: 2)
        XCTAssertEqual(model.number, "595 512 3")
        XCTAssertEqual(change.numberCaret, 2)
    }

    func testNumberIsCappedAtSeventeenCharacters() {
        let model = model(selecting: us)
        _ = model.numberEdited("555123456789012345678", caret: nil)
        XCTAssertEqual(model.number.count, AuthPhoneInputModel.maxNumberLength)
    }

    func testTrailingSeparatorCanBeRemovedWithoutBeingReformatted() {
        let model = model(selecting: us)
        _ = model.numberEdited("555", caret: 3)
        XCTAssertEqual(model.number, "555 ")
        XCTAssertTrue(model.removeTrailingSeparator())
        XCTAssertEqual(model.number, "555")
        XCTAssertFalse(model.removeTrailingSeparator())
    }

    func testNumberTypedWithoutACountryMovesToTheCodeField() {
        let model = model()
        let change = model.numberEdited("1555", caret: 4)
        XCTAssertEqual(model.code, "+1555")
        XCTAssertEqual(model.number, "")
        XCTAssertNil(model.selected)
        XCTAssertEqual(change.focus, .code)
        XCTAssertEqual(model.countryName, "")
    }

    func testCodeDigitsPickTheCountryAndSwitchToTheNumberWhenUnique() {
        let model = model()
        let change = model.codeEdited("+1")
        XCTAssertEqual(model.code, "+1")
        XCTAssertEqual(model.selected, us)
        XCTAssertEqual(model.countryName?.hasSuffix(us.name), true)
        XCTAssertEqual(change.focus, .number)
        XCTAssertTrue(change.focusSelectsAll)
    }

    func testLongCodeSplitsAPastedInternationalNumber() {
        let model = model()
        let change = model.codeEdited("+447911123456")
        XCTAssertEqual(model.code, "+44")
        XCTAssertEqual(model.number, "7911 123456")
        XCTAssertEqual(model.selected, uk)
        XCTAssertEqual(change.focus, .number)
        XCTAssertEqual(change.numberCaret, 11)
        XCTAssertEqual(change.reported, "7911 123456")
        XCTAssertEqual(model.readyValue, "+447911 123456")
    }

    func testLongCodeWithoutAMatchClearsTheCountry() {
        let model = model(selecting: us)
        _ = model.codeEdited("+88888888")
        XCTAssertNil(model.selected)
    }

    func testExternalNumberFillsTheFieldsOnlyUntilTheUserEdits() {
        let model = model()
        XCTAssertNotNil(model.setExternal("+447911123456"))
        XCTAssertEqual(model.code, "+44")
        XCTAssertNil(model.setExternal("+15551234567"))
        XCTAssertEqual(model.code, "+44")
    }

    func testEntryFillsTheFieldsUntilTheUserEdits() {
        let model = model()
        model.setEntry(countryCode: 1, number: "5551234567")
        XCTAssertEqual(model.code, "+1")
        XCTAssertEqual(model.number, "555 123 4567")
        XCTAssertEqual(model.selected, us)
        _ = model.codeEdited("+4")
        model.setEntry(countryCode: 1, number: "1112223333")
        XCTAssertEqual(model.code, "+4")
    }

    func testPickingACountryFillsItsCode() {
        let model = model()
        XCTAssertTrue(model.selectCountry(id: "GB"))
        XCTAssertEqual(model.code, "+44")
        XCTAssertEqual(model.countryName?.hasSuffix(uk.name), true)
        XCTAssertFalse(model.selectCountry(id: "ZZ"))
    }

    func testGhostShowsThePatternAfterTheTypedDigits() {
        let model = model(selecting: us)
        XCTAssertEqual(model.ghost(placeholder: "phone number").text, "--- --- ----")
        XCTAssertEqual(model.ghost(placeholder: "phone number").hidden, 0)
        _ = model.numberEdited("55", caret: 2)
        let ghost = model.ghost(placeholder: "phone number")
        XCTAssertEqual(ghost.text, "--- --- ----")
        XCTAssertEqual(ghost.hidden, 2)
    }

    func testGhostFallsBackToThePlaceholderWithoutACountry() {
        let model = model()
        let ghost = model.ghost(placeholder: "phone number")
        XCTAssertEqual(ghost.text, "phone number")
        XCTAssertEqual(ghost.hidden, 0)
    }

    func testCaretAtTheStartOrAfterNoDigitsStaysAtTheStart() {
        XCTAssertEqual(AuthPhoneInputModel.caret(in: "555 123", matchingDigitsBefore: 0, of: "555123"), 0)
        XCTAssertEqual(AuthPhoneInputModel.caret(in: "555 123", matchingDigitsBefore: nil, of: "555123"), 7)
    }
}
