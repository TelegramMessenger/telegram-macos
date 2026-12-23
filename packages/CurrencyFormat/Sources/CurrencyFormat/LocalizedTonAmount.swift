public func walletGramsUnitText(_ value: String) -> String {
    return value == "1" ? L.tonAmountFormat.gram(value) : L.tonAmountFormat.grams(value)
}

public func formatGramsText(_ amount: Int64, maxDecimalPositions: Int) -> String {
    return walletGramsUnitText(formatTonAmountText(amount, maxDecimalPositions: maxDecimalPositions))
}
