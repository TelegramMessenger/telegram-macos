import CurrencyFormat
import LoomCore
import LoomTelegram
import TelegramContext

enum FragmentGiftPriceLoomLibrary {
    static func limits(_ context: any AccountContextProtocol) -> (minimum: Double, maximum: Double) {
        return (
            minimum: context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_min", orElse: .nan),
            maximum: context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_max", orElse: .nan)
        )
    }

    static func state(title: String?, isChangingPrice: Bool) -> [String: Value] {
        var state: [String: Value] = ["changing": .bool(isChangingPrice)]
        if let title {
            state["titleKey"] = .string(title)
        }
        return state
    }

    static func make(minimum: Double, maximum: Double, initialAmount: Int64?, token: String) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.fragmentPrice])
        libraries.implementSource("fragmentPrice.model") { _, _, update in
            update(.record([
                "min": Int(exactly: minimum).map(Value.int) ?? .null,
                "max": Int(exactly: maximum).map(Value.int) ?? .null,
                "initialAmount": initialAmount.map { .int(Int($0)) } ?? .null,
            ]))
            return {}
        }
        libraries.implement("fragmentPrice.displayAmount") { args in
            guard let amount = args.first?.asInt else { return .null }
            return .string(formatTonAmountText(Int64(amount), maxDecimalPositions: nil))
        }
        libraries.implement("fragmentPrice.result") { args in
            guard let amount = args.first?.asInt else { return .null }
            return .record(["amount": .int(amount), "token": .string(token)])
        }
        return libraries
    }

    static func result(_ value: Value, token: String) -> Int64? {
        guard case let .record(fields) = value, fields["token"]?.asString == token,
              let amount = fields["amount"]?.asInt, amount > 0 else { return nil }
        return Int64(amount)
    }
}
