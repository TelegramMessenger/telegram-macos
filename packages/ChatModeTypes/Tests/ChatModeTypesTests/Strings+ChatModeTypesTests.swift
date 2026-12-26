import Foundation
import Localization

enum L {
    enum chatList {
        static var serviceDestructingPhoto: String { Localization.translate(key: "ChatList.Service.DestructingPhoto", hash: 0x44016730f5f70cc8) }
        static var serviceDestructingVideo: String { Localization.translate(key: "ChatList.Service.DestructingVideo", hash: 0xdca662ae5d9d7516) }
    }

    enum serviceMessage {
        static var expiredPhoto: String { Localization.translate(key: "ServiceMessage.ExpiredPhoto", hash: 0xabc2f61ee7fa616f) }
        static var expiredVideo: String { Localization.translate(key: "ServiceMessage.ExpiredVideo", hash: 0x2eae4d17c50c864b) }
        static var expiredVideoMessage: String { Localization.translate(key: "ServiceMessage.ExpiredVideoMessage", hash: 0x66f68d694d209a0d) }
        static var expiredVoiceMessage: String { Localization.translate(key: "ServiceMessage.ExpiredVoiceMessage", hash: 0x07ae3bcfff5d6dd9) }
    }

    enum starGift {
        static var onchainOfferErrorAlreadyActive: String { Localization.translate(key: "StarGift.OnchainOffer.Error.AlreadyActive", hash: 0xcd311352f1774647) }
        static var onchainOfferErrorInProgress: String { Localization.translate(key: "StarGift.OnchainOffer.Error.InProgress", hash: 0xc8e2aa811416de1b) }
        static var onchainOfferErrorNotMinted: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotMinted", hash: 0x6bebb16fef915dc8) }
        static var onchainOfferErrorNotOwner: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotOwner", hash: 0x3fbfe5883572d359) }
        static var onchainOfferErrorOnSale: String { Localization.translate(key: "StarGift.OnchainOffer.Error.OnSale", hash: 0xa19b6e88a3a57344) }
        static var onchainOfferErrorPrice: String { Localization.translate(key: "StarGift.OnchainOffer.Error.Price", hash: 0xca6628f51989a226) }
    }
}
