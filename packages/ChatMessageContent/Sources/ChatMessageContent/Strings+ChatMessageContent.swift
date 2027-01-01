import Foundation
import Localization

enum L {
    enum channel {
        static var eventLogOriginalMessage: String { Localization.translate(key: "Channel.EventLog.OriginalMessage", hash: 0xe6dd59525e63a7cd) }
    }

    enum chat {
        static var serviceItemBought: String { Localization.translate(key: "Chat.ServiceItem.Bought", hash: 0xe4e1685943a09e3f) }
        static var serviceItemWalletUnavailable: String { Localization.translate(key: "Chat.ServiceItem.WalletUnavailable", hash: 0x0e974b9caa2d6ff2) }
        static var serviceStarGiftRefunded: String { Localization.translate(key: "Chat.Service.StarGift.Refunded", hash: 0x85a3624d81a370eb) }
    }

    enum gift {
        static var upgradeRefunded: String { Localization.translate(key: "Gift.Upgrade.Refunded", hash: 0xe177ae36c1db09f2) }
    }

    enum star {
        static func transactionAvailabilityOf(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.Availability.Of", hash: 0x8c056ce94aa8c198, [p1, p2]) }
        static func transactionReleasedBy(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.Released.By", hash: 0x75c3a60d43831cba, [p1]) }
    }
}
