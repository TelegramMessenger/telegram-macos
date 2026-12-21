import TelegramCore
import Postbox
import CurrencyFormat
import TelegramTheme
import TelegramUtils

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
                text = genericStarGiftServiceText(
                    message, authorName: authorName, accountPeerId: accountPeerId, authoredByAccount: authorId == accountPeerId,
                    price: gift.price, upgradeStars: upgradeStars, prepaid: isPrepaidUpgrade, upgradeSeparate: upgradeSeparate,
                    auctionAcquired: auctionAcquired, senderId: senderId, peerId: peerId, style: .preview
                )
            } else if authorId == accountPeerId {
                text = L.chat.serviceStarGiftSentYou(L.star.listItemCount(Int(gift.generic!.price)))
            } else {
                text = L.chat.serviceStarGiftSent(authorName, L.star.listItemCount(Int(gift.generic!.price)))
            }
        case let .starGiftUnique(gift, isUpgrade, isTransferred, _, _, _, _, isPrepaidUpgrade, _, senderId, _, _, _, _, _, _, _, _, isCrafted, giftText, _, _):

            let authorName = senderId.flatMap { message.peers[$0]?.displayTitle } ?? self.authorName

            if case let .unique(gift) = gift {
                if let giftText, !giftText.isEmpty {
                    text = giftText
                } else if isCrafted {
                    text = L.chatService.craftedUniqueCollectible
                } else if isTransferred {
                    text = uniqueGiftTransferServiceText(peerName: authorName, authoredByAccount: authorId == accountPeerId)
                } else if isUpgrade {
                    text = uniqueGiftUpgradeServiceText(peerName: authorName, authoredByAccount: authorId == accountPeerId, isPrepaid: isPrepaidUpgrade, hasSender: senderId != nil)
                } else {
                    text = L.chatList.textUniqueGift(gift.title + " #\(gift.number)")
                }
            }
        case let .starGiftPurchaseOfferDeclined(gift, amount, hasExpired):
            if let gift = gift.unique {
                let giftString = "\(gift.title) #\(gift.number)"
                let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                if hasExpired {
                    if authorId == accountPeerId {
                        text = L.chat.serviceOfferExpiredYou(peerName, giftString, amount.fullyFormatted)
                    } else {
                        text = L.chat.serviceOfferExpiredOther(peerName, giftString, amount.fullyFormatted)
                    }
                } else {
                    if authorId == accountPeerId {
                        text = L.chat.serviceOfferRejectedYou(peerName, giftString, amount.fullyFormatted)
                    } else {
                        text = L.chat.serviceOfferRejectedOther(peerName, giftString, amount.fullyFormatted)
                    }
                }
            }
        case let .starGiftPurchaseOffer(gift, amount, _, _, _):
            if let gift = gift.unique {
                let giftString = "\(gift.title) #\(gift.number)"
                let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                if authorId != accountPeerId {
                    text = L.chat.serviceOfferReceivedOffer(peerName, amount.fullyFormatted, giftString)
                } else {
                    text = L.chat.serviceOfferSentOffer(amount.fullyFormatted, peerName, giftString)
                }
            }
        default:
            break
        }
        return (text, [])
    }
}


public func uniqueGiftTransferServiceText(peerName: String, authoredByAccount: Bool) -> String {
    return authoredByAccount ? L.notification.starsGiftTransferYou : L.notification.starsGiftTransfer(peerName)
}

public func uniqueGiftUpgradeServiceText(peerName: String, authoredByAccount: Bool, isPrepaid: Bool, hasSender: Bool) -> String {
    switch (authoredByAccount, isPrepaid, hasSender) {
    case (true, true, _): return L.notification.starsGiftUpgradePrepaidYou(peerName)
    case (true, false, _): return L.notification.starsGiftUpgradeYou(peerName)
    case (false, true, _): return L.notification.starsGiftUpgradePrepaid(peerName)
    case (false, false, true): return L.notification.starsGiftUpgradeChannel(peerName)
    case (false, false, false): return L.notification.starsGiftUpgrade(peerName)
    }
}

public enum StarGiftServiceTextStyle {
    case preview
    case chat(recipient: EnginePeer?)
}

public func genericStarGiftServiceText(
    _ message: Message, authorName: String, accountPeerId: PeerId, authoredByAccount: Bool,
    price: Int64, upgradeStars: Int64?, prepaid: Bool, upgradeSeparate: Bool,
    auctionAcquired: Bool, senderId: PeerId?, peerId: PeerId?, style: StarGiftServiceTextStyle
) -> String {
    let finalPrice = price + (upgradeSeparate ? 0 : upgradeStars ?? 0)
    if authoredByAccount {
        if message.id.peerId == accountPeerId {
            return L.notification.starsGiftSelfBought(L.star.listItemCount(Int(finalPrice)))
        }
        switch style {
        case .preview:
            if prepaid, let upgradeStars {
                return L.chat.starsGiftUpgradeSent(L.star.listItemCount(Int(upgradeStars)))
            }
            return L.chat.starsGiftSentYou(L.star.listItemCount(Int(finalPrice)))
        case let .chat(recipient):
            if prepaid, let upgradeStars, let recipient {
                let giftValue = L.star.listItemCount(Int(upgradeStars))
                let recipientName = recipient._asPeer().compactDisplayTitle
                if let senderId, let sender = message.peers[senderId] {
                    return senderId == accountPeerId
                        ? L.notification.starsGiftUpgradeToSelf(giftValue, recipientName)
                        : L.notification.starsGiftUpgradeFromOther(giftValue, recipientName, sender.compactDisplayTitle)
                }
                return L.notification.starsGiftUpgradeGeneric(giftValue, recipientName)
            }
            return L.chat.serviceStarGiftSentYou(L.star.listItemCount(Int(finalPrice)))
        }
    }

    if auctionAcquired {
        return L.notification.starsGiftSelfAuctionBought(L.star.listItemCount(Int(price)))
    }
    if prepaid, let upgradeStars {
        let stars = L.star.listItemCount(Int(upgradeStars))
        switch style {
        case .preview:
            return L.chat.starsGiftUpgradeSentBy(authorName, stars)
        case .chat:
            if let senderId, senderId != accountPeerId, let sender = message.peers[senderId] {
                return L.chat.starsGiftUpgradeOther(authorName, stars, sender.compactDisplayTitle)
            }
            return L.chat.starsGiftUpgradeSelf(authorName, stars)
        }
    }
    let stars = L.star.listItemCount(Int(finalPrice))
    if let senderId, let sender = message.peers[senderId], let peerId, let recipient = message.peers[peerId] {
        return L.chat.serviceStarGiftChannelSelt(sender.displayTitle, recipient.displayTitle, stars)
    }
    return L.chat.serviceStarGiftSent(authorName, stars)
}
