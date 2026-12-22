import XCTest
import TelegramCore
@testable import AuthUI

final class AuthPhoneInputModelTests: XCTestCase {

    private let us = Country(
        id: "US",
        name: "United States",
        localizedName: "United States",
        countryCodes: [
            Country.CountryCode(
                code: "1",
                prefixes: [],
                patterns: ["XXX XXX XXXX"]
            )
        ],
        hidden: false
    )

    private let uk = Country(
        id: "GB",
        name: "United Kingdom",
        localizedName: "United Kingdom",
        countryCodes: [
            Country.CountryCode(
                code: "44",
                prefixes: [],
                patterns: ["XXXX XXXXXX"]
            )
        ],
        hidden: false
    )

    private func model(
        selecting country: Country? = nil
    ) -> AuthPhoneInputModel {
        let model = AuthPhoneInputModel()
        model.setCountries([us, uk])
        model.select(country, updateCode: country != nil)
        return model
    }

    // MARK: - Formatting

    func testFormatsAsYouTypeAndKeepsTheCaretAfterTheSameDigit() {
        let cases: [(String, Int, String, Int?)] = [
            ("5551", 4, "555 1", 5),
            ("555 123 ", 3, "555 123 ", nil),
            ("5955 123", 2, "595 512 3", 2)
        ]

        for (text, caret, expected, moved) in cases {
            let model = model(selecting: us)

            XCTAssertEqual(
                model.numberEdited(text, caret: caret),
                AuthPhoneInputChange(
                    numberCaret: moved,
                    reported: expected
                )
            )

            XCTAssertEqual(model.number, expected)
        }
    }

    func testNumberIsCappedAtSeventeenCharacters() {
        let model = model(selecting: us)

        _ = model.numberEdited(
            "555123456789012345678",
            caret: nil
        )

        XCTAssertEqual(
            model.number.count,
            AuthPhoneInputModel.maxNumberLength
        )
    }

    // MARK: - Backspace

    func testBackspaceRemovesOnlyATrailingSeparator() {
        let model = model(selecting: us)

        let backspace = {
            (location: Int, length: Int, locked: Bool)
            -> AuthPhoneInputChange? in

            model.handle(
                .backspace(
                    selection: AuthPhoneInputSelection(
                        location: location,
                        length: length
                    )
                ),
                locked: locked
            )
        }

        XCTAssertEqual(
            backspace(0, 0, false),
            AuthPhoneInputChange(
                focus: .code,
                refreshes: false
            )
        )

        _ = model.numberEdited("555", caret: 3)

        let invalidSelections: [(Int, Int, Bool)] = [
            (3, 0, false),
            (0, 4, false),
            (4, 0, true)
        ]

        for (location, length, locked) in invalidSelections {
            XCTAssertNil(backspace(location, length, locked))
            XCTAssertEqual(model.number, "555 ")
        }

        XCTAssertEqual(
            backspace(4, 0, false),
            AuthPhoneInputChange(numberCaret: 3)
        )

        XCTAssertEqual(model.number, "555")
    }

    func testBackspaceAtTheStartOfANonemptyNumberMovesFocusToCode() {
        let model = model(selecting: us)

        _ = model.numberEdited("5550100", caret: 7)

        let change = model.handle(
            .backspace(
                selection: AuthPhoneInputSelection(
                    location: 0,
                    length: 0
                )
            ),
            locked: false
        )

        XCTAssertEqual(
            change,
            AuthPhoneInputChange(
                focus: .code,
                refreshes: false
            )
        )

        XCTAssertEqual(model.number, "555 010 0")
    }

    func testBackspaceDoesNothingWhenFieldIsLocked() {
        let model = model(selecting: us)

        _ = model.numberEdited("5550100", caret: 7)

        let change = model.handle(
            .backspace(
                selection: AuthPhoneInputSelection(
                    location: 0,
                    length: 0
                )
            ),
            locked: true
        )

        XCTAssertNil(change)
        XCTAssertEqual(model.number, "555 010 0")
    }

    // MARK: - Return and Tab

    func testReturnAndTabBecomePortableFocusAndSubmitRequests() {
        let model = model(selecting: us)

        for locked in [false, true] {
            XCTAssertEqual(
                model.handle(.submit(.number), locked: locked),
                AuthPhoneInputChange(
                    numberCaret: 0,
                    refreshes: false
                )
            )

            let events: [(AuthPhoneInputEvent, AuthPhoneField)] = [
                (.submit(.code), .number),
                (.tab(.code), .number),
                (.tab(.number), .code)
            ]

            for (event, expectedFocus) in events {
                XCTAssertEqual(
                    model.handle(event, locked: locked),
                    AuthPhoneInputChange(
                        focus: expectedFocus,
                        focusSelectsAll: true,
                        refreshes: false
                    )
                )
            }
        }

        _ = model.handle(
            .edit(.number, text: "5550100", caret: 7),
            locked: false
        )

        XCTAssertNil(
            model.handle(
                .edit(.number, text: "5", caret: 1),
                locked: true
            )
        )

        XCTAssertNil(
            model.handle(
                .edit(.code, text: "+44", caret: 3),
                locked: true
            )
        )

        XCTAssertEqual(model.readyValue, "+1555 010 0")

        XCTAssertEqual(
            model.handle(.submit(.number), locked: false),
            AuthPhoneInputChange(
                numberCaret: 9,
                refreshes: false,
                submits: true
            )
        )

        // Repeated Return must not submit the same value again.
        XCTAssertEqual(
            model.handle(.submit(.number), locked: false),
            AuthPhoneInputChange(
                numberCaret: 9,
                refreshes: false
            )
        )

        XCTAssertEqual(
            model.handle(.submit(.number), locked: true),
            AuthPhoneInputChange(
                numberCaret: 9,
                refreshes: false
            )
        )
    }

    func testEditingAfterSubmitAllowsANewSubmission() {
        let model = model(selecting: us)

        _ = model.numberEdited("5550100", caret: 7)

        XCTAssertTrue(
            model.handle(.submit(.number), locked: false)?.submits ?? false
        )

        XCTAssertFalse(
            model.handle(.submit(.number), locked: false)?.submits ?? true
        )

        _ = model.numberEdited("5550101", caret: 7)

        XCTAssertTrue(
            model.handle(.submit(.number), locked: false)?.submits ?? false
        )
    }

    // MARK: - Ambiguous country codes

    func testASharedCodeStaysInTheCodeFieldUntilTheNumberPicksTheCountry() {
        let ca = Country(
            id: "CA",
            name: "Canada",
            localizedName: "Canada",
            countryCodes: [
                Country.CountryCode(
                    code: "1",
                    prefixes: ["204"],
                    patterns: ["XXX XXX XXXX"]
                )
            ],
            hidden: false
        )

        let model = AuthPhoneInputModel()
        model.setCountries([us, ca])

        XCTAssertEqual(
            model.codeEdited("+1"),
            AuthPhoneInputChange()
        )

        XCTAssertEqual(model.selected, us)

        let cases: [(String, Country)] = [
            ("2045550142", ca),
            ("2125550142", us)
        ]

        for (number, country) in cases {
            _ = model.numberEdited(number, caret: nil)
            XCTAssertEqual(model.selected, country)

            _ = model.codeEdited("+1" + number)
            XCTAssertEqual(model.selected, country)

            _ = model.numberEdited("", caret: 0)
        }
    }

    func testNumberTypedWithoutACountryMovesToTheCodeField() {
        let model = model()

        let change = model.numberEdited(
            "1555",
            caret: 4
        )

        XCTAssertEqual(model.code, "+1555")
        XCTAssertEqual(model.number, "")
        XCTAssertNil(model.selected)
        XCTAssertEqual(change.focus, .code)
        XCTAssertTrue(model.hasResolvedCountry)
    }

    func testCodeDigitsPickTheCountryAndSwitchToNumberWhenUnique() {
        let model = model()

        let change = model.codeEdited("+1")

        XCTAssertEqual(model.code, "+1")
        XCTAssertEqual(model.selected, us)

        XCTAssertEqual(
            change,
            AuthPhoneInputChange(
                focus: .number,
                focusSelectsAll: true
            )
        )
    }

    // MARK: - International numbers

    func testLongCodeSplitsAPastedInternationalNumber() {
        let model = model()

        let change = model.codeEdited("+447700900123")

        XCTAssertEqual(model.code, "+44")
        XCTAssertEqual(model.number, "7700 900123")
        XCTAssertEqual(model.selected, uk)

        XCTAssertEqual(
            change,
            AuthPhoneInputChange(
                focus: .number,
                numberCaret: 11,
                reported: "7700 900123"
            )
        )

        XCTAssertEqual(model.readyValue, "+447700 900123")
    }

    func testLongCodeWithoutAMatchClearsTheCountry() {
        let model = model(selecting: us)

        _ = model.codeEdited("+88888888")

        XCTAssertNil(model.selected)
    }

    func testDigitsFromOtherKeyboardsBecomeLatinAndKeepTheCaret() {
        for zero in [
            "\u{660}",
            "\u{6F0}",
            "\u{966}",
            "\u{1E950}"
        ] as [Unicode.Scalar] {

            let typed = { (text: String) in
                String(
                    String.UnicodeScalarView(
                        text.unicodeScalars.map {
                            ("0"..."9").contains($0)
                                ? Unicode.Scalar(
                                    zero.value + $0.value - 48
                                )!
                                : $0
                        }
                    )
                )
            }

            let cases: [(String, String, Country?)] = [
                ("+1", "+1", us),
                ("+447700900123", "+447700 900123", uk),
                ("+88888888", "+88888888", nil)
            ]

            for (text, expected, country) in cases {
                let model = model()

                _ = model.codeEdited(typed(text))

                XCTAssertEqual(model.readyValue, expected)
                XCTAssertEqual(model.selected, country)
            }

            let empty = model()

            _ = empty.numberEdited(
                typed("1555"),
                caret: nil
            )

            XCTAssertEqual(empty.readyValue, "+1555")

            let numberModel = model(selecting: us)

            XCTAssertEqual(
                numberModel.numberEdited(
                    "5" + typed("9") + "55 123",
                    caret: 1 + typed("9").utf16.count
                ),
                AuthPhoneInputChange(
                    numberCaret: 2,
                    reported: "595 512 3"
                )
            )

            XCTAssertEqual(
                numberModel.readyValue,
                "+1595 512 3"
            )
        }
    }

    // MARK: - External updates

    func testAnEntryIsReplacedByOneExternalNumberAndDoesNotOverwriteLaterEdits() {
        let model = model()

        model.setEntry(
            countryCode: 1,
            number: "5550100123"
        )

        XCTAssertEqual(model.readyValue, "+1555 010 0123")
        XCTAssertEqual(model.selected, us)

        XCTAssertEqual(
            model.setExternal("+447700900123")?.focus,
            .number
        )

        XCTAssertNil(
            model.setExternal("+15550100123")
        )

        XCTAssertEqual(model.readyValue, "+447700 900123")

        _ = model.codeEdited("+4")

        model.setEntry(
            countryCode: 1,
            number: "5550100123"
        )

        XCTAssertNil(
            model.setExternal("+15550100123")
        )

        XCTAssertEqual(model.code, "+4")
    }

    // MARK: - Country selection

    func testPickingACountryFillsItsCode() {
        let model = model()

        XCTAssertTrue(model.selectCountry(id: "GB"))
        XCTAssertEqual(model.code, "+44")
        XCTAssertEqual(model.selected, uk)

        XCTAssertFalse(model.selectCountry(id: "ZZ"))
    }

    func testTheNumberPatternComesFromTheSelectedCountryCode() {
        let model = model()

        XCTAssertNil(model.numberPattern)

        XCTAssertTrue(model.selectCountry(id: "US"))
        XCTAssertEqual(model.numberPattern, "XXX XXX XXXX")

        _ = model.numberEdited("55", caret: 2)

        XCTAssertEqual(model.numberPattern, "XXX XXX XXXX")
    }

    func testCaretAtTheStartOrAfterNoDigitsStaysAtTheStart() {
        XCTAssertEqual(
            AuthPhoneInputModel.caret(
                in: "555 123",
                matchingDigitsBefore: 0,
                of: "555123"
            ),
            0
        )

        XCTAssertEqual(
            AuthPhoneInputModel.caret(
                in: "555 123",
                matchingDigitsBefore: nil,
                of: "555123"
            ),
            7
        )
    }

    // MARK: - AuthPhoneFields integration

    func testSelectingACountryRefreshesTheStateAndNotifies() {
        let fields = AuthPhoneFields()

        fields.setCountries([us, uk])

        var changes = 0
        fields.onChange = {
            changes += 1
        }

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

        fields.onSubmit = {
            submitted.append($0)
        }

        fields.submit()

        XCTAssertEqual(submitted, ["+1"])

        fields.locked = true
        fields.submit()

        XCTAssertEqual(submitted, ["+1"])
    }
}
