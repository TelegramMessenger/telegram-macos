import Foundation
import TelegramCore
import TelegramHelpers

enum AuthPhoneField {
    case code
    case number
}

/// A portable text selection measured in UTF-16 code units.
struct AuthPhoneInputSelection: Equatable {
    var location: Int
    var length: Int
}

enum AuthPhoneInputEvent {
    case edit(AuthPhoneField, text: String, caret: Int?)
    case submit(AuthPhoneField)
    case tab(AuthPhoneField)
    case backspace(selection: AuthPhoneInputSelection)
}

struct AuthPhoneInputChange: Equatable {
    var focus: AuthPhoneField?
    var focusSelectsAll = false
    var numberCaret: Int?
    var reported: String?
    var refreshes = true
    var submits = false
}

public final class AuthPhoneInputModel {
    public init() {}

    static let maxNumberLength = 17
    static let maxCodeLength = 4

    private(set) var manager = Auth_CountryManager([])
    public private(set) var selected: Country?
    private(set) var selectedCode: Country.CountryCode?
    private var preferredCountryIdForCode: [String: String] = [:]

    public private(set) var hasResolvedCountry = false
    public private(set) var code = "+"
    public private(set) var number = ""

    private var hasChanges = false
    private var didSubmitCurrentValue = false

    public var readyValue: String {
        code + number
    }

    var preferredField: AuthPhoneField {
        code.isEmpty ? .code : .number
    }

    static func digits(_ text: String) -> String {
        withLatinDigits(text)
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .joined()
    }

    private static func withLatinDigits(_ text: String) -> String {
        text.unicodeScalars.map { scalar in
            guard scalar.properties.numericType == .decimal,
                  let value = scalar.properties.numericValue else {
                return String(scalar)
            }
            return String(Int(value))
        }.joined()
    }

    public func setCountries(_ countries: [Country]) {
        manager = Auth_CountryManager(countries)

        if let selected,
           let refreshed = manager.item(bySmallCountryName: selected.id) {
            select(
                refreshed,
                code: selectedCode.flatMap { code in
                    refreshed.countryCodes.first(where: {
                        $0.code == code.code
                    })
                },
                updateCode: false
            )
        } else if !manager.list.isEmpty,
                  selected == nil,
                  !hasChanges {
            let region = NSLocale.current.regionCode ?? "US"
            select(
                manager.item(bySmallCountryName: region),
                updateCode: true
            )
        }
    }

    public func setEntry(countryCode: Int32, number: String) {
        guard !hasChanges else { return }

        didSubmitCurrentValue = false

        let codeText = String(countryCode)
        let digits = Self.digits(number)

        let match = manager.match(
            digits: codeText + digits,
            code: codeText,
            preferred: preferredCountryIdForCode
        )

        code = "+" + codeText

        if let match {
            self.number = String(
                PhoneNumberPattern.format(digits, code: match.code)
                    .prefix(Self.maxNumberLength)
            )
        } else {
            self.number = formatPhoneNumber(number)
        }

        select(
            match?.country,
            code: match?.code,
            updateCode: false
        )
    }

    func select(
        _ country: Country?,
        code countryCode: Country.CountryCode? = nil,
        updateCode: Bool = true
    ) {
        selected = country
        selectedCode = countryCode ?? country?.countryCodes.first
        hasResolvedCountry = true

        if updateCode {
            code = selectedCode.map { "+\($0.code)" } ?? "+"
        }
    }

    func selectCountry(id: String) -> Bool {
        guard let country = manager.item(bySmallCountryName: id),
              !country.hidden else {
            return false
        }

        didSubmitCurrentValue = false

        select(country, updateCode: true)

        if let countryCode = selectedCode {
            preferredCountryIdForCode[countryCode.code] = country.id
        }

        return true
    }

    func setExternal(_ value: String) -> AuthPhoneInputChange? {
        guard !hasChanges else { return nil }

        code = value
        number = ""

        return codeEdited(code)
    }

    // MARK: - Portable input events

    func handle(
        _ event: AuthPhoneInputEvent,
        locked: Bool
    ) -> AuthPhoneInputChange? {

        switch event {

        case let .edit(field, text, caret):
            guard !locked else { return nil }

            return field == .code
                ? codeEdited(text)
                : numberEdited(text, caret: caret)

        case .submit(.number):
            let shouldSubmit =
                !locked &&
                !number.isEmpty &&
                !didSubmitCurrentValue

            if shouldSubmit {
                didSubmitCurrentValue = true
            }

            return AuthPhoneInputChange(
                numberCaret: number.utf16.count,
                refreshes: false,
                submits: shouldSubmit
            )

        case let .submit(field), let .tab(field):
            return AuthPhoneInputChange(
                focus: field == .code ? .number : .code,
                focusSelectsAll: true,
                refreshes: false
            )

        case let .backspace(selection):
            guard !locked else { return nil }

            // Move focus to the calling-code field
            // when Backspace is pressed at the start.
            if selection.location == 0 && selection.length == 0 {
                return AuthPhoneInputChange(
                    focus: .code,
                    refreshes: false
                )
            }

            // Remove only the trailing formatting separator.
            guard selection == AuthPhoneInputSelection(
                location: number.utf16.count,
                length: 0
            ), number.last == " " else {
                return nil
            }

            number = String(number.dropLast())
            didSubmitCurrentValue = false

            return AuthPhoneInputChange(
                numberCaret: number.utf16.count
            )
        }
    }

    // MARK: - Code editing

    func codeEdited(_ text: String) -> AuthPhoneInputChange {
        hasChanges = true
        didSubmitCurrentValue = false

        code = Self.withLatinDigits(text)

        return processCode()
    }

    // MARK: - Number editing

    func numberEdited(
        _ text: String,
        caret: Int?
    ) -> AuthPhoneInputChange {

        hasChanges = true
        didSubmitCurrentValue = false

        number = text

        let codeDigits = Self.digits(code)
        let decimal = String(codeDigits.prefix(Self.maxCodeLength))
        let current = Self.digits(text)

        guard let item = selected else {
            let value = "+" + current

            number = ""
            code = value

            var change = processCode()

            if change.focus == nil {
                change.focus = .code
                change.focusSelectsAll = false
            }

            change.reported = formatPhoneNumber(value)

            return change
        }

        let updated = manager.match(
            digits: decimal + current,
            code: decimal,
            preferred: preferredCountryIdForCode
        )

        if let updated,
           updated.country != item ||
           updated.code != selectedCode {
            select(
                updated.country,
                code: updated.code,
                updateCode: false
            )
        }

        let formatCode =
            updated?.code ??
            selectedCode ??
            item.countryCodes.first

        let formatted = formatCode.map {
            String(
                PhoneNumberPattern.format(current, code: $0)
                    .prefix(Self.maxNumberLength)
            )
        } ?? String(current.prefix(Self.maxNumberLength))

        number = formatted

        var change = AuthPhoneInputChange()
        change.reported = formatted

        if formatted != text {
            change.numberCaret = Self.caret(
                in: formatted,
                matchingDigitsBefore: caret,
                of: text
            )
        }

        return change
    }

    // MARK: - Number pattern

    var numberPattern: String? {
        guard selected != nil,
              let selectedCode else {
            return nil
        }

        return PhoneNumberPattern.pattern(
            for: number,
            code: selectedCode
        )
    }

    // MARK: - Country-code processing

    private func processCode() -> AuthPhoneInputChange {
        var change = AuthPhoneInputChange()

        let digits = Self.digits(code)
        let decimal = String(digits.prefix(Self.maxCodeLength))

        if digits.count > Self.maxCodeLength {
            if let match = manager.match(
                digits: digits,
                preferred: preferredCountryIdForCode
            ) {
                code = "+" + match.code.code

                select(
                    match.country,
                    code: match.code,
                    updateCode: false
                )

                let text =
                    String(digits.dropFirst(match.code.code.count)) +
                    Self.digits(number)

                let formatted = String(
                    PhoneNumberPattern.format(text, code: match.code)
                        .prefix(Self.maxNumberLength)
                )

                number = formatted

                change.focus = .number
                change.focusSelectsAll = false
                change.numberCaret = formatted.utf16.count
                change.reported = formatted

            } else {
                select(nil, updateCode: false)
            }

        } else {
            code = "+" + decimal

            let match = decimal.isEmpty
                ? nil
                : manager.match(
                    digits: decimal,
                    code: decimal,
                    preferred: preferredCountryIdForCode
                )

            let shouldSwitch =
                manager.items(
                    byCodeNumber: decimal,
                    checkAll: true
                ).count == 1

            select(
                match?.country,
                code: match?.code,
                updateCode: false
            )

            if shouldSwitch {
                change.focus = .number
                change.focusSelectsAll = true
            }
        }

        return change
    }

    // MARK: - Caret calculation

    static func caret(
        in formatted: String,
        matchingDigitsBefore caret: Int?,
        of typed: String
    ) -> Int {

        let typedLength = typed.utf16.count

        guard let caret,
              caret < typedLength else {
            return formatted.utf16.count
        }

        let location = max(0, caret)

        var digitsBefore = 0
        var offset = 0

        for scalar in typed.unicodeScalars {
            let width = String(scalar).utf16.count

            if offset + width > location {
                break
            }

            if CharacterSet.decimalDigits.contains(scalar) {
                digitsBefore += 1
            }

            offset += width
        }

        guard digitsBefore > 0 else {
            return 0
        }

        var seen = 0
        var position = 0

        for scalar in formatted.unicodeScalars {
            position += String(scalar).utf16.count

            if CharacterSet.decimalDigits.contains(scalar) {
                seen += 1

                if seen == digitsBefore {
                    return position
                }
            }
        }

        return formatted.utf16.count
    }
}
