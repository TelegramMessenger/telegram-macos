import LoomCore
import TelegramCore
import XCTest
@testable import StarsRules

final class StarsPaymentFormFailureTests: XCTestCase {
    func testPaymentSurfacesPreserveTheirArgumentsAndText() {
        EnglishCatalog.install()
        let cases: [(SendBotPaymentFormError, String, String?, String)] = [
            (.alreadyPaid, "alreadyPaid", "Checkout.ErrorInvoiceAlreadyPaid", "You have already paid for this item."),
            (.generic, "generic", "UnknownError", "An error occurred, please try again later."),
            (.paymentFailed, "paymentFailed", "Checkout.ErrorPaymentFailed", "Payment failed. Your card has not been billed."),
            (.precheckoutFailed, "precheckoutFailed", "Checkout.ErrorPrecheckoutFailed", "The bot couldn't process your payment. Your card has not been billed."),
            (.starGiftOutOfStock, "starGiftOutOfStock", "Gift.SoldOut.Error", "This gift has sold out"),
            (.disallowedStarGift, "disallowedStarGift", "Gift.Send.Disallow.Error", "User is not accepting gifts"),
            (.starGiftUserLimit, "starGiftUserLimit", "Gift.Options.Gift.BuyLimitReached", "You've already reached limit to send this gift."),
            (.serverProvided("Offline server message"), "serverProvided", nil, "Offline server message"),
            (.serverProvided(""), "serverProvided", nil, ""),
        ]
        for (error, code, key, text) in cases {
            let failure = StarsPaymentFormFailure(error)
            let message: Value = key == nil ? .string(text) : .null
            XCTAssertEqual(failure.previewArguments, [.string(code), .string(message.asString ?? "")])
            XCTAssertEqual(failure.checkoutArguments, key == nil ? [.string(code), message] : [.string(code)])
            XCTAssertEqual(failure.auctionArguments, [key.map(Value.string) ?? .null, message])
            XCTAssertEqual(failure.localizedText, text)
        }
    }
}
