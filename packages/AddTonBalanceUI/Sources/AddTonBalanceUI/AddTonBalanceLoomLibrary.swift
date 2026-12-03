import CurrencyFormat
import LoomCore
import TelegramUtils

public enum AddTonBalanceLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implement("tonFunding.amount") { args in
            guard let amount = args.first?.asInt else { return .null }
            let printableAmount = max(Int64(amount), Int64.min + 1)
            return .string(formatCurrencyAmount(printableAmount, currency: TON).prettyCurrencyNumberUsd)
        }
    }
}
