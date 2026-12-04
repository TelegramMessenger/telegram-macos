import Cocoa
import TelegramCore
import TGCurrencyFormatter
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import TelegramContext
import SecureIdUtils
import InlineStickerLayer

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
                var finalPrice = gift.price
                if let upgradeStars, !upgradeSeparate {
                    finalPrice += upgradeStars
                }
                if authorId == accountPeerId {
                    if message.id.peerId == accountPeerId {
                        text = L.notification.starsGiftSelfBought(
                            L.star.listItemCount(Int(finalPrice))
                        )
                    } else {
                        if isPrepaidUpgrade, let upgradeStars {
                            text = L.chat.starsGiftUpgradeSent(
                                L.star.listItemCount(Int(upgradeStars))
                            )
                        } else {
                            text = L.chat.starsGiftSentYou(
                                L.star.listItemCount(Int(finalPrice))
                            )
                        }
                    }

                } else {
                    if auctionAcquired {
                        text = L.notification.starsGiftSelfAuctionBought(
                            L.star.listItemCount(Int(gift.price)))
                    } else if isPrepaidUpgrade, let upgradeStars {
                        text = L.chat.starsGiftUpgradeSentBy(
                            authorName,
                            L.star.listItemCount(Int(upgradeStars))
                        )
                    } else {
                        if let senderId, let author = message.peers[senderId], let peerId = peerId, let toPeer = message.peers[peerId] {
                            text = L.chat.serviceStarGiftChannelSelt(author.displayTitle, toPeer.displayTitle, L.star.listItemCount(Int(finalPrice)))
                        } else {
                            text = L.chat.serviceStarGiftSent(authorName, L.star.listItemCount(Int(finalPrice)))
                        }
                    }

                }
            } else {
                if authorId == accountPeerId {
                    text = L.chat.serviceStarGiftSentYou(L.star.listItemCount(Int(gift.generic!.price)))
                } else {
                    text = L.chat.serviceStarGiftSent(authorName, L.star.listItemCount(Int(gift.generic!.price)))
                }
            }
        case let .starGiftUnique(gift, isUpgrade, isTransferred, _, _, _, _, isPrepaidUpgrade, _, senderId, _, _, _, _, _, _, _, _, isCrafted, giftText, _, _):

            let authorName = senderId.flatMap { message.peers[$0]?.displayTitle } ?? self.authorName

            if case let .unique(gift) = gift {
                if let giftText, !giftText.isEmpty {
                    text = giftText
                } else if isCrafted {
                    text = L.chatService.craftedUniqueCollectible
                } else if isTransferred {
                    if authorId == accountPeerId {
                        text = L.notification.starsGiftTransferYou
                    } else {
                        text = L.notification.starsGiftTransfer(authorName)
                    }
                } else if isUpgrade {
                    if authorId == accountPeerId {
                        if isPrepaidUpgrade {
                            text = L.notification.starsGiftUpgradePrepaidYou(authorName)
                        } else {
                            text = L.notification.starsGiftUpgradeYou(authorName)
                        }
                    } else {
                        if isPrepaidUpgrade {
                            text = L.notification.starsGiftUpgradePrepaid(authorName)
                        } else if let _ = senderId {
                            text = L.notification.starsGiftUpgradeChannel(authorName)
                        } else {
                            text = L.notification.starsGiftUpgrade(authorName)
                        }
                    }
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
