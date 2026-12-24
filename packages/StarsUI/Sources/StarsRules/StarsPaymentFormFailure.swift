import Localization
import LoomCore
import TelegramCore

package struct StarsPaymentFormFailure {
    package let code: String
    package let serverMessage: String?
    private let localizationKey: String?

    package init(_ error: SendBotPaymentFormError) {
        switch error {
        case .alreadyPaid: (code, localizationKey, serverMessage) = ("alreadyPaid", "Checkout.ErrorInvoiceAlreadyPaid", nil)
        case .generic: (code, localizationKey, serverMessage) = ("generic", "UnknownError", nil)
        case .paymentFailed: (code, localizationKey, serverMessage) = ("paymentFailed", "Checkout.ErrorPaymentFailed", nil)
        case .precheckoutFailed: (code, localizationKey, serverMessage) = ("precheckoutFailed", "Checkout.ErrorPrecheckoutFailed", nil)
        case .starGiftOutOfStock: (code, localizationKey, serverMessage) = ("starGiftOutOfStock", "Gift.SoldOut.Error", nil)
        case .disallowedStarGift: (code, localizationKey, serverMessage) = ("disallowedStarGift", "Gift.Send.Disallow.Error", nil)
        case .starGiftUserLimit: (code, localizationKey, serverMessage) = ("starGiftUserLimit", "Gift.Options.Gift.BuyLimitReached", nil)
        case let .serverProvided(text): (code, localizationKey, serverMessage) = ("serverProvided", nil, text)
        }
    }

    package var previewArguments: [Value] {
        [.string(code), .string(serverMessage ?? "")]
    }

    package var checkoutArguments: [Value] {
        if let serverMessage { return [.string(code), .string(serverMessage)] }
        return [.string(code)]
    }

    package var auctionArguments: [Value] {
        [localizationKey.map(Value.string) ?? .null, serverMessage.map(Value.string) ?? .null]
    }

    package var localizedText: String {
        serverMessage ?? translate(key: localizationKey ?? "UnknownError", [])
    }
}
