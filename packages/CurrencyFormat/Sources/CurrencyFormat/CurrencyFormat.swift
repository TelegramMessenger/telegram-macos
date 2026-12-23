import Foundation

struct CurrencyFormatterEntry: Decodable {
    let symbol: String
    let thousandsSeparator: String
    let decimalSeparator: String
    let symbolOnLeft: Bool
    let spaceBetweenAmountAndSymbol: Bool
    let decimalDigits: Int
}

private func loadCurrencyFormatterEntries() -> [String: CurrencyFormatterEntry] {
    let url = Bundle.main.path(forResource: "currencies", ofType: "json").map { URL(fileURLWithPath: $0) }
    return parseCurrencies(url.flatMap { try? Data(contentsOf: $0) })
}

func parseCurrencies(_ table: Data?) -> [String: CurrencyFormatterEntry] {
    let currencies = table.flatMap { try? JSONDecoder().decode([String: CurrencyFormatterEntry].self, from: $0) } ?? [:]
    var result = currencies.merging(currencies.map { ($0.key.lowercased(), $0.value) }) { current, _ in current }
    result["TON"] = .init(symbol: "", thousandsSeparator: ",", decimalSeparator: ".", symbolOnLeft: true, spaceBetweenAmountAndSymbol: false, decimalDigits: 9)
    result["XTR"] = .init(symbol: "", thousandsSeparator: ",", decimalSeparator: ".", symbolOnLeft: true, spaceBetweenAmountAndSymbol: false, decimalDigits: 0)
    return result
}

private let currencyFormatterEntries = loadCurrencyFormatterEntries()

private func currencyFormatterEntry(_ currency: String, in entries: [String: CurrencyFormatterEntry]) -> CurrencyFormatterEntry {
    entries[currency] ?? .init(symbol: currency.uppercased(), thousandsSeparator: ",", decimalSeparator: ".", symbolOnLeft: true, spaceBetweenAmountAndSymbol: true, decimalDigits: 2)
}

public func currencyDecimalDigits(_ currency: String) -> Int {
    currencyFormatterEntry(currency, in: currencyFormatterEntries).decimalDigits
}

public func fractionalToCurrencyAmount(value: Double, currency: String) -> Int64? {
    currencyMinorUnits(value: value, decimalDigits: currencyDecimalDigits(currency))
}

func currencyMinorUnits(value: Double, decimalDigits: Int) -> Int64? {
    let factor = pow(10.0, Double(decimalDigits))
    return Int64(exactly: (value * factor).rounded())
}

public func formatCurrencyAmount(_ amount: Int64, currency: String) -> String {
    formatCurrencyAmount(amount, currency: currency, entries: currencyFormatterEntries)
}

func formatCurrencyAmount(_ amount: Int64, currency: String, entries: [String: CurrencyFormatterEntry]) -> String {
    let entry = currencyFormatterEntry(currency, in: entries)
    let digits = "\(amount.magnitude)"
    let padded = String(repeating: "0", count: max(0, entry.decimalDigits + 1 - digits.count)) + digits
    let integer = padded.dropLast(entry.decimalDigits)
    var grouped = ""
    for (offset, digit) in integer.enumerated() {
        if offset > 0, (integer.count - offset).isMultiple(of: 3) { grouped += entry.thousandsSeparator }
        grouped.append(digit)
    }
    let number = entry.decimalDigits > 0 ? grouped + entry.decimalSeparator + padded.suffix(entry.decimalDigits) : grouped
    let space = entry.spaceBetweenAmountAndSymbol ? " " : ""
    return (amount < 0 ? "-" : "") + (entry.symbolOnLeft ? entry.symbol + space + number : number + space + entry.symbol)
}
