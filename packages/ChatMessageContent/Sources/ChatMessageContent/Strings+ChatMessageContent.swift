import Foundation
import Localization

enum L {
    enum channel {
        static var eventLogOriginalMessage: String { Localization.translate(key: "Channel.EventLog.OriginalMessage", hash: 0xe6dd59525e63a7cd) }
    }

    enum chat {
        static func serviceBirthdaySuggestedToOther(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Birthday.SuggestedToOther", hash: 0x7df1d2fffeb8a679, [p1]) }
        static func serviceBirthdaySuggestedToYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Birthday.SuggestedToYou", hash: 0x499b2ffc8528fb57, [p1]) }
        static var serviceGiftBurnedHeader: String { Localization.translate(key: "Chat.Service.Gift.BurnedHeader", hash: 0x6f2d16182162fd0c) }
        static var serviceGiftRibbonBurned: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Burned", hash: 0xc252513dbb5fda8e) }
        static var serviceGiftRibbonGift: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Gift", hash: 0xfa0863e2e7a9e2c0) }
        static var serviceGiftRibbonSold: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Sold", hash: 0x9659cda53e4f434a) }
        static var serviceGiftUnpackIncoming: String { Localization.translate(key: "Chat.Service.GiftUnpack.Incoming", hash: 0x7d24d417535f590f) }
        static func serviceGiftUnpackOutgoing(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GiftUnpack.Outgoing", hash: 0x933e62fe051c76c3, [p1]) }
        static var serviceItemBought: String { Localization.translate(key: "Chat.ServiceItem.Bought", hash: 0xe4e1685943a09e3f) }
        static func serviceItemOfferAccepted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.OfferAccepted", hash: 0xdf70b80092934d6e, [p1, p2]) }
        static func serviceItemOnChainGiftOffer(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.OnChainGiftOffer", hash: 0x755230f677b59c1a, [p1]) }
        static var serviceItemWalletUnavailable: String { Localization.translate(key: "Chat.ServiceItem.WalletUnavailable", hash: 0x0e974b9caa2d6ff2) }
        static func serviceOfferBoughtGift(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.BoughtGift", hash: 0xadfdf6846bbd06b5, [p1, p2, p3]) }
        static func serviceOfferReceivedOffer(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.ReceivedOffer", hash: 0x16da61cfb2ae6d9f, [p1, p2, p3]) }
        static func serviceOfferSentOffer(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.SentOffer", hash: 0x3e695cff5deba7e6, [p1, p2, p3]) }
        static func serviceOfferSoldGift(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.SoldGift", hash: 0x3cf1d415c84cd9f4, [p1, p2, p3]) }
        static func serviceResale(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Resale", hash: 0xd895a837c434b528, [p1, p2, p3]) }
        static func serviceResaleYou(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Resale.You", hash: 0x96a5d38ee47364b2, [p1, p2, p3]) }
        static func serviceStarGiftFor(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.For", hash: 0x822ea61748857479, [p1]) }
        static func serviceStarGiftFrom(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.From", hash: 0x61e7ec7f6113228a, [p1]) }
        static var serviceStarGiftRefunded: String { Localization.translate(key: "Chat.Service.StarGift.Refunded", hash: 0x85a3624d81a370eb) }
        static var serviceSuggestPostStatusApproved: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Approved", hash: 0x24cb60716288b10e) }
        static var serviceSuggestPostStatusRejected: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected", hash: 0x7fbffd83e3f43ea0) }
    }

    enum chatService {
        static var craftedGift: String { Localization.translate(key: "ChatService.CraftedGift", hash: 0xdf36b1e4a5bb4163) }
        static var craftedUniqueCollectible: String { Localization.translate(key: "ChatService.CraftedUniqueCollectible", hash: 0x29f52dc7aed4917f) }
        static func giftOfferExpiredIncoming(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.ExpiredIncoming", hash: 0xb2cfdf1c3bdbb428, [p1, p2, p3]) }
        static func giftOfferExpiredOutgoing(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.ExpiredOutgoing", hash: 0x9ee9da3bbd236486, [p1, p2, p3]) }
        static func giftOfferRejectedIncoming(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.RejectedIncoming", hash: 0x625d7abefd95e758, [p1, p2, p3]) }
        static func giftOfferRejectedOutgoing(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.RejectedOutgoing", hash: 0xbcc0311410f845a2, [p1, p2, p3]) }
        static var phoneNumberRequest: String { Localization.translate(key: "ChatService.PhoneNumberRequest", hash: 0x7e0fc738e0ae7b58) }
    }

    enum gift {
        static var upgradeRefunded: String { Localization.translate(key: "Gift.Upgrade.Refunded", hash: 0xe177ae36c1db09f2) }
    }

    enum notification {
        static var starGiftPurchasedTitle: String { Localization.translate(key: "Notification.StarGift.Purchased.Title", hash: 0xd648f7bbd70c65bb) }
        static var starGiftSelfTitle: String { Localization.translate(key: "Notification.StarGift.Self.Title", hash: 0x813a22d7f5c06230) }
        static var starGiftUpgradedTitle: String { Localization.translate(key: "Notification.StarGift.Upgraded.Title", hash: 0x1e13d1a1465160e1) }
        static func starsGiftBoughtForYouself(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.BoughtForYouself", hash: 0x295a14190a3991fa, [p1]) }
        static var starsGiftSubtitleSelf: String { Localization.translate(key: "Notification.StarsGift.Subtitle.Self", hash: 0x6993728a02bf55c8) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static func transactionAvailabilityOf(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.Availability.Of", hash: 0x8c056ce94aa8c198, [p1, p2]) }
        static func transactionReleasedBy(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.Released.By", hash: 0x75c3a60d43831cba, [p1]) }
    }

    enum stars {
        static func starGiftTextConvertedIncoming(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Converted.Incoming", hash: 0x48965334765d2161, [p1]) }
        static func starGiftTextConvertedOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Converted.Outgoing", hash: 0x7e02f8365f811f94, [p1, p2]) }
        static func starGiftTextIncoming(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Incoming", hash: 0x9903dcaddebcd240, [p1]) }
        static func starGiftTextIncomingChannel(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Incoming.Channel", hash: 0x27a2b99d50481ece, [p1]) }
        static var starGiftTextKeptOnPageIncoming: String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Incoming", hash: 0xe01b345938bdde5c) }
        static func starGiftTextKeptOnPageOutgoing(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Outgoing", hash: 0x7c8d61bb22a7999d, [p1]) }
        static func starGiftTextOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Outgoing", hash: 0xc093190ff87f94b4, [p1, p2]) }
    }
}
