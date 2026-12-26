import Foundation
import PlatformServices

public var walletDecimalSeparator: String {
    return SystemLanguage.formats.decimalSeparator ?? "."
}

public var walletGroupingSeparator: String {
    return SystemLanguage.formats.groupingSeparator ?? ","
}

func walletFormattedNumber(_ count: Int64, _ groupingSeparator: String) -> String {
    var result = count < 0 ? "-" : ""
    appendGroupedUnsignedInteger(count.magnitude, groupingSeparator, to: &result)
    return result
}

public func formatTonAmountText(_ value: Int64, showPlus: Bool = false, maxDecimalPositions: Int? = 2) -> String {
    let magnitude = value.magnitude
    let integerPart = magnitude / 1_000_000_000
    let fractionalPart = magnitude % 1_000_000_000
    let decimalPositions = min(9, max(0, maxDecimalPositions ?? 9))

    let fractionalDigits = String(fractionalPart)
    let fullFractionalPart = String(repeating: "0", count: 9 - fractionalDigits.count) + fractionalDigits
    var fractionalPartString = String(fullFractionalPart.prefix(decimalPositions))
    if integerPart == 0 && magnitude != 0 && fractionalPartString.allSatisfy({ $0 == "0" }) {
        fractionalPartString = fullFractionalPart
    }
    trimFractionZeros(&fractionalPartString)

    var balanceText = walletFormattedNumber(Int64(integerPart), walletGroupingSeparator)
    if !fractionalPartString.isEmpty {
        balanceText += walletDecimalSeparator + fractionalPartString
    }

    if value < 0 {
        balanceText.insert("-", at: balanceText.startIndex)
    } else if showPlus {
        balanceText.insert("+", at: balanceText.startIndex)
    }

    return balanceText
}

private let walletFullDecimalPositions = 9

private func trimFractionZeros(_ digits: inout String) {
    while digits.hasSuffix("0") {
        digits.removeLast()
    }
}

private func walletValueRoundsToZero(_ value: Double, decimalPositions: Int) -> Bool {
    return abs(value) < 0.5 / pow(10.0, Double(decimalPositions))
}

public func formatFiatValue(_ value: Double, currencySymbol: String, maxDecimalPositions: Int = 2) -> String {
    let decimalSeparator = walletDecimalSeparator
    let groupingSeparator = walletGroupingSeparator
    let needsFullPrecision = maxDecimalPositions < walletFullDecimalPositions
        && walletValueRoundsToZero(value, decimalPositions: maxDecimalPositions)
        && !walletValueRoundsToZero(value, decimalPositions: walletFullDecimalPositions)
    let decimalPositions = needsFullPrecision ? walletFullDecimalPositions : maxDecimalPositions
    var formattedValue = String(
        format: "%0.\(decimalPositions)f",
        locale: Locale(identifier: "en_US_POSIX"),
        value
    )
    if needsFullPrecision {
        trimFractionZeros(&formattedValue)
    }
    if decimalSeparator != "." {
        formattedValue = formattedValue.replacingOccurrences(of: ".", with: decimalSeparator)
    }
    let split = decimalSeparator.first.flatMap { formattedValue.firstIndex(of: $0) } ?? formattedValue.endIndex
    guard let integer = Int64(formattedValue[..<split]) else { return currencySymbol + formattedValue }
    var grouped = walletFormattedNumber(integer, groupingSeparator)
    if integer == 0, split != formattedValue.endIndex, formattedValue.hasPrefix("-") {
        grouped.insert("-", at: grouped.startIndex)
    }
    return "\(currencySymbol)\(grouped)\(formattedValue[split...])"
}

public func formatTonFiatValue(_ value: Int64, divide: Bool = true, rate: Double = 1.0, currencySymbol: String, maxDecimalPositions: Int = 2) -> String {
    let normalizedValue: Double = divide ? Double(value) / 1000000000 : Double(value)
    return formatFiatValue(
        normalizedValue * rate,
        currencySymbol: currencySymbol,
        maxDecimalPositions: maxDecimalPositions
    )
}

public func formatTonUsdValue(_ value: Int64, divide: Bool = true, rate: Double = 1.0, maxDecimalPositions: Int = 2) -> String {
    return formatTonFiatValue(
        value,
        divide: divide,
        rate: rate,
        currencySymbol: "$",
        maxDecimalPositions: maxDecimalPositions
    )
}
