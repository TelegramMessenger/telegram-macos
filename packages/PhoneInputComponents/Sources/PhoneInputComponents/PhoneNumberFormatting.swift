import Foundation
import TelegramCore

public enum PhoneNumberPattern {
    public static func pattern(for number: String, code: Country.CountryCode) -> String? {
        var pattern: String?
        if number.isEmpty {
            pattern = code.patterns.first(where: { value in
                return value.trimmingCharacters(in: CharacterSet(charactersIn: "0987654321")).count == value.count
            })
        } else {
            pattern = code.patterns.first(where: { value in
                return value.first == number.first
            })
        }
        if pattern == nil {
            pattern = code.patterns.last
        }
        return pattern
    }

    public static func format(_ number: String, code: Country.CountryCode) -> String {
        var formatted: String = ""
        guard let chosen = pattern(for: number, code: code) else {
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

public struct Auth_CountryMatch: Equatable {
    public let country: Country
    public let code: Country.CountryCode
}

public final class Auth_CountryManager {
    public let list: [Country]
    private let codesByPrefix: [String: Auth_CountryMatch]
    private let longestPrefix: Int

    public init(_ countries: [Country]) {
        self.list = (countries).sorted(by: { lhs, rhs in
            return lhs.name < rhs.name
        })
        var codesByPrefix: [String: Auth_CountryMatch] = [:]
        for country in countries + [Self.global] {
            for code in country.countryCodes {
                if code.prefixes.isEmpty {
                    codesByPrefix[code.code] = Auth_CountryMatch(country: country, code: code)
                } else {
                    for prefix in code.prefixes {
                        codesByPrefix[code.code + prefix] = Auth_CountryMatch(country: country, code: code)
                    }
                }
            }
        }
        self.codesByPrefix = codesByPrefix
        self.longestPrefix = codesByPrefix.keys.map { $0.count }.max() ?? 0
    }

    private static let global: Country = .init(id: "TG", name: "Test", localizedName: "Test", countryCodes: [.init(code: "999", prefixes: [], patterns: ["XXXX X XX"])], hidden: false)

    public static func localizedNames(for country: Country, locale: Locale, anonymousNumbersName: @autoclosure () -> String) -> (display: String, sort: String) {
        let name: String
        if country.countryCodes.first?.code == "999" {
            name = country.name
        } else if country.id == "FT" {
            name = anonymousNumbersName()
        } else {
            name = locale.localizedString(forRegionCode: country.id) ?? country.name
        }
        return (name, name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale))
    }

    public func items(byCodeNumber codeNumber: String, checkAll: Bool = false) -> [Country] {
        var list = self.list
        list.append(Self.global)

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

    public func match(digits: String, code: String? = nil, preferred: [String: String] = [:]) -> Auth_CountryMatch? {
        let digits = String(digits.prefix(longestPrefix))
        var results: [(key: String, match: Auth_CountryMatch)] = []
        for length in stride(from: digits.count, through: 1, by: -1) {
            let key = String(digits.prefix(length))
            guard let match = codesByPrefix[key], code == nil || match.code.code == code else { continue }
            if let first = results.first, first.match.code.code.count > match.code.code.count {
                break
            }
            results.append((key, match))
        }
        guard let best = results.first else {
            guard let code else { return nil }
            return anyCountry(withCode: code, preferred: preferred)
        }
        if best.key == best.match.code.code, let preferredMatch = preferredCountry(withCode: best.match.code.code, preferred: preferred) {
            return preferredMatch
        }
        return best.match
    }

    private func preferredCountry(withCode code: String, preferred: [String: String]) -> Auth_CountryMatch? {
        guard let id = preferred[code], let country = list.first(where: { $0.id == id }), let countryCode = country.countryCodes.first(where: { $0.code == code }) else {
            return nil
        }
        return Auth_CountryMatch(country: country, code: countryCode)
    }

    private func anyCountry(withCode code: String, preferred: [String: String]) -> Auth_CountryMatch? {
        if let match = preferredCountry(withCode: code, preferred: preferred) {
            return match
        }
        for country in list {
            if let countryCode = country.countryCodes.first(where: { $0.code == code }) {
                return Auth_CountryMatch(country: country, code: countryCode)
            }
        }
        return nil
    }

    public func item(bySmallCountryName name: String) -> Country? {
        return self.list.first(where: { value in
            return value.id == name
        })
    }
}
