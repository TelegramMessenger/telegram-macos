import LoomApp
import TelegramCore
import CurrencyFormat

extension ServiceTextContext {
    func giftText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        switch action {
        case let .starGiftOnchainOffer(offer):
            let price = walletGramsUnitText(formatTonAmountText(offer.amount, maxDecimalPositions: nil))
            if let gift = offer.gift.unique {
                text = L.textUtils.onchainGiftOfferDetails(gift.title, Int(gift.number), price)
            } else {
                text = L.textUtils.onchainGiftOffer(price)
            }
        case let .starGift(gift, _, _, _, _, _, _, _, _, upgradeStars, _, isPrepaidUpgrade, _, peerId, senderId, _, _, _, upgradeSeparate, auctionAcquired, _, _):
            if let gift = gift.generic {
                text = ChatServicePresentation.plain(ChatServicePresentation.starGift(
                    EngineMessage(message), authorName: authorName, accountPeerId: accountPeerId, price: gift.price, upgradeStars: upgradeStars, prepaid: isPrepaidUpgrade,
                    upgradeSeparate: upgradeSeparate, auctionAcquired: auctionAcquired, senderId: senderId, peerId: peerId, chat: false, plain: true
                )) ?? ""
            }
        case let .starGiftUnique(gift, isUpgrade, isTransferred, _, _, _, _, isPrepaidUpgrade, _, senderId, _, _, _, _, _, _, _, _, isCrafted, giftText, _, _):

            let authorName = senderId.flatMap { message.peers[$0]?.displayTitle } ?? self.authorName

            if case let .unique(gift) = gift {
                if let giftText, !giftText.isEmpty {
                    text = giftText
                } else if isCrafted || isTransferred || isUpgrade {
                    text = ChatServicePresentation.text("uniqueGift", [
                        "name": .string(authorName), "byAccount": .bool(authorId == accountPeerId), "crafted": .bool(isCrafted), "transferred": .bool(isTransferred),
                        "upgrade": .bool(isUpgrade && !isTransferred), "prepaid": .bool(isPrepaidUpgrade), "sent": .bool(senderId != nil), "plain": true
                    ]) ?? ""
                } else {
                    text = L.chatList.textUniqueGift(gift.title + " #\(gift.number)")
                }
            }
        case .starGiftPurchaseOffer, .starGiftPurchaseOfferDeclined:
            text = ChatServicePresentation.plain(ChatServicePresentation.giftOffer(action, in: message, byAccount: authorId == accountPeerId, plain: true)) ?? ""
        default:
            break
        }
        return (text, [])
    }
}
