import Foundation

struct StarsAmount { let value: Int64; let nanos: Int32 }
struct CurrencyAmount {
    enum Currency { case ton, stars }
    let amount: StarsAmount
    let currency: Currency
    var fullyFormatted: String { "\(amount.value) \(currency)" }
}
struct SaleContext {
    var appConfiguration: SaleContext { self }
    func getGeneralValueDouble(_ key: String, orElse fallback: Double) -> Double { fallback }
    func marketComission(_ currency: CurrencyAmount.Currency) -> Double { 0.8 }
}
extension String { var prettyCurrencyNumberUsd: String { self } }
func fragmentGiftPriceNanotons(_ value: String) -> Int64? {
    Double(value).flatMap { Int64(exactly: ($0 * 1_000_000_000).rounded(.towardZero)) }
}
