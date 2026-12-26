import Foundation

private struct CurrencyFormatterEntry: Decodable {
    let symbol: String
    let thousandsSeparator: String
    let decimalSeparator: String
    let symbolOnLeft: Bool
    let spaceBetweenAmountAndSymbol: Bool
    let decimalDigits: Int
}

private let currencyFormatterEntries: [String: CurrencyFormatterEntry] = {
    guard let url = Bundle.module.url(forResource: "currencies", withExtension: "json"),
          let data = try? Data(contentsOf: url) else {
        return [:]
    }
    return (try? JSONDecoder().decode([String: CurrencyFormatterEntry].self, from: data)) ?? [:]
}()

private func currencyFormatterEntry(_ currency: String) -> CurrencyFormatterEntry {
    let code = currency.uppercased()
    switch code {
    case "TON", "XTR":
        return CurrencyFormatterEntry(symbol: "", thousandsSeparator: ",", decimalSeparator: ".", symbolOnLeft: true, spaceBetweenAmountAndSymbol: false, decimalDigits: code == "TON" ? 9 : 0)
    default:
        return currencyFormatterEntries[code] ?? CurrencyFormatterEntry(symbol: currency, thousandsSeparator: ",", decimalSeparator: ".", symbolOnLeft: false, spaceBetweenAmountAndSymbol: !currency.isEmpty, decimalDigits: 2)
    }
}

public func currencyDecimalDigits(_ currency: String) -> Int {
    return currencyFormatterEntry(currency).decimalDigits
}

public func fractionalToCurrencyAmount(value: Double, currency: String) -> Int64? {
    return currencyMinorUnits(value: value, decimalDigits: currencyDecimalDigits(currency))
}

func currencyMinorUnits(value: Double, decimalDigits: Int) -> Int64? {
    let factor = pow(10.0, Double(decimalDigits))
    return Int64(exactly: (value * factor).rounded())
}

func appendGroupedUnsignedInteger(_ value: UInt64, _ groupingSeparator: String, to result: inout String) {
    let digits = String(value)
    let count = digits.utf8.count
    guard !groupingSeparator.isEmpty, count > 3 else {
        result.append(digits)
        return
    }
    var end = digits.index(digits.startIndex, offsetBy: (count - 1) % 3 + 1)
    result.append(contentsOf: digits[..<end])
    while end != digits.endIndex {
        result.append(groupingSeparator)
        let next = digits.index(end, offsetBy: 3)
        result.append(contentsOf: digits[end..<next])
        end = next
    }
}

public func formatCurrencyAmount(_ amount: Int64, currency: String, trimZeros: Bool = false) -> String {
    let entry = currencyFormatterEntry(currency)
    var result = ""
    if amount < 0 {
        result.append("-")
    }
    if entry.symbolOnLeft {
        result.append(entry.symbol)
        if entry.spaceBetweenAmountAndSymbol {
            result.append(" ")
        }
    }

    var integerPart = amount.magnitude
    var fractional: [Character] = []
    if entry.decimalDigits > 0 {
        fractional.reserveCapacity(entry.decimalDigits)
        for _ in 0 ..< entry.decimalDigits {
            let part = integerPart % 10
            integerPart /= 10
            if !trimZeros || part != 0 || !fractional.isEmpty {
                fractional.append(Character(String(part)))
            }
        }
    }

    appendGroupedUnsignedInteger(integerPart, entry.thousandsSeparator, to: &result)
    if !fractional.isEmpty {
        result.append(entry.decimalSeparator)
    }
    result.append(contentsOf: fractional.reversed())

    if !entry.symbolOnLeft {
        if entry.spaceBetweenAmountAndSymbol {
            result.append(" ")
        }
        result.append(entry.symbol)
    }
    return result
}
