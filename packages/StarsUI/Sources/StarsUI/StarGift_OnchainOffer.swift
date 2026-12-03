import Cocoa
import CurrencyFormat
import Localization
import Postbox
import TelegramCore
import TelegramContext
import UniqueGiftBackground

public enum StarGiftOnchainOfferDecision {
    case accept
    case decline
    case cancel
}

public enum StarGiftOnchainOfferRequestFailure: Equatable {
    case walletSetup
    case message(String)

    public init(code: Int, description: String) {
        if code == 420 {
            self = .message(L.walletUI.integrationTooManyAttempts)
        } else if description.hasPrefix("WALLET_") || description.contains("WALLET_REQUIRED") || description.contains("WALLET_NOT_FOUND") {
            self = .walletSetup
        } else if description.contains("OFFER_ALREADY_ACTIVE") {
            self = .message(L.starGift.onchainOfferErrorAlreadyActive)
        } else if description.contains("OFFER_INTENT_CONFLICT") {
            self = .message(L.starGift.onchainOfferErrorInProgress)
        } else if description.contains("NOT_MINTED") {
            self = .message(L.starGift.onchainOfferErrorNotMinted)
        } else if description.contains("SELF") {
            self = .message(L.walletUI.integrationSelfPurchase)
        } else if description.contains("ON_SALE") || description.contains("SALE_ACTIVE") || description.contains("RESALE") {
            self = .message(L.starGift.onchainOfferErrorOnSale)
        } else if description.contains("NOT_OWNER") || description.contains("OWNER_INVALID") {
            self = .message(L.starGift.onchainOfferErrorNotOwner)
        } else if description.contains("AMOUNT") || description.contains("PRICE") {
            self = .message(L.starGift.onchainOfferErrorPrice)
        } else {
            self = .message(L.walletUI.integrationOfferActionUnavailable)
        }
    }
}

public struct StarGiftOnchainOfferCard {
    public static let artworkSize = OnchainGiftArtwork.size
    public static let artworkStickerSize = OnchainGiftArtwork.stickerSize
    public static let artworkCornerRadius = OnchainGiftArtwork.cornerRadius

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

public func starGiftOnchainPlatformFee(_ grossAmount: Int64, basisPoints: Int32) -> Int64 {
    let rate = Int64(min(10_000, max(0, basisPoints)))
    return grossAmount / 10_000 * rate + grossAmount % 10_000 * rate / 10_000
}

public func starGiftOnchainOfferFiatEstimate(_ amount: Int64, context: any AccountContextProtocol) -> String? {
    let rate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 0)
    guard rate.isFinite, rate > 0, (Double(amount) / 1_000_000_000 * rate).isFinite else { return nil }
    return formatTonFiatValue(amount, rate: rate, currencySymbol: "$", maxDecimalPositions: 0)
}

let starGiftOnchainOfferDurations: [Int32] = [21600, 43200, 86400, 129600, 172800, 259200]

private let starGiftOnchainOfferDefaultMinimum: Int64 = 1_000_000_000
let starGiftOnchainOfferMaximum: Int64 = 1_000_000_000_000_000

func starGiftOnchainOfferMinimum(_ giftMinimum: Int64?) -> Int64 {
    let minimum = max(starGiftOnchainOfferDefaultMinimum, giftMinimum ?? 0)
    guard minimum < starGiftOnchainOfferMaximum else {
        return minimum
    }
    let step: Int64 = 100_000_000
    return (minimum + step - 1) / step * step
}

func starGiftOnchainOfferAmount(_ text: String, minimum: Int64 = starGiftOnchainOfferDefaultMinimum) -> Int64? {
    guard let amount = fragmentGiftPriceNanotons(text), amount >= minimum, amount <= starGiftOnchainOfferMaximum else {
        return nil
    }
    return amount
}

public struct StarGiftOnchainOfferFundingForm {
    public let close: () -> Void
    public let reopen: () -> Void
    public let isCurrent: () -> Bool
    public let finishPreparation: () -> Void
}
