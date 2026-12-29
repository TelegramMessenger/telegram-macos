import Foundation
import Localization

enum L {
    enum channel {
        static var eventLogOriginalMessage: String { Localization.translate(key: "Channel.EventLog.OriginalMessage", hash: 0xe6dd59525e63a7cd) }
    }

    enum chat {
        static var serviceItemBought: String { Localization.translate(key: "Chat.ServiceItem.Bought", hash: 0xe4e1685943a09e3f) }
        static func serviceItemOfferAccepted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.OfferAccepted", hash: 0xdf70b80092934d6e, [p1, p2]) }
        static func serviceItemOnChainGiftOffer(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.OnChainGiftOffer", hash: 0x755230f677b59c1a, [p1]) }
        static var serviceItemWalletUnavailable: String { Localization.translate(key: "Chat.ServiceItem.WalletUnavailable", hash: 0x0e974b9caa2d6ff2) }
        static func serviceOfferBoughtGift(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.BoughtGift", hash: 0xadfdf6846bbd06b5, [p1, p2, p3]) }
        static func serviceOfferSoldGift(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.SoldGift", hash: 0x3cf1d415c84cd9f4, [p1, p2, p3]) }
        static func serviceResale(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Resale", hash: 0xd895a837c434b528, [p1, p2, p3]) }
        static func serviceResaleYou(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Resale.You", hash: 0x96a5d38ee47364b2, [p1, p2, p3]) }
        static var serviceStarGiftRefunded: String { Localization.translate(key: "Chat.Service.StarGift.Refunded", hash: 0x85a3624d81a370eb) }
        static var serviceYou: String { Localization.translate(key: "Chat.Service.You", hash: 0x0ddca19d7154a3e4) }
    }

    enum chatService {
        static func copyProtectionWouldLikeDisable(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.WouldLikeDisable", hash: 0x1aab705565e9be2e, [p1]) }
        static func copyProtectionWouldLikeEnable(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.WouldLikeEnable", hash: 0x75965c4173118e54, [p1]) }
        static var craftedUniqueCollectible: String { Localization.translate(key: "ChatService.CraftedUniqueCollectible", hash: 0x29f52dc7aed4917f) }
    }

    enum gift {
        static var upgradeRefunded: String { Localization.translate(key: "Gift.Upgrade.Refunded", hash: 0xe177ae36c1db09f2) }
    }

    enum notification {
        static func starsGiftAssigned(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Assigned", hash: 0xddaea0121bbb41c4, [p1]) }
        static func starsGiftBoughtForYouself(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.BoughtForYouself", hash: 0x295a14190a3991fa, [p1]) }
    }

    enum star {
        static func transactionAvailabilityOf(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.Availability.Of", hash: 0x8c056ce94aa8c198, [p1, p2]) }
        static func transactionReleasedBy(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.Released.By", hash: 0x75c3a60d43831cba, [p1]) }
    }
}
