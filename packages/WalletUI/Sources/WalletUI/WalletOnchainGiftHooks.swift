import InputDataUI
import Postbox
import TelegramContext
import TelegramCore

public enum WalletGiftOfferDecision {
    case accept
    case decline
    case cancel
}

public struct WalletGiftOfferCard {
    let offer: StarGiftOnchainOffer
    let messageId: MessageId
    let allows: (WalletGiftOfferDecision, Int32) -> Bool

    public init(offer: StarGiftOnchainOffer, messageId: MessageId, allows: @escaping (WalletGiftOfferDecision, Int32) -> Bool) {
        self.offer = offer
        self.messageId = messageId
        self.allows = allows
    }
}

public struct WalletGiftOfferFundingForm {
    let close: () -> Void
    let reopen: () -> Void
    let isCurrent: () -> Bool
    let finishPreparation: () -> Void

    public init(close: @escaping () -> Void, reopen: @escaping () -> Void, isCurrent: @escaping () -> Bool, finishPreparation: @escaping () -> Void) {
        self.close = close
        self.reopen = reopen
        self.isCurrent = isCurrent
        self.finishPreparation = finishPreparation
    }
}

public struct WalletOnchainGiftHooks {
    let restrictsCollectibleTrading: () -> Bool
    let offerCard: (Message) -> WalletGiftOfferCard?
    let offerRequestErrorMessage: (TonApiRequestError) -> String?
    let withdrawalPasswordError: (WithdrawTonRevenueToWalletError) -> InputPasswordValueError
    let platformFee: (Int64, Int32) -> Int64
    let giftDisplayPrice: (Int64) -> String
    let fiatEstimate: (Int64, any AccountContextProtocol) -> String?
    let rarityBadge: (StarGift.UniqueGift.Attribute.Rarity) -> WalletGiftReviewRow.Badge
    let reviewHeader: (StarGift.UniqueGift, any AccountContextProtocol, String, (() -> Void)?) -> WalletGiftReviewHeaderRegion

    public init(
        restrictsCollectibleTrading: @escaping () -> Bool,
        offerCard: @escaping (Message) -> WalletGiftOfferCard?,
        offerRequestErrorMessage: @escaping (TonApiRequestError) -> String?,
        withdrawalPasswordError: @escaping (WithdrawTonRevenueToWalletError) -> InputPasswordValueError,
        platformFee: @escaping (Int64, Int32) -> Int64,
        giftDisplayPrice: @escaping (Int64) -> String,
        fiatEstimate: @escaping (Int64, any AccountContextProtocol) -> String?,
        rarityBadge: @escaping (StarGift.UniqueGift.Attribute.Rarity) -> WalletGiftReviewRow.Badge,
        reviewHeader: @escaping (StarGift.UniqueGift, any AccountContextProtocol, String, (() -> Void)?) -> WalletGiftReviewHeaderRegion
    ) {
        self.restrictsCollectibleTrading = restrictsCollectibleTrading
        self.offerCard = offerCard
        self.offerRequestErrorMessage = offerRequestErrorMessage
        self.withdrawalPasswordError = withdrawalPasswordError
        self.platformFee = platformFee
        self.giftDisplayPrice = giftDisplayPrice
        self.fiatEstimate = fiatEstimate
        self.rarityBadge = rarityBadge
        self.reviewHeader = reviewHeader
    }
}
