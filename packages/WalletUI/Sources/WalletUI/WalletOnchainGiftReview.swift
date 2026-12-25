import Foundation
import CurrencyFormat
import LoomCore
import TelegramContext
import TelegramCore
import LoomUI; import PlatformServices
import WalletContext
import WalletRules
import InputDataUI

@available(macOS 10.15, *)
private func onchainGiftReviewInput(_ gift: StarGift.UniqueGift, prepared: WalletContext.PreparedTransfer, _ fields: [String: Value]) -> Value {
    var record: [String: Value] = [
        "giftTitle": .string(gift.title),
        "giftNumber": .int(Int(gift.number)),
        "fee": .int(Int(prepared.fee)),
        "prepared": .int(Int(prepared.amount)),
        "gasless": prepared.gaslessAmount.map { .int(Int($0)) } ?? .null,
        "decimal": .string(walletDecimalSeparator),
        "grouping": .string(walletGroupingSeparator),
    ]
    record.merge(fields) { $1 }
    return .record(record)
}

@available(macOS 10.15, *)
func presentOnchainGiftConfirmation(
    context: any AccountContextProtocol, window: PlatformWindow, gift: StarGift.UniqueGift, action: StarGiftOnchainSaleAction,
    prepared: WalletContext.PreparedTransfer, saleAddress: String?, gaslessAvailable: Bool,
    hooks: WalletOnchainGiftHooks, approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    var input: [String: Value] = [
        "flow": "onchain", "hasSaleAddress": .bool(saleAddress != nil), "gaslessAvailable": .bool(gaslessAvailable),
        "saleAddress": saleAddress.map { .string($0) } ?? .null,
        "recipient": .string(WalletContext.transferAddress(from: saleAddress ?? prepared.recipient, preserveBounce: true) ?? (saleAddress ?? prepared.recipient)),
        "feeBps": .int(Int(gift.feeBps ?? 200)),
    ]
    func listing(_ amount: Int64) {
        input["listingAmount"] = .int(Int(amount))
        input["platformFee"] = .int(Int(hooks.platformFee(amount, gift.feeBps ?? 200)))
    }
    switch action {
    case let .list(amount):
        input["action"] = "list"
        listing(amount)
    case let .changePrice(amount):
        input["action"] = "changePrice"
        listing(amount)
    case .cancel:
        input["action"] = "cancel"
    case let .buy(amount, recipientId, _, _, _), let .buyStarsListing(amount, recipientId, _, _, _):
        input["action"] = "buy"
        input["forOther"] = .bool(recipientId != nil && recipientId != context.peerId)
        input["listingAmount"] = .int(Int(amount))
    }
    if saleAddress != nil {
        input["saleAddress"] = .string(input["recipient"]?.text ?? "")
    }
    presentGiftWalletReview(
        context: context, window: window, gift: gift, input: onchainGiftReviewInput(gift, prepared: prepared, input),
        hooks: hooks, approved: approved, dismissed: dismissed
    )
}

@available(macOS 10.15, *)
func presentGiftOfferWalletReview(
    context: any AccountContextProtocol, window: PlatformWindow, gift: StarGift.UniqueGift, amount: Int64,
    decision: WalletGiftOfferDecision?, feeBasisPoints: Int32?, transaction: StarGiftOnchainOfferTransaction,
    prepared: WalletContext.PreparedTransfer, hooks: WalletOnchainGiftHooks, approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    let decisionName: String
    switch decision {
    case .accept:
        decisionName = "accept"
    case .cancel:
        decisionName = "cancel"
    case .decline:
        dismissed()
        return
    case nil:
        decisionName = "offer"
    }
    let basisPoints = feeBasisPoints ?? gift.feeBps ?? 200
    let input = onchainGiftReviewInput(gift, prepared: prepared, [
        "flow": "offer", "decision": .string(decisionName), "amount": .int(Int(amount)),
        "fine": transaction.fine.map { .int(Int($0)) } ?? .null,
        "feeBps": .int(Int(basisPoints)),
        "platformFee": .int(Int(hooks.platformFee(amount, basisPoints))),
        "usdRate": .double(context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 0)),
        "attributes": .list(giftWalletReviewAttributes(gift)),
        "issued": .int(Int(gift.availability.issued)),
        "total": .int(Int(gift.availability.total)),
        "expiresAt": .int(Int(transaction.expiresAt)),
    ])
    presentGiftWalletReview(
        context: context, window: window, gift: gift, input: input,
        hooks: hooks, approved: approved, dismissed: dismissed
    )
}

private func giftWalletReviewAttributes(_ gift: StarGift.UniqueGift) -> [Value] {
    return gift.attributes.compactMap { attribute in
        let type: String
        let name: String
        let rarity: StarGift.UniqueGift.Attribute.Rarity
        switch attribute {
        case let .model(value, _, rate, _):
            (type, name, rarity) = ("model", value, rate)
        case let .pattern(value, _, rate):
            (type, name, rarity) = ("pattern", value, rate)
        case let .backdrop(value, _, _, _, _, _, rate):
            (type, name, rarity) = ("backdrop", value, rate)
        default:
            return nil
        }
        return .record(["type": .string(type), "name": .string(name), "rarity": walletGiftRarityValue(rarity)])
    }
}

@available(macOS 10.15, *)
private func presentGiftWalletReview(
    context: any AccountContextProtocol, window: PlatformWindow, gift: StarGift.UniqueGift, input: Value,
    hooks: WalletOnchainGiftHooks,
    approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    let header = WalletGiftReviewHeader { hooks.reviewHeader(gift, context, $0) }
    let completion = WalletUICompletion<Bool> { $0 ? approved() : dismissed() }
    if LoomScreens.present("wallet.giftReview", context: context, state: ["review": input], native: ["header": header, "presentation": walletAlertPresentation], style: .alert, window: window,
                           onResult: { if $0.isTruthy { completion.finish(true) } }, onClose: { completion.finish(false) }) == nil {
        completion.finish(false)
    }
}
