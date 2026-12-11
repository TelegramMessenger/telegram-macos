import Cocoa
import CurrencyFormat
import Localization
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit
import WalletContext

private var onchainGiftContractFeeLabel: String { L.walletUI.integrationContractFee }

private func onchainGiftPlatformFee(_ amount: Int64, basisPoints: Int32, hooks: WalletOnchainGiftHooks) -> (amount: Int64, rate: String) {
    let rate = Int64(min(10_000, max(0, basisPoints)))
    let fee = hooks.platformFee(amount, basisPoints)
    let formatter = NumberFormatter()
    formatter.numberStyle = .percent
    formatter.maximumFractionDigits = 2
    let percentage = formatter.string(from: NSNumber(value: Double(rate) / 10_000)) ?? "\(Double(rate) / 100)%"
    return (fee, " (\(percentage))")
}

@available(macOS 10.15, *)
func presentOnchainGiftConfirmation(
    context: any AccountContextProtocol, window: Window, gift: StarGift.UniqueGift, action: StarGiftOnchainSaleAction,
    prepared: WalletContext.PreparedTransfer, saleAddress: String?, gaslessAvailable: Bool,
    hooks: WalletOnchainGiftHooks, approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    func amountRow(_ label: String, _ amount: Int64, detail: String = "") -> WalletGiftReviewRow {
        let formattedAmount = formatTonAmountText(amount, maxDecimalPositions: nil)
        return .init(
            label: label,
            value: formattedAmount,
            detail: detail,
            gram: true,
            spokenValue: L.tonAmountFormat.gram(formattedAmount) + detail
        )
    }

    let giftName = "\(gift.title) #\(gift.number)"
    let title: String
    let summary: String
    var rows: [WalletGiftReviewRow] = []
    var paymentLabel = L.walletUI.integrationWalletTransfer
    var explanation: String?
    var fixedListingPrice: Int64?
    let showsNetworkFee = prepared.fee > 0 || prepared.gaslessAmount == nil
    let networkFee = showsNetworkFee ? L.walletUI.integrationNetworkFee(L.tonAmountFormat.gram(formatTonAmountText(prepared.fee, maxDecimalPositions: nil))) : nil
    if saleAddress == nil && gaslessAvailable {
        explanation = L.walletUI.integrationWalletMayCoverFee
    }
    switch action {
    case let .list(amount):
        title = saleAddress == nil ? L.walletUI.integrationListOnFragment : L.walletUI.integrationConfirmSale
        summary = L.walletUI.integrationListGiftConfirmation(giftName, hooks.giftDisplayPrice(amount))
        rows.append(amountRow(L.walletUI.integrationListingPrice, amount))
        fixedListingPrice = saleAddress != nil ? amount : nil
    case let .changePrice(amount):
        title = L.walletUI.integrationChangePrice
        summary = L.walletUI.integrationChangePriceConfirmation(giftName, hooks.giftDisplayPrice(amount))
        rows.append(amountRow(L.walletUI.integrationNewListingPrice, amount))
        fixedListingPrice = saleAddress != nil ? amount : nil
    case .cancel:
        let unlistTitle = L.walletUI.integrationUnlistTitle(gift.title, gift.number.formattedWithSeparator)
        let unlistSummary = L.walletUI.integrationUnlistSummary
        rows.append(amountRow(onchainGiftContractFeeLabel, prepared.amount))
        if let gaslessAmount = prepared.gaslessAmount {
            rows.append(amountRow(L.walletUI.integrationGaslessAlternative, gaslessAmount))
        }
        let note = networkFee.map { NSAttributedString.initialize(string: $0, color: theme.colors.grayText, font: .normal(.short)) }
        presentGiftWalletReview(
            context: context, window: window, gift: gift, title: unlistTitle, summary: unlistSummary,
            confirmationTitle: L.gift.unlistConfirmOk, rows: rows, note: note,
            showsCloseButton: true, hooks: hooks, approved: approved, dismissed: dismissed
        )
        return
    case let .buy(amount, recipientId, _, _, _), let .buyStarsListing(amount, recipientId, _, _, _):
        title = saleAddress == nil ? L.walletUI.integrationBuyFromFragment : L.walletUI.integrationBuyOnBlockchain
        if let recipientId, recipientId != context.peerId {
            summary = L.walletUI.integrationBuyGiftForRecipient(giftName)
        } else {
            summary = L.walletUI.integrationBuyGift(giftName)
        }
        rows.append(amountRow(L.walletUI.integrationListingPrice, amount))
        paymentLabel = saleAddress == nil ? L.walletUI.integrationWalletPayment : L.walletUI.integrationContractPayment
        if saleAddress != nil {
            explanation = L.walletUI.integrationContractPaymentIncludesFees
        }
    }
    if let fixedListingPrice {
        let platformFee = onchainGiftPlatformFee(fixedListingPrice, basisPoints: gift.feeBps ?? 200, hooks: hooks)
        rows.append(amountRow(L.wallet.transactionControllerPlatformFee, platformFee.amount, detail: platformFee.rate))
        rows.append(amountRow(L.walletUI.integrationYouReceive, fixedListingPrice - platformFee.amount))
        paymentLabel = onchainGiftContractFeeLabel
        explanation = networkFee
    }
    rows.append(amountRow(paymentLabel, prepared.amount))
    if fixedListingPrice == nil, showsNetworkFee {
        rows.append(amountRow(L.walletUI.integrationEstimatedNetworkFee, prepared.fee))
    }
    if let gaslessAmount = prepared.gaslessAmount {
        rows.append(amountRow(L.walletUI.integrationGaslessAlternative, gaslessAmount))
    }
    let addressLabel = saleAddress == nil ? L.walletUI.integrationRecipient : L.walletUI.integrationSaleContract
    let address = saleAddress ?? prepared.recipient
    rows.append(.init(
        label: addressLabel,
        value: WalletContext.transferAddress(from: address, preserveBounce: true) ?? address,
        isAddress: true
    ))
    let note = explanation.map { NSAttributedString.initialize(string: $0, color: theme.colors.grayText, font: .normal(.short)) }
    presentGiftWalletReview(
        context: context, window: window, gift: gift, title: title, summary: summary,
        confirmationTitle: L.wallet.controllerConfirm, rows: rows, note: note,
        showsCloseButton: true, hooks: hooks, approved: approved, dismissed: dismissed
    )
}

@available(macOS 10.15, *)
func presentGiftOfferWalletReview(
    context: any AccountContextProtocol, window: Window, gift: StarGift.UniqueGift, amount: Int64,
    decision: WalletGiftOfferDecision?, feeBasisPoints: Int32?, transaction: StarGiftOnchainOfferTransaction,
    prepared: WalletContext.PreparedTransfer, hooks: WalletOnchainGiftHooks, approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    let giftName = "\(gift.title) #\(gift.number)"
    func gramPrice(_ value: Int64) -> String {
        L.tonAmountFormat.gram(formatTonAmountText(value, maxDecimalPositions: nil))
    }
    let price = gramPrice(amount)
    let networkFee = L.walletUI.integrationNetworkFee(gramPrice(prepared.fee))
    let title: String
    let summary: String
    let confirm: String
    var rows: [WalletGiftReviewRow] = []

    func row(_ label: String, _ value: String, gram: Bool = false, detail: String? = nil) -> WalletGiftReviewRow {
        .init(
            label: label,
            value: value,
            detail: detail,
            gram: gram,
            spokenValue: gram ? L.tonAmountFormat.gram(value) + (detail ?? "") : nil
        )
    }
    func gramRow(_ label: String, _ amount: Int64, detail: String? = nil) -> WalletGiftReviewRow {
        row(label, formatTonAmountText(amount, maxDecimalPositions: nil), gram: true, detail: detail)
    }
    let platformFee = onchainGiftPlatformFee(amount, basisPoints: feeBasisPoints ?? gift.feeBps ?? 200, hooks: hooks)
    switch decision {
    case .accept:
        title = L.walletUI.integrationConfirmSale
        summary = L.walletUI.integrationSellGiftConfirmation(giftName, price)
        confirm = L.star.nftSellButtonSell
        let fiat = hooks.fiatEstimate(amount, context).map { " (\($0))" }
        rows = [
            gramRow(L.walletUI.integrationPrice, amount, detail: fiat),
            gramRow(L.wallet.transactionControllerPlatformFee, platformFee.amount, detail: platformFee.rate),
            gramRow(L.walletUI.integrationYouReceive, amount - platformFee.amount),
            gramRow(onchainGiftContractFeeLabel, prepared.amount),
        ]
        if let gaslessAmount = prepared.gaslessAmount {
            rows.append(gramRow(L.walletUI.integrationGaslessAlternative, gaslessAmount))
        }
        rows += giftWalletReviewAttributeRows(gift, hooks: hooks)
        rows.append(row(L.gift.uniqueAvailability, L.walletUI.integrationIssuedAvailability(Int(gift.availability.issued), gift.availability.issued.formattedWithSeparator, gift.availability.total.formattedWithSeparator)))
    case .cancel:
        title = L.walletUI.integrationWithdrawOffer
        if let fine = transaction.fine, fine > 0 {
            let fee = gramPrice(fine)
            summary = L.walletUI.integrationEarlyWithdrawalCost(fee, L.walletUI.integrationRefundAfterConfirmation)
            confirm = L.walletUI.integrationWithdrawForFee(fee)
        } else {
            summary = L.walletUI.integrationWithdrawOfferConfirmation(price, giftName)
            confirm = L.fragment.starWithdraw
        }
    case .decline:
        dismissed()
        return
    case nil:
        title = L.starGift.offerConfirmTitle
        summary = L.walletUI.integrationOfferGiftConfirmation(price, giftName)
        confirm = L.walletUI.integrationConfirm
        let ownerReceives = L.walletUI.integrationOwnerReceives
        rows = [
            gramRow(L.walletUI.integrationYourOffer, amount),
            gramRow(L.wallet.transactionControllerPlatformFee, platformFee.amount, detail: platformFee.rate),
            gramRow(ownerReceives, amount - platformFee.amount),
        ]
        if prepared.amount >= amount {
            rows.append(gramRow(onchainGiftContractFeeLabel, prepared.amount - amount))
        }
        rows.append(gramRow(L.walletUI.integrationContractPayment, prepared.amount))
        rows.append(row(L.walletUI.integrationYouReceive, giftName))
        rows.append(row(L.walletUI.integrationOfferExpires, giftOfferDeadline(transaction.expiresAt)))
    }

    let note = NSMutableAttributedString()
    if decision == nil {
        let refund = L.walletUI.integrationOfferRefundNote + "\n"
        note.append(string: refund, color: theme.colors.text, font: .normal(.text))
    } else if decision == .cancel {
        let contractPayment = "\(L.walletUI.integrationContractPayment): \(gramPrice(prepared.amount))\n"
        note.append(string: contractPayment, color: theme.colors.grayText, font: .normal(.short))
    }
    if prepared.fee > 0 || prepared.gaslessAmount == nil {
        note.append(string: networkFee, color: theme.colors.grayText, font: .normal(.short))
    }
    presentGiftWalletReview(
        context: context, window: window, gift: decision == .cancel ? nil : gift, title: title, summary: summary,
        confirmationTitle: confirm, rows: rows, note: note.length > 0 ? note : nil, showsCloseButton: decision == nil || decision == .cancel,
        hooks: hooks, approved: approved, dismissed: dismissed
    )
}

private func giftWalletReviewAttributeRows(_ gift: StarGift.UniqueGift, hooks: WalletOnchainGiftHooks) -> [WalletGiftReviewRow] {
    let order: [StarGift.UniqueGift.Attribute.AttributeType] = [.model, .pattern, .backdrop]
    return order.flatMap { type in
        gift.attributes.filter { $0.attributeType == type }.compactMap { attribute in
            let label: String
            let value: String
            let rarity: StarGift.UniqueGift.Attribute.Rarity
            switch attribute {
            case let .model(name, _, rate, _):
                (label, value, rarity) = (L.gift.uniqueModel, name, rate)
            case let .pattern(name, _, rate):
                (label, value, rarity) = (L.gift.uniqueSymbol, name, rate)
            case let .backdrop(name, _, _, _, _, _, rate):
                (label, value, rarity) = (L.gift.uniqueBackdrop, name, rate)
            default:
                return nil
            }
            return .init(label: label, value: value, badge: hooks.rarityBadge(rarity))
        }
    }
}

@available(macOS 10.15, *)
private func presentGiftWalletReview(
    context: any AccountContextProtocol, window: Window, gift: StarGift.UniqueGift?, title: String, summary: String,
    confirmationTitle: String, rows: [WalletGiftReviewRow], note: NSAttributedString?,
    showsCloseButton: Bool, hooks: WalletOnchainGiftHooks,
    approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    let header = gift.map { gift in
        { (close: (() -> Void)?) -> WalletGiftReviewHeaderRegion in
            hooks.reviewHeader(gift, context, title, close)
        }
    }
    let review = WalletGiftReview(
        title: title, summary: summary, confirmationTitle: confirmationTitle, rows: rows, note: note,
        showsCloseButton: showsCloseButton, header: header
    )
    guard let controller = walletGiftReviewController(context: context, review: review, approved: approved, dismissed: dismissed) else {
        dismissed()
        return
    }
    showModal(with: controller, for: window, animationType: .scaleCenter)
}
