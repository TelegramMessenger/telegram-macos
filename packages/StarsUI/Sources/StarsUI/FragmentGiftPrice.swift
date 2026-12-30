import CurrencyFormat

func fragmentGiftDisplayPrice(_ nanotons: Int64) -> String {
    return formatTonAmountText(nanotons, maxDecimalPositions: nil) + " TON"
}
