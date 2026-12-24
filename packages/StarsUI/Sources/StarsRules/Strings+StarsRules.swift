import Foundation
import Localization

enum L {
    enum chat {
        static var serviceOfferExpired: String { Localization.translate(key: "Chat.Service.Offer.Expired", hash: 0x6d8c58b96f2832da) }
        static var serviceOfferRejected: String { Localization.translate(key: "Chat.Service.Offer.Rejected", hash: 0x11ae05746bbeb64e) }
    }

    enum starGift {
        static var onchainOfferAwaitingExpiryConfirmation: String { Localization.translate(key: "StarGift.OnchainOffer.AwaitingExpiryConfirmation", hash: 0x6fa2d29112825366) }
        static var onchainOfferAwaitingGiftDelivery: String { Localization.translate(key: "StarGift.OnchainOffer.AwaitingGiftDelivery", hash: 0x2cf351e94e1cad94) }
        static func onchainOfferBuyerRefund(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.BuyerRefund", hash: 0xbae629fd5e8e325a, [p1]) }
        static func onchainOfferCancellationFee(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.CancellationFee", hash: 0xee284321e49520fe, [p1]) }
        static var onchainOfferCancellationProcessing: String { Localization.translate(key: "StarGift.OnchainOffer.CancellationProcessing", hash: 0x8a484a7827118535) }
        static var onchainOfferErrorAlreadyActive: String { Localization.translate(key: "StarGift.OnchainOffer.Error.AlreadyActive", hash: 0xcd311352f1774647) }
        static var onchainOfferErrorInProgress: String { Localization.translate(key: "StarGift.OnchainOffer.Error.InProgress", hash: 0xc8e2aa811416de1b) }
        static var onchainOfferErrorNotMinted: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotMinted", hash: 0x6bebb16fef915dc8) }
        static var onchainOfferErrorNotOwner: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotOwner", hash: 0x3fbfe5883572d359) }
        static var onchainOfferErrorOnSale: String { Localization.translate(key: "StarGift.OnchainOffer.Error.OnSale", hash: 0xa19b6e88a3a57344) }
        static var onchainOfferErrorPrice: String { Localization.translate(key: "StarGift.OnchainOffer.Error.Price", hash: 0xca6628f51989a226) }
        static var onchainOfferGiftPurchased: String { Localization.translate(key: "StarGift.OnchainOffer.GiftPurchased", hash: 0xb3c220039b3d95f6) }
        static var onchainOfferOfferAccepted: String { Localization.translate(key: "StarGift.OnchainOffer.OfferAccepted", hash: 0xbc9dd8281d55e4cf) }
        static var onchainOfferOfferDeclined: String { Localization.translate(key: "StarGift.OnchainOffer.OfferDeclined", hash: 0xe69454eec7f089c3) }
        static func onchainOfferOfferExpiresIn(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.OfferExpiresIn", hash: 0xe597872ccb8aae34, [p1]) }
        static var onchainOfferOfferWithdrawn: String { Localization.translate(key: "StarGift.OnchainOffer.OfferWithdrawn", hash: 0x713c81fe27c179de) }
    }

    enum walletUI {
        static var integrationAwaitOnchainConfirmation: String { Localization.translate(key: "WalletUI.Integration.AwaitOnchainConfirmation", hash: 0x1230a1647b2f9f35) }
        static var integrationOfferActionUnavailable: String { Localization.translate(key: "WalletUI.Integration.OfferActionUnavailable", hash: 0xab804f2e2b100aa0) }
        static var integrationSelfPurchase: String { Localization.translate(key: "WalletUI.Integration.SelfPurchase", hash: 0xb126f649af6d7cd9) }
        static var integrationTooManyAttempts: String { Localization.translate(key: "WalletUI.Integration.TooManyAttempts", hash: 0x311a6e020258d214) }
    }
}
