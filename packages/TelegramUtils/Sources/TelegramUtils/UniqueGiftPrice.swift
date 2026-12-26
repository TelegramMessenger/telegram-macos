import TelegramContext
import TelegramCore

extension StarGift.UniqueGift {
    public func resellStars(_ context: (any AccountContextProtocol)) -> CurrencyAmount? {
        if let value = self.resellAmounts?.first(where: { $0.currency == .stars }) {
            return value
        } else if let ton = self.resellAmounts?.first(where: { $0.currency == .ton }) {
            let usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
            let tons = Double(ton.amount.value) / 1_000_000_000
            let usdAmount = tons * usdRate
            return .init(amount: .init(value: Int64(usdAmount / 0.013), nanos: 0), currency: .stars)
        } else {
            return nil
        }
    }

    public var resell: CurrencyAmount? {
        return self.resellAmounts?.first(where: { $0.currency == (resellForTonOnly ? .ton : .stars) })
    }

    public func resell(_ currency: CurrencyAmount.Currency) -> CurrencyAmount? {
        return self.resellAmounts?.first(where: { $0.currency == currency })
    }

    public static var resaleOnlyForStars = false
    public func allowsResaleListing(onlyForStars: Bool = resaleOnlyForStars) -> Bool {
        !onlyForStars || !usesOnchainSale && !resellForTonOnly && (resell(.stars)?.amount ?? .zero) > .zero
    }
}
