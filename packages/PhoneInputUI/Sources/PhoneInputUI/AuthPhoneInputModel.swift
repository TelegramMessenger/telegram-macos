import Foundation
import TelegramCore
import PhoneNumberUtils

enum AuthPhoneField {
    case code
    case number
}

struct AuthPhoneInputChange: Equatable {
    var focus: AuthPhoneField?
    var focusSelectsAll = false
    var numberCaret: Int?
    var reported: String?
}

public final class AuthPhoneInputModel {
    public init() {}

    static let maxNumberLength = 17
    static let maxCodeLength = 4

    private(set) var manager = Auth_CountryManager([])
    public private(set) var selected: Country?
    public private(set) var countryName: String?
    public private(set) var code = "+"
    public private(set) var number = ""
    private var hasChanges = false

    public var readyValue: String {
        code + number
    }

    var preferredField: AuthPhoneField {
        code.isEmpty ? .code : .number
    }

    static func digits(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
    }

    public func setCountries(_ countries: [Country]) {
        manager = Auth_CountryManager(countries)
        if let selected, let refreshed = manager.item(bySmallCountryName: selected.id) {
            select(refreshed, updateCode: false)
        } else if !manager.list.isEmpty, selected == nil, !hasChanges {
            let region = NSLocale.current.regionCode ?? "US"
            select(manager.item(bySmallCountryName: region), updateCode: true)
        }
    }

    public func setEntry(countryCode: Int32, number: String) {
        guard !hasChanges else { return }
        let codeText = String(countryCode)
        let digits = Self.digits(number)
        let prefix = digits.first.map(String.init)
        let country = manager.item(byCodeNumber: codeText, prefix: prefix)
        code = "+" + codeText
        if let country {
            self.number = String(PhoneNumberPattern.format(digits, country: country).prefix(Self.maxNumberLength))
        } else {
            self.number = formatPhoneNumber(number)
        }
        select(country, updateCode: false)
    }

    func select(_ country: Country?, updateCode: Bool = true) {
        selected = country
        countryName = country?.emojiName ?? ""
        if updateCode {
            code = country?.countryCodes.first.map { "+\($0.code)" } ?? "+"
        }
    }

    func selectCountry(id: String) -> Bool {
        guard let country = manager.item(bySmallCountryName: id), !country.hidden else { return false }
        select(country, updateCode: true)
        return true
    }

    func setExternal(_ value: String) -> AuthPhoneInputChange? {
        guard !hasChanges else { return nil }
        code = value
        number = ""
        return codeEdited(code)
    }

    func codeEdited(_ text: String) -> AuthPhoneInputChange {
        hasChanges = true
        code = text
        return processCode()
    }

    func numberEdited(_ text: String, caret: Int?) -> AuthPhoneInputChange {
        hasChanges = true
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
        let updated = manager.item(byCodeNumber: decimal, prefix: String(current.prefix(1)))
        if item != updated {
            select(updated, updateCode: true)
        }
        let formatted = String(PhoneNumberPattern.format(current, country: updated ?? item).prefix(Self.maxNumberLength))
        number = formatted
        var change = AuthPhoneInputChange()
        change.reported = formatted
        if formatted != text {
            change.numberCaret = Self.caret(in: formatted, matchingDigitsBefore: caret, of: text)
        }
        return change
    }

    func removeTrailingSeparator() -> Bool {
        guard number.last == " " else { return false }
        number = String(number.dropLast())
        return true
    }

    func ghost(placeholder: String) -> (text: String, hidden: Int) {
        var text = number.isEmpty ? placeholder : ""
        if let selected, let pattern = PhoneNumberPattern.pattern(for: number, country: selected) {
            text = pattern.replacingOccurrences(of: "X", with: "-")
        }
        return (text, min(number.count, text.count))
    }

    private func processCode() -> AuthPhoneInputChange {
        var change = AuthPhoneInputChange()
        let digits = Self.digits(code)
        let decimal = String(digits.prefix(Self.maxCodeLength))
        if digits.count > Self.maxCodeLength {
            let characters = Array(digits)
            var found = false
            for length in 1...characters.count {
                let candidate = String(characters[0..<length])
                let rest = String(characters[length...])
                if let item = manager.item(byCodeNumber: candidate, prefix: String(rest.prefix(1))) {
                    code = "+" + candidate
                    select(item, updateCode: false)
                    let text = rest + Self.digits(number)
                    let formatted = String(PhoneNumberPattern.format(text, country: item).prefix(Self.maxNumberLength))
                    number = formatted
                    change.focus = .number
                    change.focusSelectsAll = false
                    change.numberCaret = formatted.utf16.count
                    change.reported = formatted
                    found = true
                    break
                }
            }
            if !found {
                select(nil, updateCode: false)
            }
        } else {
            code = "+" + decimal
            let item = manager.item(byCodeNumber: decimal, prefix: nil)
            let shouldSwitch = manager.items(byCodeNumber: decimal, checkAll: true).count == 1
            select(item, updateCode: false)
            if shouldSwitch {
                change.focus = .number
                change.focusSelectsAll = true
            }
        }
        return change
    }

    static func caret(in formatted: String, matchingDigitsBefore caret: Int?, of typed: String) -> Int {
        let typedLength = typed.utf16.count
        guard let caret, caret < typedLength else { return formatted.utf16.count }
        let location = max(0, caret)
        var digitsBefore = 0
        var offset = 0
        for scalar in typed.unicodeScalars {
            let width = String(scalar).utf16.count
            if offset + width > location { break }
            if CharacterSet.decimalDigits.contains(scalar) { digitsBefore += 1 }
            offset += width
        }
        guard digitsBefore > 0 else { return 0 }
        var seen = 0
        var position = 0
        for scalar in formatted.unicodeScalars {
            position += String(scalar).utf16.count
            if CharacterSet.decimalDigits.contains(scalar) {
                seen += 1
                if seen == digitsBefore { return position }
            }
        }
        return formatted.utf16.count
    }
}
