import Foundation
import LoomCore
import LoomTelegram
import TelegramContext

enum FragmentGiftPriceLoomLibrary {
    static func limits(_ context: any AccountContextProtocol) -> FragmentGiftPriceLimits {
        return FragmentGiftPriceLimits(
            minimum: context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_min", orElse: Double(FragmentGiftPriceLimits.defaultMinimum)),
            maximum: context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_max", orElse: Double(FragmentGiftPriceLimits.defaultMaximum))
        )
    }

    static func state(initialAmount: Int64?, title: String?, isChangingPrice: Bool) -> [String: Value] {
        var state: [String: Value] = [
            "changing": .bool(isChangingPrice),
            "amountText": .string(initialAmount.map(fragmentGiftPriceInput) ?? ""),
        ]
        if let title {
            state["titleKey"] = .string(title)
        }
        return state
    }

    static func make(limits: FragmentGiftPriceLimits, token: String) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.fragmentPrice])
        libraries.implement("fragmentPrice.limits") { _ in
            .record([
                "min": .int(Int(limits.minimum)),
                "max": .int(Int(limits.maximum)),
                "minText": .string(fragmentGiftDisplayPrice(limits.minimum)),
                "maxText": .string(fragmentGiftDisplayPrice(limits.maximum)),
            ])
        }
        libraries.implement("fragmentPrice.correct") { args in
            guard let corrected = limits.correctedInput(args.first?.text ?? "") else { return .null }
            return .record(["text": .string(corrected.text), "clamped": .bool(corrected.clamped)])
        }
        libraries.implement("fragmentPrice.valid") { args in
            guard let amount = limits.validAmount(args.first?.text ?? "") else { return .null }
            return .int(Int(amount))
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
