import Foundation
import Localization

enum L {
    enum starGift {
        static var onchainOfferErrorAlreadyActive: String { Localization.translate(key: "StarGift.OnchainOffer.Error.AlreadyActive", hash: 0xcd311352f1774647) }
        static var onchainOfferErrorInProgress: String { Localization.translate(key: "StarGift.OnchainOffer.Error.InProgress", hash: 0xc8e2aa811416de1b) }
        static var onchainOfferErrorNotMinted: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotMinted", hash: 0x6bebb16fef915dc8) }
        static var onchainOfferErrorNotOwner: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotOwner", hash: 0x3fbfe5883572d359) }
        static var onchainOfferErrorOnSale: String { Localization.translate(key: "StarGift.OnchainOffer.Error.OnSale", hash: 0xa19b6e88a3a57344) }
        static var onchainOfferErrorPrice: String { Localization.translate(key: "StarGift.OnchainOffer.Error.Price", hash: 0xca6628f51989a226) }
    }
}
