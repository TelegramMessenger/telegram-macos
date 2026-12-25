import Foundation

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

public func starGiftOnchainPlatformFee(_ grossAmount: Int64, basisPoints: Int32) -> Int64 {
    let rate = Int64(min(10_000, max(0, basisPoints)))
    return grossAmount / 10_000 * rate + grossAmount % 10_000 * rate / 10_000
}
