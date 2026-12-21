import Foundation
import Localization

enum L {
    enum account {
        static var viewControllerWalletUnavailable: String { Localization.translate(key: "Account.ViewController.WalletUnavailable", hash: 0x45c123103df6c110) }
    }

    enum birthday {
        static var addYourBirthday: String { Localization.translate(key: "Birthday.AddYourBirthday", hash: 0xf318b871684e3e11) }
        static var separatorToday: String { Localization.translate(key: "Birthday.Separator.Today", hash: 0xcd46374e753bc944) }
        static var separatorTomorrow: String { Localization.translate(key: "Birthday.Separator.Tomorrow", hash: 0xa07675f956fc6850) }
        static var separatorYesterday: String { Localization.translate(key: "Birthday.Separator.Yesterday", hash: 0x90fe657551c452e7) }
    }

    enum chat {
        static var serviceOfferExpired: String { Localization.translate(key: "Chat.Service.Offer.Expired", hash: 0x6d8c58b96f2832da) }
        static var serviceOfferRejected: String { Localization.translate(key: "Chat.Service.Offer.Rejected", hash: 0x11ae05746bbeb64e) }
    }

    enum chatTheme {
        static func uniqueGiftReplaceConfirm(_ p1: String) -> String { Localization.translate(key: "ChatTheme.UniqueGift.Replace.Confirm", hash: 0xb29f1f06951b8ae3, [p1]) }
    }

    enum gift {
        static func sellConfirmText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Gift.Sell.Confirm.Text", hash: 0xd3267d3bc652ed30, [p1, p2]) }
        static var sellConfirmTitle: String { Localization.translate(key: "Gift.Sell.Confirm.Title", hash: 0x8d37a6d6deaed5ce) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
        static func transferUnavailableText(_ p1: String) -> String { Localization.translate(key: "Gift.Transfer.Unavailable.Text", hash: 0x5ee3378ba37fa130, [p1]) }
        static var transferUnavailableTitle: String { Localization.translate(key: "Gift.Transfer.Unavailable.Title", hash: 0x894b62eceec14a5d) }
        static var uniqueBackdrop: String { Localization.translate(key: "Gift.Unique.Backdrop", hash: 0xbe76dfb54d867161) }
        static var uniqueModel: String { Localization.translate(key: "Gift.Unique.Model", hash: 0x5f3c1181504b1f2f) }
        static var uniqueRarityEpic: String { Localization.translate(key: "Gift.Unique.Rarity.Epic", hash: 0xbc3c792b270442b4) }
        static var uniqueRarityLegendary: String { Localization.translate(key: "Gift.Unique.Rarity.Legendary", hash: 0x532114d6dae0c6fb) }
        static var uniqueRarityRare: String { Localization.translate(key: "Gift.Unique.Rarity.Rare", hash: 0x293f34944902c812) }
        static var uniqueRarityUncommon: String { Localization.translate(key: "Gift.Unique.Rarity.Uncommon", hash: 0xff26cbff66734b9e) }
        static var uniqueSymbol: String { Localization.translate(key: "Gift.Unique.Symbol", hash: 0xda0d82a80ae5dad2) }
    }

    enum gifting {
        static var title: String { Localization.translate(key: "Gifting.Title", hash: 0x5e52c40a7aff4cb6) }
    }

    enum giftingController {
        static var giftLocked: String { Localization.translate(key: "GiftingController.GiftLocked", hash: 0xcd3c5a9eb2c9cfc5) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var yes: String { Localization.translate(key: "Modal.Yes", hash: 0xadcb56e3dab8a06a) }
    }

    enum monetization {
        static var withdrawEnterPasswordText: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Text", hash: 0x04eb5ae53eeca11c) }
        static var withdrawEnterPasswordTitle: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Title", hash: 0xc50164f619dee3cc) }
        static var withdrawErrorText: String { Localization.translate(key: "Monetization.Withdraw.Error.Text", hash: 0x9d41ebd7395a37d9) }
    }

    enum premium {
        static var giftContactSelectionBuySelf: String { Localization.translate(key: "Premium.Gift.ContactSelection.BuySelf", hash: 0x600d78560e56c305) }
        static var giftContactSelectionThisIsYou: String { Localization.translate(key: "Premium.Gift.ContactSelection.ThisIsYou", hash: 0x99c3f2cc16d38aaf) }
        static var giftTitle: String { Localization.translate(key: "Premium.Gift.Title", hash: 0x8547bdc056edb93f) }
    }

    enum selectPeers {
        static var titleSelectChat: String { Localization.translate(key: "SelectPeers.Title.SelectChat", hash: 0xb2e7d657397e4a08) }
    }

    enum star {
        static var auctionBidPlaceCustomBid: String { Localization.translate(key: "Star.Auction.Bid.PlaceCustomBid", hash: 0x779a7fd3229de091) }
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static var listScreenAboveWithdrawalLimit: String { Localization.translate(key: "Star.ListScreen.AboveWithdrawalLimit", hash: 0xef01db6432db90b4) }
        static var listScreenAuthorizationExpired: String { Localization.translate(key: "Star.ListScreen.AuthorizationExpired", hash: 0x7f0e234b187fe1bd) }
        static var listScreenBelowWithdrawalMinimum: String { Localization.translate(key: "Star.ListScreen.BelowWithdrawalMinimum", hash: 0xcd1c7e53f16fe738) }
        static var listScreenCheckTransactionHistory: String { Localization.translate(key: "Star.ListScreen.CheckTransactionHistory", hash: 0x20e22adbe7be1a09) }
        static var listScreenDirectWithdrawalUnavailable: String { Localization.translate(key: "Star.ListScreen.DirectWithdrawalUnavailable", hash: 0xa5a1ae89a02b4a38) }
        static var listScreenFragmentWithdrawalAvailable: String { Localization.translate(key: "Star.ListScreen.FragmentWithdrawalAvailable", hash: 0x8080588521d3c19c) }
        static func listScreenPasswordChangedRecently(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.PasswordChangedRecently", hash: 0x537a2042e0d9cf6c, [p1]) }
        static func listScreenSignedInRecently(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.SignedInRecently", hash: 0x7cb59fe6876a7a31, [p1]) }
        static var listScreenTwoStepVerificationRequired: String { Localization.translate(key: "Star.ListScreen.TwoStepVerificationRequired", hash: 0x46a891b94f796594) }
        static var listScreenWalletCreating: String { Localization.translate(key: "Star.ListScreen.WalletCreating", hash: 0x2c68fa390de41654) }
        static var listScreenWithdrawMinimumGrams: String { Localization.translate(key: "Star.ListScreen.WithdrawMinimumGrams", hash: 0x4251e5ffb1079871) }
        static var listScreenWithdrawToGramWallet: String { Localization.translate(key: "Star.ListScreen.WithdrawToGramWallet", hash: 0xc89807386edf283b) }
        static var listScreenWithdrawalConfirmationInfo: String { Localization.translate(key: "Star.ListScreen.WithdrawalConfirmationInfo", hash: 0x424425b7c4f1e5ff) }
        static func listScreenWithdrawalPasswordDescription(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.WithdrawalPasswordDescription", hash: 0x6f732eb074a292cd, [p1]) }
        static var listScreenWithdrawalStatusUnknown: String { Localization.translate(key: "Star.ListScreen.WithdrawalStatusUnknown", hash: 0x1711d43e1a129183) }
        static var listScreenWithdrawalSubmitted: String { Localization.translate(key: "Star.ListScreen.WithdrawalSubmitted", hash: 0x8b8980d4762b2291) }
        static var listSpendTopupUnavailable: String { Localization.translate(key: "Star.List.SpendTopupUnavailable", hash: 0x10cacc1c058ca7da) }
        static func nftGiftBuyConfirm(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Confirm", hash: 0xdea68e70b460890d, [p1, p2, p3]) }
        static func nftGiftBuyConfirmSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Confirm.Self", hash: 0x17bc985d321c3057, [p1, p2]) }
        static func nftGiftBuySuccess(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Success", hash: 0x77ada23bbb7e397a, [p1, p2, p3]) }
        static func nftGiftBuySuccessSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Success.Self", hash: 0x1b71b4a840705f1e, [p1, p2]) }
        static func nftGiftConfirmOk(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Gift.Confirm.Ok", hash: 0x11bc066f1ffd2ae1, [p1]) }
        static var nftGiftConfirmTitle: String { Localization.translate(key: "Star.Nft.Gift.Confirm.Title", hash: 0x140cfc995865c12e) }
        static func nftGiftPriceChangedInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.PriceChanged.Info", hash: 0x5129f8f9708ca9bb, [p1, p2]) }
        static func nftGiftPriceChangedOK(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Gift.PriceChanged.OK", hash: 0xab4e9dff763161ef, [p1]) }
        static var nftGiftPriceChangedTitle: String { Localization.translate(key: "Star.Nft.Gift.PriceChanged.Title", hash: 0x9de4381a891c7fff) }
        static var sellTonTooltip: String { Localization.translate(key: "Star.Sell.Ton.Tooltip", hash: 0x2806a23adabb797c) }
    }

    enum starGift {
        static var actionLockedOpen: String { Localization.translate(key: "StarGift.ActionLockedOpen", hash: 0x04f32dbedef30c34) }
        static var actionLockedText: String { Localization.translate(key: "StarGift.ActionLockedText", hash: 0xc9c4b2ed210ad106) }
        static var actionLockedTitle: String { Localization.translate(key: "StarGift.ActionLockedTitle", hash: 0xe803a0b7c1ee6c64) }
        static var actionLockedURL: String { Localization.translate(key: "StarGift.ActionLocked.URL", hash: 0xb252f9afcbef2d06) }
        static var nftControllerChangePrice: String { Localization.translate(key: "StarGift.Nft.Controller.ChangePrice", hash: 0x5a4568ab4e3b70da) }
        static var nftControllerListOnBlockchain: String { Localization.translate(key: "StarGift.Nft.Controller.ListOnBlockchain", hash: 0x0bc2d636c4cc53ef) }
        static var onchainOfferAwaitingExpiryConfirmation: String { Localization.translate(key: "StarGift.OnchainOffer.AwaitingExpiryConfirmation", hash: 0x6fa2d29112825366) }
        static var onchainOfferAwaitingGiftDelivery: String { Localization.translate(key: "StarGift.OnchainOffer.AwaitingGiftDelivery", hash: 0x2cf351e94e1cad94) }
        static func onchainOfferBuyerRefund(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.BuyerRefund", hash: 0xbae629fd5e8e325a, [p1]) }
        static func onchainOfferCancellationFee(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.CancellationFee", hash: 0xee284321e49520fe, [p1]) }
        static var onchainOfferCancellationProcessing: String { Localization.translate(key: "StarGift.OnchainOffer.CancellationProcessing", hash: 0x8a484a7827118535) }
        static var onchainOfferErrorAlreadyActive: String { Localization.translate(key: "StarGift.OnchainOffer.Error.AlreadyActive", hash: 0xcd311352f1774647) }
        static var onchainOfferErrorInProgress: String { Localization.translate(key: "StarGift.OnchainOffer.Error.InProgress", hash: 0xc8e2aa811416de1b) }
        static var onchainOfferErrorNotMinted: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotMinted", hash: 0x6bebb16fef915dc8) }
        static var onchainOfferErrorNotOwner: String { Localization.translate(key: "StarGift.OnchainOffer.Error.NotOwner", hash: 0x3fbfe5883572d359) }
        static var onchainOfferErrorOnSale: String { Localization.translate(key: "StarGift.OnchainOffer.Error.OnSale", hash: 0xa19b6e88a3a57344) }
        static var onchainOfferErrorPrice: String { Localization.translate(key: "StarGift.OnchainOffer.Error.Price", hash: 0xca6628f51989a226) }
        static var onchainOfferGiftPurchased: String { Localization.translate(key: "StarGift.OnchainOffer.GiftPurchased", hash: 0xb3c220039b3d95f6) }
        static var onchainOfferOfferAccepted: String { Localization.translate(key: "StarGift.OnchainOffer.OfferAccepted", hash: 0xbc9dd8281d55e4cf) }
        static var onchainOfferOfferDeclined: String { Localization.translate(key: "StarGift.OnchainOffer.OfferDeclined", hash: 0xe69454eec7f089c3) }
        static func onchainOfferOfferExpiresIn(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.OfferExpiresIn", hash: 0xe597872ccb8aae34, [p1]) }
        static var onchainOfferOfferWithdrawn: String { Localization.translate(key: "StarGift.OnchainOffer.OfferWithdrawn", hash: 0x713c81fe27c179de) }
        static func removeDescriptionConfirm(_ p1: String) -> String { Localization.translate(key: "StarGift.RemoveDescriptionConfirm", hash: 0x6c2348180014dafe, [p1]) }
        static var removeDescriptionInfo: String { Localization.translate(key: "StarGift.RemoveDescriptionInfo", hash: 0xc2652a1f74220909) }
        static var removeDescriptionTitle: String { Localization.translate(key: "StarGift.RemoveDescriptionTitle", hash: 0xe7e4fa033e231f29) }
        static var valueRowLabel: String { Localization.translate(key: "StarGift.Value.Row.Label", hash: 0xc84f1a573cf67e67) }
    }

    enum stars {
        static var giftTitle: String { Localization.translate(key: "Stars.Gift.Title", hash: 0x7a5727ae1eb7bfce) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum walletUI {
        static var integrationAwaitOnchainConfirmation: String { Localization.translate(key: "WalletUI.Integration.AwaitOnchainConfirmation", hash: 0x1230a1647b2f9f35) }
        static var integrationOfferActionUnavailable: String { Localization.translate(key: "WalletUI.Integration.OfferActionUnavailable", hash: 0xab804f2e2b100aa0) }
        static var integrationSelfPurchase: String { Localization.translate(key: "WalletUI.Integration.SelfPurchase", hash: 0xb126f649af6d7cd9) }
        static var integrationTooManyAttempts: String { Localization.translate(key: "WalletUI.Integration.TooManyAttempts", hash: 0x311a6e020258d214) }
    }
}
