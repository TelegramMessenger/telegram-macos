import Foundation
import TelegramCore
import CurrencyFormat
import TelegramUtils

extension ServiceTextContext {
    private var currencyGiftSender: String {
        authorId == servicePeerId ? L.chat.servicePremiumUnknown : authorName
    }

    func paymentText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case let .paymentSent(currency, totalAmount, _,  _, _):
            text = L.chat.listServicePaymentSent(paymentServiceAmount(totalAmount, currency: currency))
        case let .giftPremium(currency, amount, _, _, _, _, _):
            text = premiumGiftServiceText(amount: premiumGiftServiceAmount(amount, currency: currency),
                                          sender: authorName, sentByAccount: authorId == accountPeerId)
        case .giftCode(_, _, _, _, _, _, _, _, _, _, _):
            if authorId == accountPeerId {
                text = L.chat.serviceGiftLinkSent
            } else {
                text = L.chat.serviceGiftLink
            }
        case let .giveawayLaunched(stars):
            text = stars.map { L.chat.serviceGiveawayStartedStars(authorName, Int($0)) } ?? L.chat.serviceGiveawayStarted(authorName)
        case let .giveawayResults(winners, unclaimed, stars):
            text = giveawayResultsServiceText(winners: winners, unclaimed: unclaimed, stars: stars)
        case let .boostsApplied(boosts):
            text = boostsAppliedServiceText(boosts, sender: message.author?.compactDisplayTitle ?? "",
                                            sentByAccount: message.author?.id == accountPeerId)
        case let .giftStars(currency, amount, _, _, _, _):
            text = premiumGiftServiceText(amount: formatCurrencyAmount(amount, currency: currency),
                                          sender: currencyGiftSender, sentByAccount: authorId == accountPeerId)
        case let .paymentRefunded(_, currency, totalAmount, _, _):
            let peerName = message.author?.compactDisplayTitle ?? ""
            text = L.chat.serviceRefundedBack(peerName, currency + TINY_SPACE, Int(totalAmount))
        case let .prizeStars(amount, _, _, _, _):
            text = L.chatService.starsPrize(authorName, L.channelBoost.boosterStars(Int(amount)))
        case let .paidMessagesRefunded(_, stars):
            text = paidMessagesRefundedServiceText(stars: stars, peerName: peer.compactDisplayTitle, authorName: authorName,
                                                    sentByAccount: authorId == accountPeerId)
        case let .paidMessagesPriceEdited(stars, _):
            text = paidMessagesPriceServiceText(stars: stars, authorName: authorName, sentByAccount: authorId == accountPeerId)
        case let .suggestedPostApprovalStatus(status):
            switch status {
            case .approved:
                text = L.chat.serviceSuggestPostStatusApproved
            case .rejected:
                text = L.chat.serviceSuggestPostStatusRejected
            }
        case let .giftTon(currency, amount, cryptoCurrency, cryptoAmount, _):
            let formatted = tonGiftServiceAmount(amount, currency: currency, cryptoAmount: cryptoAmount, cryptoCurrency: cryptoCurrency)
            text = premiumGiftServiceText(amount: formatted, sender: currencyGiftSender, sentByAccount: authorId == accountPeerId)
        case let .gramTransfer(amount, _, _, _, _, onrampProviderName):
            let amountText = formatGramsText(amount, maxDecimalPositions: 3)
            if authorId == accountPeerId {
                text = L.chat.serviceGramTransferYou(peer.compactDisplayTitle, amountText)
            } else if let onrampProviderName, !onrampProviderName.isEmpty {
                text = L.chat.serviceItemBoughtViaProvider(amountText, onrampProviderName)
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
            text = suggestedPostSuccessServiceText(EngineMessage(message), amount: amount)
        case let .suggestedPostRefund(info):
            text = suggestedPostRefundServiceText(EngineMessage(message), info: info)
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

public func paymentServiceAmount(_ amount: Int64, currency: String) -> String {
    currency == XTR ? "\(XTR)\(amount)" : formatCurrencyAmount(amount, currency: currency)
}

func premiumGiftServiceAmount(_ amount: Int64, currency: String) -> String {
    return currency == XTR ? L.star.listItemCount(Int(amount)) : formatCurrencyAmount(amount, currency: currency)
}

func premiumGiftServiceText(amount: String, sender: String, sentByAccount: Bool) -> String {
    return sentByAccount ? L.chat.servicePremiumGiftSentYou(amount) : L.chat.servicePremiumGiftSent(sender, amount)
}

func tonGiftServiceAmount(_ amount: Int64, currency: String, cryptoAmount: Int64?, cryptoCurrency: String?) -> String {
    if let cryptoAmount, let cryptoCurrency {
        return formatCurrencyAmount(cryptoAmount, currency: cryptoCurrency).prettyCurrencyNumberUsd + " " + cryptoCurrency
    }
    return formatCurrencyAmount(amount, currency: currency)
}

func giveawayResultsServiceText(winners: Int32, unclaimed: Int32, stars: Bool) -> String {
    if winners == 0 {
        return stars ? L.chatService.giveawayResultsNoWinnersStars(Int(unclaimed)) : L.chatService.giveawayResultsNoWinners(Int(unclaimed))
    }
    if unclaimed > 0 {
        let winnersText = stars ? L.chatService.giveawayResultsMixedWinnersStars(Int(winners)) : L.chatService.giveawayResultsMixedWinners(Int(winners))
        let unclaimedText = stars ? L.chatService.giveawayResultsMixedUnclaimedStars(Int(unclaimed)) : L.chatService.giveawayResultsMixedUnclaimed(Int(unclaimed))
        return winnersText + "\n" + unclaimedText
    }
    return stars ? L.chatService.giveawayResultsStars(Int(winners)) : L.chatService.giveawayResults(Int(winners))
}

func boostsAppliedServiceText(_ boosts: Int32, sender: String, sentByAccount: Bool) -> String {
    if boosts == 1 {
        return sentByAccount ? L.notification.boostSingleYou : L.notification.boostSingle(sender)
    }
    let count = L.notification.boostTimes(Int(boosts), "\(boosts)")
    return sentByAccount ? L.notification.boostMultipleYou(count) : L.notification.boostMultiple(sender, count)
}

func paidMessagesRefundedServiceText(stars: Int64, peerName: String, authorName: String, sentByAccount: Bool) -> String {
    let count = L.star.listItemCount(Int(stars))
    return sentByAccount ? L.notification.paidMessageRefundYou(count, peerName) : L.notification.paidMessageRefund(authorName, count)
}

func paidMessagesPriceServiceText(stars: Int64, authorName: String, sentByAccount: Bool) -> String {
    let count = L.star.listItemCount(Int(stars))
    return sentByAccount ? L.notification.paidMessagePriceChangedYou(count) : L.notification.paidMessagePriceChanged(authorName, count)
}

func suggestedPostSuccessServiceText(_ message: EngineMessage, amount: CurrencyAmount) -> String {
    let channelName = (message.peers[message.id.peerId] as? TelegramChannel)?.title ?? ""
    return L.chat.serviceSuggestPostSuccessReceived(channelName, amount.fullyFormatted)
}

func suggestedPostRefundServiceText(_ message: EngineMessage, info: TelegramMediaActionType.SuggestedPostRefund) -> String {
    guard info.isUserInitiated else { return L.chat.serviceSuggestPostRefundedDeleted }
    if let peer = message.peers[message.id.peerId] as? TelegramChannel, peer.isMonoForum,
       let linkedId = peer.linkedMonoforumId, let channel = message.peers[linkedId] as? TelegramChannel,
       channel.hasPermission(.manageDirect) {
        return L.chat.serviceSuggestPostRefundedOther
    }
    return L.chat.serviceSuggestPostRefundedUser
}
