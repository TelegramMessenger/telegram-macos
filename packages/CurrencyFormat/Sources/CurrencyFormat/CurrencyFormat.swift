import Foundation
import TelegramRust

public func currencyDecimalDigits(_ currency: String) -> Int {
    var digits: [UInt8] = [2]
    _ = telegram_currency_digits(0, currency, currency.utf8.count, &digits, 1)
    return Int(digits[0])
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
    let write = trimZeros ? telegram_currency_short_price : telegram_currency_price
    var text = [UInt8](repeating: 0, count: currency.utf8.count + 65)
    guard write(UInt64(bitPattern: amount), currency, currency.utf8.count, &text, text.count) == TELEGRAM_RUST_DONE else { return currency }
    return String(decoding: text[Int(text[0])...], as: UTF8.self)
}
