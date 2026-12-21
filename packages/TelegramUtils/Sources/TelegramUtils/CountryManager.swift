import Foundation
import TelegramCore

public func loadCountryCodes() -> [Country] {
    guard let filePath = Bundle.main.path(forResource: "PhoneCountries", ofType: "txt"),
          let data = try? String(contentsOfFile: filePath, encoding: .utf8) else { return [] }
    return bundledCountries(from: data)
}

func bundledCountries(from text: String) -> [Country] {
    let bytes = Array(text.utf8)
    let separator = UInt8(ascii: ";")
    var countries: [Country] = []
    countries.reserveCapacity(bytes.reduce(0) { $0 + ($1 == separator ? 1 : 0) } / 2)
    var start = 0, codeEnd = 0, idEnd = 0, rowSeparators = 0
    for end in 0 ... bytes.count {
        if end < bytes.count {
            let byte = bytes[end]
            if byte == separator {
                rowSeparators += 1
                if rowSeparators == 1 { codeEnd = end } else { idEnd = end }
                continue
            }
            if byte != UInt8(ascii: "\r") && byte != UInt8(ascii: "\n") { continue }
        }
        defer {
            rowSeparators = 0
            start = end + 1
        }
        guard rowSeparators == 2, codeEnd > start, idEnd > codeEnd + 1, idEnd + 1 < end else { continue }
        let number = String(decoding: bytes[start ..< codeEnd], as: UTF8.self)
        guard Int(number) != nil else { continue }
        let code = Country.CountryCode(code: number, prefixes: [], patterns: [])
        let id = String(decoding: bytes[(codeEnd + 1) ..< idEnd], as: UTF8.self)
        let name = String(decoding: bytes[(idEnd + 1) ..< end], as: UTF8.self)
        countries.append(Country(id: id, name: name, localizedName: nil, countryCodes: [code], hidden: false))
    }
    return countries
}
