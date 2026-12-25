import CurrencyFormat
import Foundation
import Postbox
import TelegramCore

public enum StarGiftOnchainOfferDecision {
    case accept
    case decline
    case cancel
}

public struct StarGiftOnchainOfferCard {
    public let offer: StarGiftOnchainOffer
    public let messageId: MessageId
    private let replyMessageId: MessageId?

    public var originalMessageId: MessageId? {
        guard !offer.flags.intersection([.accepted, .declined, .expired, .cancelled]).isEmpty,
              let replyMessageId, replyMessageId.peerId == messageId.peerId,
              replyMessageId.namespace == messageId.namespace, replyMessageId.id > 0,
              replyMessageId != messageId else {
            return nil
        }
        return replyMessageId
    }

    public init?(message: Message) {
        let peerId = message.id.peerId
        guard message.id.namespace == Namespaces.Message.Cloud, message.id.id > 0,
              peerId.namespace == Namespaces.Peer.CloudUser, peerId.id._internalGetInt64Value() == 777000,
              message.author?.id == peerId, message.flags.contains(.Incoming), message.forwardInfo == nil else {
            return nil
        }
        guard let offer = message.media.compactMap({ media -> StarGiftOnchainOffer? in
            guard let action = media as? TelegramMediaAction, case let .starGiftOnchainOffer(offer) = action.action else {
                return nil
            }
            return offer
        }).first else {
            return nil
        }
        self.offer = offer
        self.messageId = message.id
        self.replyMessageId = message.attributes.lazy.compactMap { ($0 as? ReplyMessageAttribute)?.messageId }.first
    }

    public func allows(_ decision: StarGiftOnchainOfferDecision, at timestamp: Int32) -> Bool {
        return replyMessageId == nil && starGiftOnchainOfferAllows(decision, flags: offer.flags, expiresAt: offer.expiresAt, timestamp: timestamp)
    }
}

func starGiftOnchainOfferAllows(_ decision: StarGiftOnchainOfferDecision, flags: StarGiftOnchainOffer.Flags, expiresAt: Int32, timestamp: Int32) -> Bool {
    guard expiresAt > timestamp, flags.intersection([.accepted, .declined, .cancelled, .expired, .settled, .cancelling, .accepting]).isEmpty else {
        return false
    }
    return decision == .cancel ? flags.contains(.buyer) : !flags.contains(.buyer)
}

func starGiftOnchainOfferStatus(_ offer: StarGiftOnchainOffer, timestamp: Int32) -> String {
    let flags = offer.flags
    if flags.contains(.accepted) {
        if flags.contains(.buyer) {
            return L.starGift.onchainOfferGiftPurchased
        }
        return L.starGift.onchainOfferOfferAccepted
    }
    if flags.contains(.declined) {
        return flags.contains(.buyer) ? L.chat.serviceOfferRejected : L.starGift.onchainOfferOfferDeclined
    }
    if flags.contains(.cancelled) {
        return L.starGift.onchainOfferOfferWithdrawn
    }
    if flags.contains(.expired) {
        return L.chat.serviceOfferExpired
    }
    if flags.contains(.settled) {
        return L.starGift.onchainOfferAwaitingGiftDelivery
    }
    if flags.contains(.accepting) {
        return L.walletUI.integrationAwaitOnchainConfirmation
    }
    if flags.contains(.cancelling) {
        return L.starGift.onchainOfferCancellationProcessing
    }
    if offer.expiresAt <= timestamp {
        return L.starGift.onchainOfferAwaitingExpiryConfirmation
    }
    let remaining = Int(offer.expiresAt) - Int(timestamp)
    let countdown = String(format: "%02d:%02d:%02d", remaining / 3600, (remaining / 60) % 60, remaining % 60)
    return L.starGift.onchainOfferOfferExpiresIn(countdown)
}

public func starGiftOnchainOfferDetails(_ offer: StarGiftOnchainOffer, timestamp: Int32) -> String {
    var details = [starGiftOnchainOfferStatus(offer, timestamp: timestamp)]
    if !offer.flags.intersection([.cancelled, .declined, .expired]).isEmpty {
        if let refund = offer.buyerRefund {
            details.append(L.starGift.onchainOfferBuyerRefund(walletGramsUnitText(formatTonAmountText(refund, maxDecimalPositions: nil))))
        }
        if let fine = offer.fine {
            details.append(L.starGift.onchainOfferCancellationFee(walletGramsUnitText(formatTonAmountText(fine, maxDecimalPositions: nil))))
        }
    }
    return details.joined(separator: "\n")
}
