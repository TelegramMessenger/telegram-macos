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
    func paymentText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case let .paymentSent(currency, totalAmount, _,  _, _):
            text = L.chat.listServicePaymentSent(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency))
        case let .giftPremium(currency, amount, _, _, _, _, _):
            let formatted: String
            if currency == XTR {
                formatted = L.star.listItemCount(Int(amount))
            } else {
                formatted = formatCurrencyAmount(amount, currency: currency)
            }
            if authorId == accountPeerId {
                text = L.chat.servicePremiumGiftSentYou(formatted)
            } else {
                text = L.chat.servicePremiumGiftSent(authorName, formatted)
            }
        case .giftCode(_, _, _, _, _, _, _, _, _, _, _):
            if authorId == accountPeerId {
                text = L.chat.serviceGiftLinkSent
            } else {
                text = L.chat.serviceGiftLink
            }
        case .giveawayLaunched:
            text = L.chat.serviceGiveawayStarted(authorName)
        case let .giveawayResults(winners, unclaimed, stars):
            if winners == 0 {
                text = stars ? L.chatService.giveawayResultsNoWinnersStars(Int(unclaimed)) : L.chatService.giveawayResultsNoWinners(Int(unclaimed))
            } else if unclaimed > 0 {
                text = stars ? L.chatService.giveawayResultsStars(Int(winners)) : L.chatService.giveawayResults(Int(winners))
                let winnersString = stars ? L.chatService.giveawayResultsMixedWinnersStars(Int(winners)) : L.chatService.giveawayResultsMixedWinners(Int(winners))
                let unclaimedString = stars ? L.chatService.giveawayResultsMixedUnclaimedStars(Int(unclaimed)) : L.chatService.giveawayResultsMixedUnclaimed(Int(unclaimed))
                text = winnersString + "\n" + unclaimedString
            } else {
                text = stars ? L.chatService.giveawayResultsStars(Int(winners)) : L.chatService.giveawayResults(Int(winners))
            }
        case let .boostsApplied(boosts):
            if message.author?.id == accountPeerId {
                if boosts == 1 {
                    text = L.notification.boostSingleYou
                } else {
                    let boostsString = L.notification.boostTimes(Int(boosts), "\(boosts)")
                    text = L.notification.boostMultipleYou(boostsString)
                }
            } else {
                let peerName = message.author?.compactDisplayTitle ?? ""
                if boosts == 1 {
                    text = L.notification.boostSingle(peerName)
                } else {
                    let boostsString = L.notification.boostTimes(Int(boosts), "\(boosts)")
                    text = L.notification.boostMultiple(peerName, boostsString)
                }
            }
        case let .giftStars(currency, amount, _, _, _, _):
            let formatted = formatCurrencyAmount(amount, currency: currency)
            if authorId == accountPeerId {
                text = L.chat.servicePremiumGiftSentYou(formatted)
            } else {
                text = L.chat.servicePremiumGiftSent(authorName, formatted)
            }
        case let .paymentRefunded(_, currency, totalAmount, _, _):
            let peerName = message.author?.compactDisplayTitle ?? ""
            text = L.chat.serviceRefundedBack(peerName, currency + TINY_SPACE, Int(totalAmount))
        case let .prizeStars(amount, _, _, _, _):
            text = L.chatService.starsPrize(authorName, L.channelBoost.boosterStars(Int(amount)))
        case let .paidMessagesRefunded(_, stars):
            let starsString = L.star.listItemCount(Int(stars))
            if authorId == accountPeerId {
                text = L.notification.paidMessageRefundYou(starsString, authorName)
            } else {
                text = L.notification.paidMessageRefund(authorName, starsString)
            }
        case .paidMessagesPriceEdited(let stars, _):
            let starsString = L.star.listItemCount(Int(stars))
            
            if authorId == accountPeerId {
                text = L.notification.paidMessagePriceChangedYou(starsString)
            } else {
                text = L.notification.paidMessagePriceChanged(authorName, starsString)
            }
        case let .suggestedPostApprovalStatus(status):
            switch status {
            case .approved:
                text = L.chat.serviceSuggestPostStatusApproved
            case .rejected:
                text = L.chat.serviceSuggestPostStatusRejected
            }
        case let .giftTon(currency, amount, cryptoCurrency, cryptoAmount, _):
            let formatted: String
            
            if let cryptoCurrency, let cryptoAmount {
                formatted = formatCurrencyAmount(cryptoAmount, currency: cryptoCurrency).prettyCurrencyNumberUsd + " " + cryptoCurrency
            } else {
                formatted = formatCurrencyAmount(amount, currency: currency)
            }
            
            if authorId == accountPeerId {
                text = L.chat.servicePremiumGiftSentYou(formatted)
            } else {
                text = L.chat.servicePremiumGiftSent(authorName, formatted)
            }
        case let .gramTransfer(amount, _, _, _, _, _):
            let amountText = formatGramsText(amount, maxDecimalPositions: 3)
            if authorId == accountPeerId {
                text = L.chat.serviceGramTransferYou(peer.compactDisplayTitle, amountText)
            } else if message.id.peerId == servicePeerId {
                text = L.chat.serviceGramTransferUnknown(amountText)
            } else {
                text = L.chat.serviceGramTransfer(authorName, amountText)
            }
        case let .walletTonConnectRequest(flags, _, _, _, _, dappName):
            if flags & (1 << 3) != 0 {
                text = dappName.map { L.chat.serviceWalletRequestFromDeclined($0) } ?? L.chat.serviceWalletRequestDeclined
            } else if flags & (1 << 2) != 0 {
                text = dappName.map { L.chat.serviceWalletRequestFromAccepted($0) } ?? L.chat.serviceWalletRequestAccepted
            } else {
                text = dappName.map { L.chat.serviceWalletRequestFrom($0) } ?? L.chat.serviceWalletRequest
            }
        case let .suggestedPostSuccess(amount):
            var isUser = true
            var channelName: String = ""
            if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                channelName = peer.title
                if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                    isUser = false
                }
            }
            let _ = isUser
            
            let amountString: String = amount.fullyFormatted
            text = L.chat.serviceSuggestPostSuccessReceived(channelName, amountString)
        case let .suggestedPostRefund(info):
            var isUser = true
            if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                    isUser = false
                }
            }
            if info.isUserInitiated {
                if isUser {
                    text = L.chat.serviceSuggestPostRefundedUser
                } else {
                    text = L.chat.serviceSuggestPostRefundedOther
                }
            } else {
                text = L.chat.serviceSuggestPostRefundedDeleted
            }
        case .noPaidMessagesTokenUsed:
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            let serviceText = noPaidMessagesTokenUsedText(peerName: peerName, isAuthor: authorId == accountPeerId)
            text = serviceText.text
            if serviceText.peerRange.location != NSNotFound, serviceText.peerRange.length > 0 {
                entities.append(.init(range: serviceText.peerRange.location ..< NSMaxRange(serviceText.peerRange), type: .TextMention(peerId: message.id.peerId)))
            }
        default:
            break
        }
        return (text, entities)
    }
}
