import Foundation
import TelegramCore

public enum PhoneNumberPattern {
    public static func pattern(for number: String, country: Country) -> String? {
        var pattern: String?
        if number.isEmpty {
            pattern = country.countryCodes.first?.patterns.first(where: { value in
                return value.trimmingCharacters(in: CharacterSet(charactersIn: "0987654321")).count == value.count
            })
        } else {
            pattern = country.countryCodes.first?.patterns.first(where: { value in
                return value.first == number.first
            })
        }
        if pattern == nil {
            pattern = country.countryCodes.first?.patterns.last
        }
        return pattern
    }

    public static func format(_ number: String, country: Country) -> String {
        var formatted: String = ""
        guard let chosen = pattern(for: number, country: country) else {
            return number
        }

        let numberChars = Array(number)
        let patternChars = Array(chosen)

        var patternIndex: Int = 0
        for char in numberChars {
            if patternIndex < patternChars.count {
                let pattern = patternChars[patternIndex]
                if pattern == "X" {
                    formatted.append(char)
                } else {
                    formatted.append("\(pattern)")
                    if pattern == " " {
                        formatted.append(char)
                        patternIndex += 1
                    }
                }
                patternIndex += 1
            } else {
                formatted.append(char)
            }
        }
        if patternIndex < patternChars.count, patternChars[patternIndex] == " " {
            formatted.append(" ")
        }
        return formatted
    }
}

public final class Auth_CountryManager {
    public let list: [Country]
    public init(_ countries: [Country]) {
        self.list = (countries).sorted(by: { lhs, rhs in
            return lhs.name < rhs.name
        })
    }

    private let global: Country = .init(id: "TG", name: "Test", localizedName: "Test", countryCodes: [.init(code: "999", prefixes: [], patterns: ["XXXX X XX"])], hidden: false)

    public func items(byCodeNumber codeNumber: String, checkAll: Bool = false) -> [Country] {
        var list = self.list
        list.append(global)

        return list.filter( { value in
            for code in value.countryCodes {
                if code.code == codeNumber {
                    return true
                } else if checkAll {
                    return code.code.hasPrefix(codeNumber)
                }
            }
            return false
        })
    }

    public func item(byCodeNumber codeNumber: String, prefix: String?) -> Country? {
        if codeNumber == "999" {
            return global
        }
        let firstTrip = self.list.first(where: { value in
            for code in value.countryCodes {
                if code.code == codeNumber {
                    if let prefix = prefix {
                        return code.prefixes.contains(prefix)
                    }
                    return true
                }
            }
            return false
        })
        if firstTrip == nil {
            return self.list.first(where: { value in
                for code in value.countryCodes {
                    if code.code == codeNumber, code.prefixes.isEmpty {
                        return true
                    }
                }
                return false
            })
        }
        return firstTrip
    }

    public func item(bySmallCountryName name: String) -> Country? {
        return self.list.first(where: { value in
            return value.id == name
        })
    }
}
