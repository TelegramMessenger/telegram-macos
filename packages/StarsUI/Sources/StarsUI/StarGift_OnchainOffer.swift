import PlatformServices
import Foundation
import InputDataUI
import LoomCore
import CurrencyFormat
import Postbox
import TelegramCore
import TelegramContext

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

public struct StarGiftOnchainOfferFundingForm {
    public let close: () -> Void
    public let reopen: () -> Void
    public let isCurrent: () -> Bool
    public let finishPreparation: () -> Void

    static func present(_ context: any AccountContextProtocol, _ window: PlatformWindow, _ gift: StarGift.UniqueGift, text: String = "", duration: Int32 = 172800) {
        guard let modal = LoomScreens.modal("stars.onchain_offer", context: context, state: [
            "giftTitle": .string(gift.title), "giftNumber": .int(Int(gift.number)),
            "giftMinimum": gift.minOfferNanotons.map { .int(Int($0)) } ?? .null,
            "giftFeeBasisPoints": gift.feeBps.map { .int(Int($0)) } ?? .null,
            "amountText": .string(text), "duration": .int(Int(duration)),
        ]) else { return }
        let screen = modal.screen
        screen.onPublish = { [weak screen, weak window] value in
            guard let screen, let window else { return }
            if value == "deposit" {
                AppActions.perform(.starsDepositForOnchainGiftOffer, context, (context.hostWindow, 0))
                return
            }
            guard let fields = value.asList, fields.count == 3, let amount = fields[0].asInt, amount > 0,
                  let duration = fields[1].asInt.flatMap(Int32.init(exactly:)), let text = fields[2].asString else { return }
            let draft: Value = .list([fields[0], fields[1]])
            var handedOff = false
            let form = StarGiftOnchainOfferFundingForm(
                close: { [weak screen] in
                    guard !handedOff, let screen else { return }
                    handedOff = true
                    if let modal = screen.hostModal?.modal { modal.close(animationType: .noneDelayed(duration: 0)) }
                    else { screen.finish(.null) }
                },
                reopen: { [weak window] in
                    guard handedOff, let window, Platform.current.application.windowState(window).isOrderedIn else { return }
                    handedOff = false
                    present(context, window, gift, text: text, duration: duration)
                },
                isCurrent: { [weak screen] in
                    if handedOff { return true }
                    guard let view = screen?.loomView, view.window != nil else { return false }
                    return view.runtime.value(of: "draft") == draft
                },
                finishPreparation: { [weak screen] in _ = screen?.handle("offerSettled") }
            )
            if AppActions.perform(.starsSendOnchainGiftOffer, context, (window, gift, Int64(amount), duration, form)) == nil {
                form.finishPreparation()
            }
        }
        LoomScreens.present(modal, for: window)
    }
}
