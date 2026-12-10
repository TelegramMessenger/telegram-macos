import Foundation
import Localization

enum L {
    enum account {
        static var viewControllerWalletUnavailable: String { Localization.translate(key: "Account.ViewController.WalletUnavailable", hash: 0x45c123103df6c110) }
    }

    enum accountSettings {
        static var myProfile: String { Localization.translate(key: "AccountSettings.MyProfile", hash: 0x92e690dd1353bd12) }
    }

    enum accountViewController {
        static var title: String { Localization.translate(key: "AccountViewController.Title", hash: 0x001c1f3ea40b537a) }
    }

    enum alert {
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
        static var view: String { Localization.translate(key: "Alert.View", hash: 0xe773290e296b5270) }
        static var yes: String { Localization.translate(key: "Alert.Yes", hash: 0xba3abfa11edadfbc) }
    }

    enum autoDownloadSettings {
        static var delimeter: String { Localization.translate(key: "AutoDownloadSettings.Delimeter", hash: 0xe8d5282202f7c337) }
        static var lastDelimeter: String { Localization.translate(key: "AutoDownloadSettings.LastDelimeter", hash: 0xc67c68f0ce48ba96) }
    }

    enum chat {
        static var serviceOfferReject: String { Localization.translate(key: "Chat.Service.Offer.Reject", hash: 0x6749738786d92804) }
        static var serviceOfferRejectConfirm: String { Localization.translate(key: "Chat.Service.Offer.RejectConfirm", hash: 0x4b94c1ffd2b44515) }
    }

    enum fragment {
        static var starWithdraw: String { Localization.translate(key: "Fragment.Star.Withdraw", hash: 0x2d73808f3b4005a5) }
    }

    enum generic {
        static var errorMoreInfo: String { Localization.translate(key: "Generic.ErrorMoreInfo", hash: 0x2fa2cee7af6718c4) }
    }

    enum gift {
        static var contextTransfer: String { Localization.translate(key: "Gift.Context.Transfer", hash: 0x5061acd14b1a309d) }
        static var displayedNewText: String { Localization.translate(key: "Gift.Displayed.NewText", hash: 0xa58dc1a493a49191) }
        static var hiddenNewText: String { Localization.translate(key: "Gift.Hidden.NewText", hash: 0xd949f97301f64026) }
        static var moveToGiftsSuccess: String { Localization.translate(key: "Gift.MoveToGifts.Success", hash: 0x58d5ec3300f46fbc) }
        static var moveToGiftsText: String { Localization.translate(key: "Gift.MoveToGifts.Text", hash: 0x09bad1cc6accf896) }
        static var moveToGiftsTitle: String { Localization.translate(key: "Gift.MoveToGifts.Title", hash: 0x101f66bd52715a89) }
        static var moveToWalletLocation: String { Localization.translate(key: "Gift.MoveToWallet.Location", hash: 0xc2addb19b7ff1ba4) }
        static var moveToWalletMove: String { Localization.translate(key: "Gift.MoveToWallet.Move", hash: 0x51ccee32c326ece1) }
        static var moveToWalletText: String { Localization.translate(key: "Gift.MoveToWallet.Text", hash: 0x288396a807332ecd) }
        static var moveToWalletTitle: String { Localization.translate(key: "Gift.MoveToWallet.Title", hash: 0x9ed689a1f5381d39) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
        static var transferMoveToGifts: String { Localization.translate(key: "Gift.Transfer.MoveToGifts", hash: 0x4cd76fc32b983cd5) }
        static var uniqueAvailability: String { Localization.translate(key: "Gift.Unique.Availability", hash: 0x6be92bd077604535) }
        static var uniqueBackdrop: String { Localization.translate(key: "Gift.Unique.Backdrop", hash: 0xbe76dfb54d867161) }
        static func uniqueIssued(_ p1: String) -> String { Localization.translate(key: "Gift.Unique.Issued", hash: 0xc399e44388344772, [p1]) }
        static var uniqueModel: String { Localization.translate(key: "Gift.Unique.Model", hash: 0x5f3c1181504b1f2f) }
        static var uniqueRarityEpic: String { Localization.translate(key: "Gift.Unique.Rarity.Epic", hash: 0xbc3c792b270442b4) }
        static var uniqueRarityLegendary: String { Localization.translate(key: "Gift.Unique.Rarity.Legendary", hash: 0x532114d6dae0c6fb) }
        static var uniqueRarityRare: String { Localization.translate(key: "Gift.Unique.Rarity.Rare", hash: 0x293f34944902c812) }
        static var uniqueRarityUncommon: String { Localization.translate(key: "Gift.Unique.Rarity.Uncommon", hash: 0xff26cbff66734b9e) }
        static var uniqueSymbol: String { Localization.translate(key: "Gift.Unique.Symbol", hash: 0xda0d82a80ae5dad2) }
        static var unlistConfirmOk: String { Localization.translate(key: "Gift.Unlist.Confirm.Ok", hash: 0xf738f70779a0e76c) }
        static var viewContextHideFromProfile: String { Localization.translate(key: "Gift.View.Context.HideFromProfile", hash: 0x7bdc545cd65b4429) }
        static var viewContextShowOnProfile: String { Localization.translate(key: "Gift.View.Context.ShowOnProfile", hash: 0xb3379cc6b4c46c7d) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var remove: String { Localization.translate(key: "Modal.Remove", hash: 0x36265c7df589e997) }
        static var share: String { Localization.translate(key: "Modal.Share", hash: 0xf70fa54a581bb2f4) }
    }

    enum passcode {
        static var useTouchId: String { Localization.translate(key: "Passcode.UseTouchId", hash: 0xf531d055587c737a) }
    }

    enum peerInfo {
        static var headItemSendMoney: String { Localization.translate(key: "PeerInfo.HeadItem.SendMoney", hash: 0x4abcb3b098020305) }
    }

    enum peerMedia {
        static var gifts: String { Localization.translate(key: "PeerMedia.Gifts", hash: 0x4bea55e8a15af111) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum star {
        static func nftOnSaleFor(_ p1: String) -> String { Localization.translate(key: "Star.Nft.OnSaleFor", hash: 0x6ce161651eda3c31, [p1]) }
        static var nftSellButtonSell: String { Localization.translate(key: "Star.Nft.Sell.Button.Sell", hash: 0x8e3ee72434cbcc1e) }
    }

    enum starGift {
        static var offerConfirmTitle: String { Localization.translate(key: "StarGift.Offer.ConfirmTitle", hash: 0x163d3eac4ed41e73) }
        static var valueRowLabel: String { Localization.translate(key: "StarGift.Value.Row.Label", hash: 0xc84f1a573cf67e67) }
    }

    enum starList {
        static var ton: String { Localization.translate(key: "StarList.Ton", hash: 0x7af5e32d7d6afda7) }
    }

    enum time {
        static func preciseMediumDateM1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m1", hash: 0x0940a8bf87c676e1, [p1, p2]) }
        static func preciseMediumDateM10(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m10", hash: 0x4da8495bc35f4fa0, [p1, p2]) }
        static func preciseMediumDateM11(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m11", hash: 0xca3587391194f56c, [p1, p2]) }
        static func preciseMediumDateM12(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m12", hash: 0xab0b340353b2bfcf, [p1, p2]) }
        static func preciseMediumDateM2(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m2", hash: 0xc6457e3d557c9ef6, [p1, p2]) }
        static func preciseMediumDateM3(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m3", hash: 0xc4938515f45ec3e8, [p1, p2]) }
        static func preciseMediumDateM4(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m4", hash: 0x4ee69903c9d62911, [p1, p2]) }
        static func preciseMediumDateM5(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m5", hash: 0xe2512abc4227b1f8, [p1, p2]) }
        static func preciseMediumDateM6(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m6", hash: 0x88314fb8541ed611, [p1, p2]) }
        static func preciseMediumDateM7(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m7", hash: 0x43fe3784150a11c7, [p1, p2]) }
        static func preciseMediumDateM8(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m8", hash: 0x7bde1b6e2ccf1503, [p1, p2]) }
        static func preciseMediumDateM9(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Time.PreciseMediumDate_m9", hash: 0x09a66de04ff48aea, [p1, p2]) }
    }

    enum timer {
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
    }

    enum tonAmountFormat {
        static func gram(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Gram", hash: 0x38f3539525e3120d, [p1]) }
        static func grams(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Grams", hash: 0xccf0134a1056b9d6, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonAmount: String { Localization.translate(key: "VoiceOver.Common.Amount", hash: 0x9dee500c204f16fb) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
        static var commonInfo: String { Localization.translate(key: "VoiceOver.Common.Info", hash: 0xa0a7947335b909fa) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonQRCode: String { Localization.translate(key: "VoiceOver.Common.QRCode", hash: 0x5414db2d26ba252c) }
        static var segmentRecoveryPhraseLength: String { Localization.translate(key: "VoiceOver.Segment.RecoveryPhraseLength", hash: 0x88a75fffd513f2a0) }
        static var walletDetails: String { Localization.translate(key: "VoiceOver.Wallet.Details", hash: 0xd63074d607a8ef90) }
        static func walletWord(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Wallet.Word", hash: 0xae979bf4022e0c1d, [p1]) }
    }

    enum wallet {
        static var amountRowItemGram: String { Localization.translate(key: "Wallet.AmountRowItem.Gram", hash: 0xfa57cf4112c11383) }
        static var authorizeControllerDescription: String { Localization.translate(key: "Wallet.AuthorizeController.Description", hash: 0x039cc41c2498eada) }
        static var authorizeControllerEnterPasscode: String { Localization.translate(key: "Wallet.AuthorizeController.EnterPasscode", hash: 0x6c3ebb6f74c92872) }
        static var authorizeControllerPasscode: String { Localization.translate(key: "Wallet.AuthorizeController.Passcode", hash: 0xc9147a4ecefbda74) }
        static func authorizeControllerTooManyAttempts(_ p1: Int) -> String { Localization.translate(key: "Wallet.AuthorizeController.TooManyAttempts_other", pluralHashes: .init(zeroHolder: 0xa0b7e3348ef14383, zero: 0xcb6ad2904b893c13, one: 0x8d860cdff34625c3, two: 0xf199a3520dab64db, few: 0x5e178f360a90767d, many: 0x20528fe6cd4a2d73, other: 0x92788a8b195cc061), [p1]) }
        static var authorizeControllerVerifyFailed: String { Localization.translate(key: "Wallet.AuthorizeController.VerifyFailed", hash: 0x8f4bce970cd869df) }
        static var authorizedOperationBackupDisabledInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupDisabledInfo", hash: 0xafc2d5f96a3de0d0) }
        static var authorizedOperationBackupDisabledTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupDisabledTitle", hash: 0xd7567d7deff0f148) }
        static var authorizedOperationBackupProofExpiredInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupProofExpiredInfo", hash: 0x345c1155ffcd60e2) }
        static var authorizedOperationBackupRotationPendingInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupRotationPendingInfo", hash: 0x9303a36ee1d3505e) }
        static var authorizedOperationBackupUnavailableInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupUnavailableInfo", hash: 0x47f9ecdcd1ee5463) }
        static var authorizedOperationBackupUnavailableTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupUnavailableTitle", hash: 0x675b40e18d46aa3a) }
        static var authorizedOperationBackupVerifyFailedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupVerifyFailedInfo", hash: 0xc90271d8baedf2b4) }
        static var authorizedOperationBackupVerifyFailedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.BackupVerifyFailedTitle", hash: 0x55731560e37d4306) }
        static var authorizedOperationCancel: String { Localization.translate(key: "Wallet.AuthorizedOperation.Cancel", hash: 0xb5c3c0f08ee8287d) }
        static var authorizedOperationCheckNetworkInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.CheckNetworkInfo", hash: 0xdfc4edb4c1bbe95c) }
        static var authorizedOperationCommentTooLongInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.CommentTooLongInfo", hash: 0x947ebc2691a48e9a) }
        static var authorizedOperationCommentTooLongTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.CommentTooLongTitle", hash: 0xede868a71d0b0339) }
        static var authorizedOperationContinue: String { Localization.translate(key: "Wallet.AuthorizedOperation.Continue", hash: 0x1d3b8d836607d2b2) }
        static var authorizedOperationDecryptFailedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.DecryptFailedInfo", hash: 0x9ab06ff5a64d083d) }
        static var authorizedOperationDecryptFailedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.DecryptFailedTitle", hash: 0x8957d78123f14da9) }
        static var authorizedOperationEnableBackupFailedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.EnableBackupFailedTitle", hash: 0xb3179d3c6d4afacf) }
        static var authorizedOperationEncryptFailedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.EncryptFailedInfo", hash: 0x52d5383c64fb4a37) }
        static var authorizedOperationEncryptFailedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.EncryptFailedTitle", hash: 0xbbc7d02518f3f6c2) }
        static var authorizedOperationEncryptRecipientUnavailableInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.EncryptRecipientUnavailableInfo", hash: 0xfff32ce71a994699) }
        static var authorizedOperationEnterCurrentPhrase: String { Localization.translate(key: "Wallet.AuthorizedOperation.EnterCurrentPhrase", hash: 0x07e8362b40b6d2c7) }
        static var authorizedOperationInvalidPassword: String { Localization.translate(key: "Wallet.AuthorizedOperation.InvalidPassword", hash: 0xc697e075a088b6a1) }
        static var authorizedOperationInvalidPhraseInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.InvalidPhraseInfo", hash: 0xe0572614ce9d8178) }
        static var authorizedOperationInvalidPhraseTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.InvalidPhraseTitle", hash: 0x8f3b182e9cf02594) }
        static var authorizedOperationKeyRotationFailedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.KeyRotationFailedInfo", hash: 0xdf36e97e9fde9a19) }
        static var authorizedOperationKeyRotationFailedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.KeyRotationFailedTitle", hash: 0x247ef59e979b31e5) }
        static var authorizedOperationPasswordInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.PasswordInfo", hash: 0x0b6d9a69311b7ca7) }
        static var authorizedOperationPasswordPlaceholder: String { Localization.translate(key: "Wallet.AuthorizedOperation.PasswordPlaceholder", hash: 0xda30314c5b2b7a4d) }
        static var authorizedOperationPasswordTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.PasswordTitle", hash: 0x5745cf30e5dd22c2) }
        static func authorizedOperationPasswordTooNewInfo(_ p1: String) -> String { Localization.translate(key: "Wallet.AuthorizedOperation.PasswordTooNewInfo", hash: 0x0914717f29b9b963, [p1]) }
        static var authorizedOperationPasswordTooNewTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.PasswordTooNewTitle", hash: 0xf64f8e2f0a037d2b) }
        static var authorizedOperationPhraseChangedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.PhraseChangedInfo", hash: 0xb5ac05bbb96cc510) }
        static var authorizedOperationPhraseChangedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.PhraseChangedTitle", hash: 0x6fc7fafc683cc730) }
        static var authorizedOperationProofExpiredInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.ProofExpiredInfo", hash: 0x4dd7e097f1eb70ad) }
        static var authorizedOperationProofExpiredTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.ProofExpiredTitle", hash: 0xb8463d84200ad4ec) }
        static var authorizedOperationProofInvalidInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.ProofInvalidInfo", hash: 0xcf419aa9598496e4) }
        static var authorizedOperationProofInvalidTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.ProofInvalidTitle", hash: 0x3b8e39939d423392) }
        static var authorizedOperationRetry: String { Localization.translate(key: "Wallet.AuthorizedOperation.Retry", hash: 0x5671aa4e2a6f1661) }
        static var authorizedOperationRotationPendingInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.RotationPendingInfo", hash: 0xa79ad3dc04fa4ef2) }
        static var authorizedOperationRotationPendingTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.RotationPendingTitle", hash: 0xc8f5099b3a18f161) }
        static func authorizedOperationSessionTooNewInfo(_ p1: String) -> String { Localization.translate(key: "Wallet.AuthorizedOperation.SessionTooNewInfo", hash: 0xd8c54a538e3bbc1f, [p1]) }
        static var authorizedOperationSessionTooNewTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.SessionTooNewTitle", hash: 0x9ec20506d601cb20) }
        static var authorizedOperationTwoStepRequiredInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.TwoStepRequiredInfo", hash: 0xa836ad266db1d597) }
        static var authorizedOperationTwoStepRequiredTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.TwoStepRequiredTitle", hash: 0x0edad3bc19d82378) }
        static var authorizedOperationWalletChangedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.WalletChangedInfo", hash: 0xd819cda4d7ae2d8e) }
        static var authorizedOperationWalletChangedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.WalletChangedTitle", hash: 0xb8c6a87d23267b06) }
        static var authorizedOperationWalletKeyChangedInfo: String { Localization.translate(key: "Wallet.AuthorizedOperation.WalletKeyChangedInfo", hash: 0x8caa3bab7d8eb699) }
        static var authorizedOperationWalletKeyChangedTitle: String { Localization.translate(key: "Wallet.AuthorizedOperation.WalletKeyChangedTitle", hash: 0x88851fd29a92d9d6) }
        static var biometricsConfirmAccess: String { Localization.translate(key: "Wallet.Biometrics.ConfirmAccess", hash: 0x295f40fdc8a7adbd) }
        static var cardViewGramUnit: String { Localization.translate(key: "Wallet.CardView.GramUnit", hash: 0xd836b740fbfd5f30) }
        static var cardViewGramsUnit: String { Localization.translate(key: "Wallet.CardView.GramsUnit", hash: 0xf1f688436a06cd4c) }
        static var collectablesAddToCard: String { Localization.translate(key: "Wallet.Collectables.AddToCard", hash: 0x5654b4cb0e2b6e94) }
        static var collectablesApplyColor: String { Localization.translate(key: "Wallet.Collectables.ApplyColor", hash: 0x8ba30b1877486160) }
        static var collectablesRemoveColor: String { Localization.translate(key: "Wallet.Collectables.RemoveColor", hash: 0x609ae7fe42161c70) }
        static var collectablesRemoveFromCard: String { Localization.translate(key: "Wallet.Collectables.RemoveFromCard", hash: 0xe468158570ae2964) }
        static var collectibleAlsoShowInMyGifts: String { Localization.translate(key: "Wallet.Collectible.AlsoShowInMyGifts", hash: 0xf359dd56212700fd) }
        static var collectibleDetailsControllerAddress: String { Localization.translate(key: "Wallet.CollectibleDetailsController.Address", hash: 0xe6e367e729c98707) }
        static var collectibleDetailsControllerCollection: String { Localization.translate(key: "Wallet.CollectibleDetailsController.Collection", hash: 0x17b657e170b0a5f8) }
        static var collectibleDetailsControllerContextSell: String { Localization.translate(key: "Wallet.CollectibleDetailsController.ContextSell", hash: 0xde30593d97e9892c) }
        static var collectibleDetailsControllerManageListing: String { Localization.translate(key: "Wallet.CollectibleDetailsController.ManageListing", hash: 0x6755447c001325c9) }
        static var collectibleDetailsControllerOK: String { Localization.translate(key: "Wallet.CollectibleDetailsController.OK", hash: 0x0882f4d8b94e5d79) }
        static var collectibleDetailsControllerOnSale: String { Localization.translate(key: "Wallet.CollectibleDetailsController.OnSale", hash: 0xb12114f263fc7821) }
        static var collectibleDetailsControllerOwner: String { Localization.translate(key: "Wallet.CollectibleDetailsController.Owner", hash: 0x53cd80599d362d07) }
        static var collectibleDetailsControllerReplayGiftAnimation: String { Localization.translate(key: "Wallet.CollectibleDetailsController.ReplayGiftAnimation", hash: 0xec4015e8853e48b2) }
        static var collectibleDetailsControllerSellerAddress: String { Localization.translate(key: "Wallet.CollectibleDetailsController.SellerAddress", hash: 0x1acf9fa0156a7f6a) }
        static var collectibleDetailsControllerStillSyncing: String { Localization.translate(key: "Wallet.CollectibleDetailsController.StillSyncing", hash: 0x2e68165b98f61566) }
        static var collectibleDetailsControllerType: String { Localization.translate(key: "Wallet.CollectibleDetailsController.Type", hash: 0xc3cd318ac9ae4b63) }
        static var collectibleDetailsControllerViewInExplorer: String { Localization.translate(key: "Wallet.CollectibleDetailsController.ViewInExplorer", hash: 0x01ec0ecd652ba4e3) }
        static var collectibleDetailsControllerViewOnFragment: String { Localization.translate(key: "Wallet.CollectibleDetailsController.ViewOnFragment", hash: 0x8fd4abcc534b8305) }
        static var connectedAppsControllerActiveConnections: String { Localization.translate(key: "Wallet.ConnectedAppsController.ActiveConnections", hash: 0x028bccd4b2ba64dc) }
        static var connectedAppsControllerAllAppsDisconnected: String { Localization.translate(key: "Wallet.ConnectedAppsController.AllAppsDisconnected", hash: 0x0c10905a7b84b691) }
        static func connectedAppsControllerAppDisconnected(_ p1: String) -> String { Localization.translate(key: "Wallet.ConnectedAppsController.AppDisconnected", hash: 0xf53a6eb261c2f294, [p1]) }
        static var connectedAppsControllerAppInfoDescription: String { Localization.translate(key: "Wallet.ConnectedAppsController.AppInfoDescription", hash: 0xbf07795dd6e8b906) }
        static var connectedAppsControllerCancel: String { Localization.translate(key: "Wallet.ConnectedAppsController.Cancel", hash: 0xac3e4c3b504fd4c4) }
        static var connectedAppsControllerDisconnect: String { Localization.translate(key: "Wallet.ConnectedAppsController.Disconnect", hash: 0xc1574c150598ead4) }
        static var connectedAppsControllerDisconnectAll: String { Localization.translate(key: "Wallet.ConnectedAppsController.DisconnectAll", hash: 0x7bdab8526c53a5e7) }
        static var connectedAppsControllerDisconnectAllApps: String { Localization.translate(key: "Wallet.ConnectedAppsController.DisconnectAllApps", hash: 0xdcac6367b2fb1432) }
        static var connectedAppsControllerDisconnectAllConfirmInfo: String { Localization.translate(key: "Wallet.ConnectedAppsController.DisconnectAllConfirmInfo", hash: 0xa65fdb998849388a) }
        static var connectedAppsControllerDisconnectAllConfirmTitle: String { Localization.translate(key: "Wallet.ConnectedAppsController.DisconnectAllConfirmTitle", hash: 0x2fa40f3f3cb507f9) }
        static var connectedAppsControllerDisconnectAllFailed: String { Localization.translate(key: "Wallet.ConnectedAppsController.DisconnectAllFailed", hash: 0x67294551c26b6924) }
        static var connectedAppsControllerDisconnectFailed: String { Localization.translate(key: "Wallet.ConnectedAppsController.DisconnectFailed", hash: 0x0bec75d8fa163409) }
        static var connectedAppsControllerFooter: String { Localization.translate(key: "Wallet.ConnectedAppsController.Footer", hash: 0x8f967f8b9124f95d) }
        static var connectedAppsControllerTitle: String { Localization.translate(key: "Wallet.ConnectedAppsController.Title", hash: 0x8ce816267ea0c320) }
        static var controllerAccountProtected: String { Localization.translate(key: "Wallet.Controller.AccountProtected", hash: 0x835a75c483a64ee2) }
        static var controllerAddFunds: String { Localization.translate(key: "Wallet.Controller.AddFunds", hash: 0x24c3f5b61bc92636) }
        static var controllerBlockchainVerified: String { Localization.translate(key: "Wallet.Controller.BlockchainVerified", hash: 0xfbbeff5ff8783fdb) }
        static var controllerBlockchainVerifiedInfo: String { Localization.translate(key: "Wallet.Controller.BlockchainVerifiedInfo", hash: 0x7b0377939315fc59) }
        static var controllerCallContract: String { Localization.translate(key: "Wallet.Controller.CallContract", hash: 0x6a7e050221da0709) }
        static var controllerCancel: String { Localization.translate(key: "Wallet.Controller.Cancel", hash: 0x56327385d6f9e70f) }
        static var controllerCollectibles: String { Localization.translate(key: "Wallet.Controller.Collectibles", hash: 0x6680894a6d4cc7c2) }
        static var controllerConfirm: String { Localization.translate(key: "Wallet.Controller.Confirm", hash: 0xad704b02eafd3712) }
        static var controllerConfirmAction: String { Localization.translate(key: "Wallet.Controller.ConfirmAction", hash: 0x48673176697bf21b) }
        static var controllerConnectFailed: String { Localization.translate(key: "Wallet.Controller.ConnectFailed", hash: 0x04cfc5ac299c8c3f) }
        static func controllerConnectTo(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.ConnectTo", hash: 0x33ef941a2cfa1f89, [p1]) }
        static var controllerConnectedApps: String { Localization.translate(key: "Wallet.Controller.ConnectedApps", hash: 0xdfa768c5ecf05677) }
        static func controllerConnectedTo(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.ConnectedTo", hash: 0x6478fae13ae7bfee, [p1]) }
        static var controllerConnectionSuccessful: String { Localization.translate(key: "Wallet.Controller.ConnectionSuccessful", hash: 0x64064da25d848944) }
        static var controllerCurrency: String { Localization.translate(key: "Wallet.Controller.Currency", hash: 0xe43c2b9f94acf841) }
        static var controllerDeployContract: String { Localization.translate(key: "Wallet.Controller.DeployContract", hash: 0x5e9abe48664ed3f6) }
        static var controllerDeposit: String { Localization.translate(key: "Wallet.Controller.Deposit", hash: 0x3a52efda5c8e2c96) }
        static var controllerEarningsBannerPrefix: String { Localization.translate(key: "Wallet.Controller.EarningsBannerPrefix", hash: 0xfa0662217dc95924) }
        static var controllerEarningsBannerSuffix: String { Localization.translate(key: "Wallet.Controller.EarningsBannerSuffix", hash: 0x7c0cd1ce040d34dd) }
        static var controllerErrorDataMismatch: String { Localization.translate(key: "Wallet.Controller.ErrorDataMismatch", hash: 0xa136035704b5ec60) }
        static var controllerErrorDataUnreadable: String { Localization.translate(key: "Wallet.Controller.ErrorDataUnreadable", hash: 0xffa828bd55c0e17b) }
        static var controllerErrorStorageUnavailable: String { Localization.translate(key: "Wallet.Controller.ErrorStorageUnavailable", hash: 0x27d447fcf24c9ba2) }
        static var controllerExcess: String { Localization.translate(key: "Wallet.Controller.Excess", hash: 0xf27f2c1a5ed05c58) }
        static var controllerFailed: String { Localization.translate(key: "Wallet.Controller.Failed", hash: 0xcc82fb993cf75362) }
        static func controllerFailedSuffix(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.FailedSuffix", hash: 0xbe2f4b87d87e761d, [p1]) }
        static var controllerHowItWorks: String { Localization.translate(key: "Wallet.Controller.HowItWorks", hash: 0x61dc1bbbbd575d24) }
        static var controllerInstantTransfers: String { Localization.translate(key: "Wallet.Controller.InstantTransfers", hash: 0x5459b209e5ff3f2d) }
        static var controllerInstantTransfersInfo: String { Localization.translate(key: "Wallet.Controller.InstantTransfersInfo", hash: 0x29064499e6318b22) }
        static var controllerKeysAndBackup: String { Localization.translate(key: "Wallet.Controller.KeysAndBackup", hash: 0x984831b942537525) }
        static var controllerMoney: String { Localization.translate(key: "Wallet.Controller.Money", hash: 0x188a12a2225c405c) }
        static func controllerNoFundsWithoutPermission(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.NoFundsWithoutPermission", hash: 0x61cbc37a0fec7ddf, [p1]) }
        static var controllerPasscodeAndTouchId: String { Localization.translate(key: "Wallet.Controller.PasscodeAndTouchId", hash: 0xfdab5ef8ccfdc696) }
        static var controllerPasswordSet: String { Localization.translate(key: "Wallet.Controller.PasswordSet", hash: 0xee26cad702bf4be3) }
        static func controllerPermissionProof(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.PermissionProof", hash: 0x8c59c8a9298fda6b, [p1]) }
        static var controllerPermissionViewWallet: String { Localization.translate(key: "Wallet.Controller.PermissionViewWallet", hash: 0x0c8839f161c3157b) }
        static var controllerPreviewHeader: String { Localization.translate(key: "Wallet.Controller.PreviewHeader", hash: 0x1639341ea902ff10) }
        static var controllerPreviousWalletsBannerPrefix: String { Localization.translate(key: "Wallet.Controller.PreviousWalletsBannerPrefix", hash: 0x993952672c6f4c31) }
        static var controllerPreviousWalletsBannerSuffix: String { Localization.translate(key: "Wallet.Controller.PreviousWalletsBannerSuffix", hash: 0xe51e7d1a934e6f85) }
        static var controllerProceed: String { Localization.translate(key: "Wallet.Controller.Proceed", hash: 0x5a571eaa74ace20f) }
        static var controllerProtectAccount: String { Localization.translate(key: "Wallet.Controller.ProtectAccount", hash: 0xb629b859b2a82b67) }
        static var controllerRequestFailed: String { Localization.translate(key: "Wallet.Controller.RequestFailed", hash: 0xb978f629fb795462) }
        static var controllerSaveCardFailed: String { Localization.translate(key: "Wallet.Controller.SaveCardFailed", hash: 0x4c16c695bd2990b2) }
        static var controllerSecretPhraseRequired: String { Localization.translate(key: "Wallet.Controller.SecretPhraseRequired", hash: 0x5204f0eb7c755802) }
        static var controllerSecretPhraseRequiredToSend: String { Localization.translate(key: "Wallet.Controller.SecretPhraseRequiredToSend", hash: 0x419f566aae4550c7) }
        static var controllerSend: String { Localization.translate(key: "Wallet.Controller.Send", hash: 0x58dea0e77f0d1bfd) }
        static var controllerSettingUp: String { Localization.translate(key: "Wallet.Controller.SettingUp", hash: 0x6b276f02a36baec2) }
        static var controllerSignData: String { Localization.translate(key: "Wallet.Controller.SignData", hash: 0x698631d6d491cbd5) }
        static var controllerSigningData: String { Localization.translate(key: "Wallet.Controller.SigningData", hash: 0x512a12a2c5a3d04f) }
        static func controllerSmallTransactionsHidden(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.SmallTransactionsHidden", hash: 0xb1f9ff16d4f1c6b8, [p1]) }
        static var controllerStickerBackgroundNotAllowedError: String { Localization.translate(key: "Wallet.Controller.StickerBackgroundNotAllowedError", hash: 0xb4ee1279aa5df348) }
        static var controllerStickerGridFooter: String { Localization.translate(key: "Wallet.Controller.StickerGridFooter", hash: 0x538c1edab2ee45f7) }
        static var controllerStickerInvalidError: String { Localization.translate(key: "Wallet.Controller.StickerInvalidError", hash: 0xd0dbd717ff5a3071) }
        static var controllerStickerProfileError: String { Localization.translate(key: "Wallet.Controller.StickerProfileError", hash: 0x8046edd9ed0755d5) }
        static var controllerStickerSaveErrorTitle: String { Localization.translate(key: "Wallet.Controller.StickerSaveErrorTitle", hash: 0x82c4451551a7f67f) }
        static var controllerStillSyncing: String { Localization.translate(key: "Wallet.Controller.StillSyncing", hash: 0x9c6a024438c1de1a) }
        static func controllerTermsAgreement(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.TermsAgreement", hash: 0x215aa95283bc71be, [p1]) }
        static func controllerToAddress(_ p1: String) -> String { Localization.translate(key: "Wallet.Controller.ToAddress", hash: 0x9fddba01d049c0e4, [p1]) }
        static var controllerTransactions: String { Localization.translate(key: "Wallet.Controller.Transactions", hash: 0xb79581b3b8c924d4) }
        static var controllerTransfer: String { Localization.translate(key: "Wallet.Controller.Transfer", hash: 0xac4020b60ed6e47d) }
        static var controllerTransferHeader: String { Localization.translate(key: "Wallet.Controller.TransferHeader", hash: 0x147bd47b0532cc79) }
        static var controllerTransfersHeader: String { Localization.translate(key: "Wallet.Controller.TransfersHeader", hash: 0x688efff51bdd7b56) }
        static var controllerUnknownOperation: String { Localization.translate(key: "Wallet.Controller.UnknownOperation", hash: 0x1a6ab793df079278) }
        static var controllerWalletImported: String { Localization.translate(key: "Wallet.Controller.WalletImported", hash: 0xeea5fc451d796c1d) }
        static var controllerWalletImportedInfo: String { Localization.translate(key: "Wallet.Controller.WalletImportedInfo", hash: 0xcf695630daf1bcae) }
        static var controllerWaltFundsBanner: String { Localization.translate(key: "Wallet.Controller.WaltFundsBanner", hash: 0xa6ffc6556fbb4bfa) }
        static var controllerWithdrawal: String { Localization.translate(key: "Wallet.Controller.Withdrawal", hash: 0x579b953adeed2def) }
        static var controllerZeroFees: String { Localization.translate(key: "Wallet.Controller.ZeroFees", hash: 0x666fd43871518829) }
        static func controllerZeroFeesInfo(_ p1: Int) -> String { Localization.translate(key: "Wallet.Controller.ZeroFeesInfo_other", pluralHashes: .init(zeroHolder: 0x2c008717e60432e5, zero: 0x87ab9550aab94dee, one: 0xe995197be8260ec9, two: 0x0308abf15640baf8, few: 0xf4ff11dfae181098, many: 0x8417481f2a2af87c, other: 0xe1f176a9ab9f2357), [p1]) }
        static var flowAuthorizationCancel: String { Localization.translate(key: "Wallet.FlowAuthorization.Cancel", hash: 0xd535beefd1252a32) }
        static var flowAuthorizationCheckConnection: String { Localization.translate(key: "Wallet.FlowAuthorization.CheckConnection", hash: 0x20f0f389a73a6efc) }
        static var flowAuthorizationConfirmAccessReason: String { Localization.translate(key: "Wallet.FlowAuthorization.ConfirmAccessReason", hash: 0x124030222bc35ad6) }
        static var flowAuthorizationRestoreFailedTitle: String { Localization.translate(key: "Wallet.FlowAuthorization.RestoreFailedTitle", hash: 0x27f3e3674e7d3bf2) }
        static var flowAuthorizationRestoreReason: String { Localization.translate(key: "Wallet.FlowAuthorization.RestoreReason", hash: 0xf0b0921f68fb3c9a) }
        static var flowAuthorizationRetry: String { Localization.translate(key: "Wallet.FlowAuthorization.Retry", hash: 0x2d73b650a2d5f5ea) }
        static var formatAddressCopied: String { Localization.translate(key: "Wallet.Format.AddressCopied", hash: 0x2a8ac085effefdab) }
        static var gramTooltipDigitalCurrency: String { Localization.translate(key: "Wallet.GramTooltip.DigitalCurrency", hash: 0xee72218b2f84931d) }
        static var importControllerBackupDisabledInfo: String { Localization.translate(key: "Wallet.ImportController.BackupDisabledInfo", hash: 0xa17d06d878391c47) }
        static var importControllerContinue: String { Localization.translate(key: "Wallet.ImportController.Continue", hash: 0x9349511b0e83e4e0) }
        static var importControllerEnableBackup: String { Localization.translate(key: "Wallet.ImportController.EnableBackup", hash: 0xf72013a40101e894) }
        static var importControllerEnableBackupInfo: String { Localization.translate(key: "Wallet.ImportController.EnableBackupInfo", hash: 0xe95d8998a89baece) }
        static var importControllerImport: String { Localization.translate(key: "Wallet.ImportController.Import", hash: 0x13237bc1e3f5bd7e) }
        static var importControllerImportFailedInfo: String { Localization.translate(key: "Wallet.ImportController.ImportFailedInfo", hash: 0xe0b880ac606e1744) }
        static var importControllerImportFailedTitle: String { Localization.translate(key: "Wallet.ImportController.ImportFailedTitle", hash: 0x48db7cb8c69876b9) }
        static var importControllerImportWalletInfo: String { Localization.translate(key: "Wallet.ImportController.ImportWalletInfo", hash: 0xf1f63f3e33c4bd0f) }
        static var importControllerImportWalletTitle: String { Localization.translate(key: "Wallet.ImportController.ImportWalletTitle", hash: 0xfa9743f7e8a89b7f) }
        static var importControllerInvalidPhraseInfo: String { Localization.translate(key: "Wallet.ImportController.InvalidPhraseInfo", hash: 0xfde28da42eec6e56) }
        static var importControllerInvalidPhraseTitle: String { Localization.translate(key: "Wallet.ImportController.InvalidPhraseTitle", hash: 0x2f26ade04a0dfe77) }
        static var importControllerInvalidWord: String { Localization.translate(key: "Wallet.ImportController.InvalidWord", hash: 0x4db2dfe204b3066f) }
        static func importControllerInvalidWordCount(_ p1: Int) -> String { Localization.translate(key: "Wallet.ImportController.InvalidWordCount_other", pluralHashes: .init(zeroHolder: 0xf8cee4fc76313f48, zero: 0x9d517806ed0ae44d, one: 0x9e395982176a4a27, two: 0x7e03f224be048ecf, few: 0x2762cc0d0f8b45e1, many: 0x74d5f1badffb2a71, other: 0x641ad090a4425ab9), [p1]) }
        static func importControllerInvalidWordCountCurrent(_ p1: Int) -> String { Localization.translate(key: "Wallet.ImportController.InvalidWordCountCurrent_other", pluralHashes: .init(zeroHolder: 0x30756c9d66105bfd, zero: 0x06e6eaa4635a46b4, one: 0x24f5649d18102b8b, two: 0xa6ea3fb74d8bb441, few: 0xaeed884f415be37c, many: 0xfd4f2ee4a55e8935, other: 0xd68427c1caf6176b), [p1]) }
        static var importControllerOk: String { Localization.translate(key: "Wallet.ImportController.Ok", hash: 0x3586218cfb306201) }
        static var importControllerPaste: String { Localization.translate(key: "Wallet.ImportController.Paste", hash: 0x1119cbef1720692b) }
        static var importControllerPhraseChangedInfo: String { Localization.translate(key: "Wallet.ImportController.PhraseChangedInfo", hash: 0x88b3d9f912ff399d) }
        static var importControllerPhraseChangedTitle: String { Localization.translate(key: "Wallet.ImportController.PhraseChangedTitle", hash: 0xb13bef52916c7e90) }
        static var importControllerProceed: String { Localization.translate(key: "Wallet.ImportController.Proceed", hash: 0x0c401f5d64b4135c) }
        static var importControllerRestoreFailedTitle: String { Localization.translate(key: "Wallet.ImportController.RestoreFailedTitle", hash: 0x088485e38a0e6f4d) }
        static var importControllerSaveFailedInfo: String { Localization.translate(key: "Wallet.ImportController.SaveFailedInfo", hash: 0x6458bd6ec282d413) }
        static var importControllerSaveFailedTitle: String { Localization.translate(key: "Wallet.ImportController.SaveFailedTitle", hash: 0x37f282aa989fe3f8) }
        static var importControllerSecretPhraseInfo: String { Localization.translate(key: "Wallet.ImportController.SecretPhraseInfo", hash: 0x51238e44a5f99ac3) }
        static var importControllerSecretPhraseTitle: String { Localization.translate(key: "Wallet.ImportController.SecretPhraseTitle", hash: 0x3e75e8e32b318f9b) }
        static func importControllerSuggestion(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Wallet.ImportController.Suggestion", hash: 0x7276c2acca8bc5d9, [p1, p2]) }
        static var importControllerTestTimeInfo: String { Localization.translate(key: "Wallet.ImportController.TestTimeInfo", hash: 0x8e5aae1e63b40b87) }
        static var importControllerTestTimeInfoPrefix: String { Localization.translate(key: "Wallet.ImportController.TestTimeInfoPrefix", hash: 0xf2cdbc695efa642a) }
        static var importControllerTestTimeInfoSuffix: String { Localization.translate(key: "Wallet.ImportController.TestTimeInfoSuffix", hash: 0xcc41bed0a5cfd1a4) }
        static var importControllerTestTimeTitle: String { Localization.translate(key: "Wallet.ImportController.TestTimeTitle", hash: 0x636bfbaa6062ae39) }
        static var importControllerTestTimeWordsAnd: String { Localization.translate(key: "Wallet.ImportController.TestTimeWordsAnd", hash: 0x07c1629b2f83f158) }
        static var importControllerTestTimeWordsSeparator: String { Localization.translate(key: "Wallet.ImportController.TestTimeWordsSeparator", hash: 0x22a187f5842fc94c) }
        static var importControllerTitle: String { Localization.translate(key: "Wallet.ImportController.Title", hash: 0x28bf4deb7ebda4c1) }
        static var importControllerTwelveWords: String { Localization.translate(key: "Wallet.ImportController.TwelveWords", hash: 0x8b1a18a3fb95fb6e) }
        static var importControllerTwentyFourWords: String { Localization.translate(key: "Wallet.ImportController.TwentyFourWords", hash: 0x28435d52e1682be2) }
        static var importControllerWhy: String { Localization.translate(key: "Wallet.ImportController.Why", hash: 0x1db2b85b2e31bb01) }
        static var importControllerWrongPhraseInfo: String { Localization.translate(key: "Wallet.ImportController.WrongPhraseInfo", hash: 0x8e958d15e6a05c98) }
        static var importControllerWrongPhraseTitle: String { Localization.translate(key: "Wallet.ImportController.WrongPhraseTitle", hash: 0xa76af5ec68f67224) }
        static var infoControllerBlockchainVerified: String { Localization.translate(key: "Wallet.InfoController.BlockchainVerified", hash: 0x0efe40072db14254) }
        static var infoControllerBlockchainVerifiedInfo: String { Localization.translate(key: "Wallet.InfoController.BlockchainVerifiedInfo", hash: 0xdec3adc1f81b9168) }
        static var infoControllerCanSteal: String { Localization.translate(key: "Wallet.InfoController.CanSteal", hash: 0x26cb4bfc4a10070b) }
        static var infoControllerCheap: String { Localization.translate(key: "Wallet.InfoController.Cheap", hash: 0x7ec72ec54e6db077) }
        static var infoControllerCheapInfo: String { Localization.translate(key: "Wallet.InfoController.CheapInfo", hash: 0x7ef6ffc5e99ce14f) }
        static var infoControllerFast: String { Localization.translate(key: "Wallet.InfoController.Fast", hash: 0x5dbd5c5925641d03) }
        static var infoControllerFastInfo: String { Localization.translate(key: "Wallet.InfoController.FastInfo", hash: 0xde5173cb959adc2f) }
        static var infoControllerFirstGrams: String { Localization.translate(key: "Wallet.InfoController.FirstGrams", hash: 0xc29786db79de8957) }
        static var infoControllerFirstGramsInfo: String { Localization.translate(key: "Wallet.InfoController.FirstGramsInfo", hash: 0x231882299435245b) }
        static func infoControllerFirstGramsRateInfo(_ p1: String) -> String { Localization.translate(key: "Wallet.InfoController.FirstGramsRateInfo", hash: 0xdaf65abf3809fbbe, [p1]) }
        static var infoControllerGotIt: String { Localization.translate(key: "Wallet.InfoController.GotIt", hash: 0x7865589db841bb00) }
        static var infoControllerGram: String { Localization.translate(key: "Wallet.InfoController.Gram", hash: 0xbb8075c7b2e55aae) }
        static var infoControllerGramInfo: String { Localization.translate(key: "Wallet.InfoController.GramInfo", hash: 0x9a691f2549951fff) }
        static func infoControllerGramRateInfo(_ p1: String) -> String { Localization.translate(key: "Wallet.InfoController.GramRateInfo", hash: 0x694b59ffcd2582ed, [p1]) }
        static var infoControllerHowItWorks: String { Localization.translate(key: "Wallet.InfoController.HowItWorks", hash: 0x12f539c89fa4ad92) }
        static var infoControllerHowItWorksInfo: String { Localization.translate(key: "Wallet.InfoController.HowItWorksInfo", hash: 0xc270ca9018e58b14) }
        static var infoControllerInstantTransfers: String { Localization.translate(key: "Wallet.InfoController.InstantTransfers", hash: 0x55c5da92eebe8273) }
        static var infoControllerInstantTransfersInfo: String { Localization.translate(key: "Wallet.InfoController.InstantTransfersInfo", hash: 0xbed84d342d4bf1b1) }
        static var infoControllerNeverShare: String { Localization.translate(key: "Wallet.InfoController.NeverShare", hash: 0xc90510bdb756c5aa) }
        static var infoControllerSecretPhrase: String { Localization.translate(key: "Wallet.InfoController.SecretPhrase", hash: 0x0ce81a06e855de10) }
        static var infoControllerSecretPhraseInfo: String { Localization.translate(key: "Wallet.InfoController.SecretPhraseInfo", hash: 0x6159c94adcf3f0d6) }
        static var infoControllerSend: String { Localization.translate(key: "Wallet.InfoController.Send", hash: 0xdfa4a265de68b3d0) }
        static var infoControllerSendInfo: String { Localization.translate(key: "Wallet.InfoController.SendInfo", hash: 0x4978b192511250f2) }
        static var infoControllerShowSecretPhrase: String { Localization.translate(key: "Wallet.InfoController.ShowSecretPhrase", hash: 0x0155824170672445) }
        static var infoControllerStore: String { Localization.translate(key: "Wallet.InfoController.Store", hash: 0xee9801ca679187f6) }
        static var infoControllerStoreInfo: String { Localization.translate(key: "Wallet.InfoController.StoreInfo", hash: 0xcea43674014be96a) }
        static var infoControllerSupportNeverAsks: String { Localization.translate(key: "Wallet.InfoController.SupportNeverAsks", hash: 0x9c739ea19d6d236b) }
        static var infoControllerTrade: String { Localization.translate(key: "Wallet.InfoController.Trade", hash: 0x4def15f1781d04c4) }
        static var infoControllerTradeInfo: String { Localization.translate(key: "Wallet.InfoController.TradeInfo", hash: 0x5add2bb0dc3cf5f4) }
        static var infoControllerUseful: String { Localization.translate(key: "Wallet.InfoController.Useful", hash: 0x8c81e47b14c8928b) }
        static var infoControllerUsefulInfo: String { Localization.translate(key: "Wallet.InfoController.UsefulInfo", hash: 0x540ab98055f876f9) }
        static var infoControllerZeroFees: String { Localization.translate(key: "Wallet.InfoController.ZeroFees", hash: 0x86b2895fd6b30938) }
        static func infoControllerZeroFeesInfo(_ p1: Int) -> String { Localization.translate(key: "Wallet.InfoController.ZeroFeesInfo_other", pluralHashes: .init(zeroHolder: 0x40c6633768d92512, zero: 0x79332db47138655b, one: 0x60386fdf77fc2196, two: 0x6611864b2c2308f3, few: 0x479b39184733971e, many: 0x91e15912d13d9cab, other: 0xcd8a1e8c6f6cedfa), [p1]) }
        static var linkedRecipientRowItemGramWallet: String { Localization.translate(key: "Wallet.LinkedRecipientRowItem.GramWallet", hash: 0x13f9f67aa83967fb) }
        static func linkedRecipientRowItemLinkedTo(_ p1: String) -> String { Localization.translate(key: "Wallet.LinkedRecipientRowItem.LinkedTo", hash: 0xa10b5e9e40e9ba21, [p1]) }
        static var linkedRecipientRowItemNotLinked: String { Localization.translate(key: "Wallet.LinkedRecipientRowItem.NotLinked", hash: 0x9519c5744d7743ec) }
        static func linkedRecipientRowItemPeerWallet(_ p1: String) -> String { Localization.translate(key: "Wallet.LinkedRecipientRowItem.PeerWallet", hash: 0xba06a3f2090e4fdc, [p1]) }
        static var linkedRecipientRowItemUnlinkedWallet: String { Localization.translate(key: "Wallet.LinkedRecipientRowItem.UnlinkedWallet", hash: 0x9451c15f7915fd10) }
        static var loadMoreRowItemShowMore: String { Localization.translate(key: "Wallet.LoadMoreRowItem.ShowMore", hash: 0xec667617b411ecd2) }
        static func logoutWarningBackupsWillBeDeleted(_ p1: String) -> String { Localization.translate(key: "Wallet.LogoutWarning.BackupsWillBeDeleted", hash: 0x56d93176f8129cb2, [p1]) }
        static var peerBalanceControllerHowDoesItWork: String { Localization.translate(key: "Wallet.PeerBalanceController.HowDoesItWork", hash: 0x5eb8bd4b3099df48) }
        static func peerBalanceControllerPeerBalanceNotice(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Wallet.PeerBalanceController.PeerBalanceNotice", hash: 0xa33e953f3d5cd3ee, [p1, p2]) }
        static var peerBalanceControllerPublicBalanceNotice: String { Localization.translate(key: "Wallet.PeerBalanceController.PublicBalanceNotice", hash: 0xe5ac823f629aadc3) }
        static var receiveControllerAddressCopied: String { Localization.translate(key: "Wallet.ReceiveController.AddressCopied", hash: 0xda294b8cfabfbc5a) }
        static var receiveControllerBuy: String { Localization.translate(key: "Wallet.ReceiveController.Buy", hash: 0x26b7d99e40dc3168) }
        static var receiveControllerCaption: String { Localization.translate(key: "Wallet.ReceiveController.Caption", hash: 0xf65de87e2bf9e578) }
        static var receiveControllerCopyAddress: String { Localization.translate(key: "Wallet.ReceiveController.CopyAddress", hash: 0xc690e398aa18cb21) }
        static var receiveControllerCopyPeerAddress: String { Localization.translate(key: "Wallet.ReceiveController.CopyPeerAddress", hash: 0xeb18f2bc2fffed71) }
        static var receiveControllerPeerCaption: String { Localization.translate(key: "Wallet.ReceiveController.PeerCaption", hash: 0x052efe3e5e6ffea4) }
        static var receiveControllerPurchaseFailedInfo: String { Localization.translate(key: "Wallet.ReceiveController.PurchaseFailedInfo", hash: 0x2bcb94d4a71b7082) }
        static var receiveControllerPurchaseFailedTitle: String { Localization.translate(key: "Wallet.ReceiveController.PurchaseFailedTitle", hash: 0xafa8a31cded885be) }
        static var receiveControllerPurchaseUnavailableInfo: String { Localization.translate(key: "Wallet.ReceiveController.PurchaseUnavailableInfo", hash: 0x44f37bd2d789f5f2) }
        static var receiveControllerPurchaseUnavailableTitle: String { Localization.translate(key: "Wallet.ReceiveController.PurchaseUnavailableTitle", hash: 0x8764a001c302f1bf) }
        static var receiveControllerShowPeerQr: String { Localization.translate(key: "Wallet.ReceiveController.ShowPeerQr", hash: 0x42160fb2d8506fdc) }
        static var receiveControllerShowQr: String { Localization.translate(key: "Wallet.ReceiveController.ShowQr", hash: 0xbed6f3da218b1515) }
        static var recipientControllerAddressPlaceholder: String { Localization.translate(key: "Wallet.RecipientController.AddressPlaceholder", hash: 0x310ed4e7036ec309) }
        static var recipientControllerContinue: String { Localization.translate(key: "Wallet.RecipientController.Continue", hash: 0xfa1eb905248c2c73) }
        static var recipientControllerDepositFunds: String { Localization.translate(key: "Wallet.RecipientController.DepositFunds", hash: 0x8ab6c36c4cc49dd1) }
        static var recipientControllerInvalidAddress: String { Localization.translate(key: "Wallet.RecipientController.InvalidAddress", hash: 0x1c4ecd0a4cf99970) }
        static var recipientControllerPeopleHeader: String { Localization.translate(key: "Wallet.RecipientController.PeopleHeader", hash: 0x1f82612fb79ca1ae) }
        static var recipientControllerRecentHeader: String { Localization.translate(key: "Wallet.RecipientController.RecentHeader", hash: 0x6ea220268c0f405e) }
        static var recipientControllerRecipientHeader: String { Localization.translate(key: "Wallet.RecipientController.RecipientHeader", hash: 0x6169314fab7f547b) }
        static var recipientControllerResolving: String { Localization.translate(key: "Wallet.RecipientController.Resolving", hash: 0x9af280d560bb6260) }
        static var recipientControllerShowMore: String { Localization.translate(key: "Wallet.RecipientController.ShowMore", hash: 0xd73635d539bcc5b5) }
        static var recipientControllerTitle: String { Localization.translate(key: "Wallet.RecipientController.Title", hash: 0xc1a6227ccf510d68) }
        static var recipientControllerUnknownError: String { Localization.translate(key: "Wallet.RecipientController.UnknownError", hash: 0xf90951022232667e) }
        static var recipientNoResultsItemInvalidAddress: String { Localization.translate(key: "Wallet.RecipientNoResultsItem.InvalidAddress", hash: 0xad66143d78448708) }
        static func recipientNoResultsItemNoResultsFor(_ p1: String) -> String { Localization.translate(key: "Wallet.RecipientNoResultsItem.NoResultsFor", hash: 0x833c02fee5b4d5e6, [p1]) }
        static var recipientNoResultsItemTitle: String { Localization.translate(key: "Wallet.RecipientNoResultsItem.Title", hash: 0x0261fd345f394715) }
        static var replaceControllerCheckConnection: String { Localization.translate(key: "Wallet.ReplaceController.CheckConnection", hash: 0x52c283e3b413a655) }
        static var replaceControllerCreateNew: String { Localization.translate(key: "Wallet.ReplaceController.CreateNew", hash: 0xf0cc9ce67fcc696b) }
        static var replaceControllerCreatedInfo: String { Localization.translate(key: "Wallet.ReplaceController.CreatedInfo", hash: 0x1aabd524d5394ead) }
        static var replaceControllerCreatedTitle: String { Localization.translate(key: "Wallet.ReplaceController.CreatedTitle", hash: 0x0141b4e6e4630763) }
        static var replaceControllerHeader: String { Localization.translate(key: "Wallet.ReplaceController.Header", hash: 0x0103e61d5558fe76) }
        static var replaceControllerImportExisting: String { Localization.translate(key: "Wallet.ReplaceController.ImportExisting", hash: 0xdb05e1c0a5b7f416) }
        static var replaceControllerImportedInfo: String { Localization.translate(key: "Wallet.ReplaceController.ImportedInfo", hash: 0x5e6589b9cc59bf66) }
        static var replaceControllerImportedTitle: String { Localization.translate(key: "Wallet.ReplaceController.ImportedTitle", hash: 0x857bb704bcbd3a02) }
        static var replaceControllerReplaceFailedTitle: String { Localization.translate(key: "Wallet.ReplaceController.ReplaceFailedTitle", hash: 0x4cd3c943fe1d240d) }
        static var replaceControllerTitle: String { Localization.translate(key: "Wallet.ReplaceController.Title", hash: 0x3f524acb7fc6eea3) }
        static var sendControllerAdd: String { Localization.translate(key: "Wallet.SendController.Add", hash: 0x1b3a6b13dc0d390c) }
        static var sendControllerAddComment: String { Localization.translate(key: "Wallet.SendController.AddComment", hash: 0x5d3cd99391138182) }
        static func sendControllerBalance(_ p1: String) -> String { Localization.translate(key: "Wallet.SendController.Balance", hash: 0xad008a5e5e7a1a48, [p1]) }
        static func sendControllerCollectibleSent(_ p1: String) -> String { Localization.translate(key: "Wallet.SendController.CollectibleSent", hash: 0x667fe619ba2a9df4, [p1]) }
        static var sendControllerCommentPlaceholder: String { Localization.translate(key: "Wallet.SendController.CommentPlaceholder", hash: 0x77cb445f57f56bd3) }
        static var sendControllerContinue: String { Localization.translate(key: "Wallet.SendController.Continue", hash: 0x56fed91bde80433d) }
        static var sendControllerDepositFunds: String { Localization.translate(key: "Wallet.SendController.DepositFunds", hash: 0x0f74b10f5bdc321c) }
        static var sendControllerDepositFundsLink: String { Localization.translate(key: "Wallet.SendController.DepositFundsLink", hash: 0xb843de490eaace1b) }
        static var sendControllerDiscardTransfer: String { Localization.translate(key: "Wallet.SendController.DiscardTransfer", hash: 0x096adc00c74b4a2f) }
        static var sendControllerEditComment: String { Localization.translate(key: "Wallet.SendController.EditComment", hash: 0xb487a27d29a45e00) }
        static var sendControllerGrams: String { Localization.translate(key: "Wallet.SendController.Grams", hash: 0x9d720567fa605b4b) }
        static var sendControllerInsufficientFunds: String { Localization.translate(key: "Wallet.SendController.InsufficientFunds", hash: 0x8cbb3527ec8f2be4) }
        static func sendControllerInsufficientFundsInfo(_ p1: String) -> String { Localization.translate(key: "Wallet.SendController.InsufficientFundsInfo", hash: 0x75c8f84f4a1132f7, [p1]) }
        static var sendControllerInsufficientFundsTitle: String { Localization.translate(key: "Wallet.SendController.InsufficientFundsTitle", hash: 0x4e458e14650f4f77) }
        static var sendControllerMakeCommentPublic: String { Localization.translate(key: "Wallet.SendController.MakeCommentPublic", hash: 0x21f09929ba46bb93) }
        static var sendControllerNetworkFee: String { Localization.translate(key: "Wallet.SendController.NetworkFee", hash: 0xcf6a287533d40db8) }
        static var sendControllerOpenChat: String { Localization.translate(key: "Wallet.SendController.OpenChat", hash: 0xef65b2c8eff6396b) }
        static var sendControllerPublicCommentInfo: String { Localization.translate(key: "Wallet.SendController.PublicCommentInfo", hash: 0x10e300375e62eee1) }
        static var sendControllerResolving: String { Localization.translate(key: "Wallet.SendController.Resolving", hash: 0xade6e957da62dddc) }
        static var sendControllerSendFailedInfo: String { Localization.translate(key: "Wallet.SendController.SendFailedInfo", hash: 0xad3a6749d9252446) }
        static var sendControllerSendPrefix: String { Localization.translate(key: "Wallet.SendController.SendPrefix", hash: 0x4f23e463407c687b) }
        static var sendControllerSending: String { Localization.translate(key: "Wallet.SendController.Sending", hash: 0x91c3d99782e590a0) }
        static var sendControllerStillSyncing: String { Localization.translate(key: "Wallet.SendController.StillSyncing", hash: 0x890ea42aa916d5ee) }
        static var sendControllerTitle: String { Localization.translate(key: "Wallet.SendController.Title", hash: 0x78ab786dc7b9acf6) }
        static var sendControllerTransferFailedDetailedInfo: String { Localization.translate(key: "Wallet.SendController.TransferFailedDetailedInfo", hash: 0xc0bd5ca14cd677ca) }
        static var sendControllerTransferFailedInfo: String { Localization.translate(key: "Wallet.SendController.TransferFailedInfo", hash: 0x895dbde6096aa17e) }
        static var sendControllerTransferFailedTitle: String { Localization.translate(key: "Wallet.SendController.TransferFailedTitle", hash: 0x3b2afde4c4e062bb) }
        static var sendControllerTransferPendingInfo: String { Localization.translate(key: "Wallet.SendController.TransferPendingInfo", hash: 0x714abedc9df095e9) }
        static var sendControllerTransferPendingTitle: String { Localization.translate(key: "Wallet.SendController.TransferPendingTitle", hash: 0xe545ce9990ee7b14) }
        static var settingsControllerBackupDisabled: String { Localization.translate(key: "Wallet.SettingsController.BackupDisabled", hash: 0x9d75d07470c391d0) }
        static var settingsControllerBackupDisabledInfo: String { Localization.translate(key: "Wallet.SettingsController.BackupDisabledInfo", hash: 0xc56b275f4445c281) }
        static var settingsControllerBackupDisabledNotice: String { Localization.translate(key: "Wallet.SettingsController.BackupDisabledNotice", hash: 0x2d11226f1647eafa) }
        static var settingsControllerBackupEnabled: String { Localization.translate(key: "Wallet.SettingsController.BackupEnabled", hash: 0x9574ca37ef47203f) }
        static var settingsControllerBackupEnabledInfo: String { Localization.translate(key: "Wallet.SettingsController.BackupEnabledInfo", hash: 0xfb0bba771c7a0506) }
        static var settingsControllerBackupEnabledNotice: String { Localization.translate(key: "Wallet.SettingsController.BackupEnabledNotice", hash: 0x6aa2cdb49c9bac2b) }
        static var settingsControllerCancel: String { Localization.translate(key: "Wallet.SettingsController.Cancel", hash: 0x1f5b7acc14bc6b95) }
        static var settingsControllerCheckNetwork: String { Localization.translate(key: "Wallet.SettingsController.CheckNetwork", hash: 0x960147d4befcd520) }
        static var settingsControllerDataUnreadable: String { Localization.translate(key: "Wallet.SettingsController.DataUnreadable", hash: 0x9bcbb70503db6695) }
        static var settingsControllerDeleteAnyway: String { Localization.translate(key: "Wallet.SettingsController.DeleteAnyway", hash: 0x10ba202aae500d96) }
        static var settingsControllerDeleteWallet: String { Localization.translate(key: "Wallet.SettingsController.DeleteWallet", hash: 0xff842cef23bc60ec) }
        static var settingsControllerDeleteWalletConfirm: String { Localization.translate(key: "Wallet.SettingsController.DeleteWalletConfirm", hash: 0x1791e59663dcb8b3) }
        static var settingsControllerDeleteWalletConfirmTitle: String { Localization.translate(key: "Wallet.SettingsController.DeleteWalletConfirmTitle", hash: 0x4bf2309f45d8b8be) }
        static var settingsControllerDisable: String { Localization.translate(key: "Wallet.SettingsController.Disable", hash: 0x2ed608bec65c64ac) }
        static var settingsControllerDisableBackup: String { Localization.translate(key: "Wallet.SettingsController.DisableBackup", hash: 0x37b5be3aada2d3dc) }
        static var settingsControllerDisableBackupConfirm: String { Localization.translate(key: "Wallet.SettingsController.DisableBackupConfirm", hash: 0x0d135aea7c22128c) }
        static var settingsControllerDisableBackupConfirmTitle: String { Localization.translate(key: "Wallet.SettingsController.DisableBackupConfirmTitle", hash: 0xeb461d8964b6fe5d) }
        static var settingsControllerDisableBackupConfirmUpdatePhrase: String { Localization.translate(key: "Wallet.SettingsController.DisableBackupConfirmUpdatePhrase", hash: 0x24ed7b797208361f) }
        static var settingsControllerDisableBackupManualRecovery: String { Localization.translate(key: "Wallet.SettingsController.DisableBackupManualRecovery", hash: 0x2c093339095bf19e) }
        static var settingsControllerDisableBackupZeroBalance: String { Localization.translate(key: "Wallet.SettingsController.DisableBackupZeroBalance", hash: 0xcf5421ba638d389c) }
        static var settingsControllerEnableBackup: String { Localization.translate(key: "Wallet.SettingsController.EnableBackup", hash: 0x110bfc5c5d821eec) }
        static var settingsControllerEncryptedBackupHeader: String { Localization.translate(key: "Wallet.SettingsController.EncryptedBackupHeader", hash: 0xcfc282ce3837922e) }
        static var settingsControllerEnterSecretPhrase: String { Localization.translate(key: "Wallet.SettingsController.EnterSecretPhrase", hash: 0x8b12c385cbf26f8d) }
        static var settingsControllerEnterSecretPhraseInfo: String { Localization.translate(key: "Wallet.SettingsController.EnterSecretPhraseInfo", hash: 0x1b9cb47d1e14f8f2) }
        static var settingsControllerErrorDisableBackup: String { Localization.translate(key: "Wallet.SettingsController.ErrorDisableBackup", hash: 0x5ec1584aacc5a4fb) }
        static var settingsControllerErrorDisableBackupTitle: String { Localization.translate(key: "Wallet.SettingsController.ErrorDisableBackupTitle", hash: 0xa925d1b68c788c65) }
        static func settingsControllerErrorInsufficientBalance(_ p1: String) -> String { Localization.translate(key: "Wallet.SettingsController.ErrorInsufficientBalance", hash: 0x11352abeaf4164a7, [p1]) }
        static var settingsControllerErrorInsufficientBalanceTitle: String { Localization.translate(key: "Wallet.SettingsController.ErrorInsufficientBalanceTitle", hash: 0xeedb35234d37ca58) }
        static var settingsControllerErrorKeyRotationFailed: String { Localization.translate(key: "Wallet.SettingsController.ErrorKeyRotationFailed", hash: 0x1d58d9249a3e7589) }
        static var settingsControllerErrorKeyRotationFailedTitle: String { Localization.translate(key: "Wallet.SettingsController.ErrorKeyRotationFailedTitle", hash: 0xfedd52e470c4f2a2) }
        static var settingsControllerErrorProofExpired: String { Localization.translate(key: "Wallet.SettingsController.ErrorProofExpired", hash: 0xf4b7b3be874ce469) }
        static var settingsControllerErrorProofExpiredTitle: String { Localization.translate(key: "Wallet.SettingsController.ErrorProofExpiredTitle", hash: 0x6034cd1c4c2186a5) }
        static var settingsControllerErrorProofInvalid: String { Localization.translate(key: "Wallet.SettingsController.ErrorProofInvalid", hash: 0x270aa7bd70a3cdd9) }
        static var settingsControllerErrorProofInvalidTitle: String { Localization.translate(key: "Wallet.SettingsController.ErrorProofInvalidTitle", hash: 0xbf5c149ced1d6e36) }
        static var settingsControllerErrorRotationPending: String { Localization.translate(key: "Wallet.SettingsController.ErrorRotationPending", hash: 0xd0da4fad76fb005f) }
        static var settingsControllerErrorRotationPendingTitle: String { Localization.translate(key: "Wallet.SettingsController.ErrorRotationPendingTitle", hash: 0x6907a90a142034bd) }
        static var settingsControllerKeysAndBackup: String { Localization.translate(key: "Wallet.SettingsController.KeysAndBackup", hash: 0x6748f0735a0484bd) }
        static var settingsControllerLastUsedToday: String { Localization.translate(key: "Wallet.SettingsController.LastUsedToday", hash: 0xe6ed2050cc8fad0e) }
        static var settingsControllerLastUsedYesterday: String { Localization.translate(key: "Wallet.SettingsController.LastUsedYesterday", hash: 0x51afae5a74646812) }
        static var settingsControllerNotNow: String { Localization.translate(key: "Wallet.SettingsController.NotNow", hash: 0x159eb0a821b990c6) }
        static func settingsControllerPreviousWalletSubtitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Wallet.SettingsController.PreviousWalletSubtitle", hash: 0xa4e90dcb5445ea19, [p1, p2]) }
        static var settingsControllerPreviousWalletsHeader: String { Localization.translate(key: "Wallet.SettingsController.PreviousWalletsHeader", hash: 0x2824a52668663c52) }
        static var settingsControllerPreviousWalletsInfo: String { Localization.translate(key: "Wallet.SettingsController.PreviousWalletsInfo", hash: 0x98d403d9a042c7c4) }
        static var settingsControllerProceed: String { Localization.translate(key: "Wallet.SettingsController.Proceed", hash: 0x97b5701928f14af0) }
        static var settingsControllerSecretPhraseHeader: String { Localization.translate(key: "Wallet.SettingsController.SecretPhraseHeader", hash: 0xccbfdf759933bdcb) }
        static var settingsControllerSecretPhraseRequired: String { Localization.translate(key: "Wallet.SettingsController.SecretPhraseRequired", hash: 0x55ecb33d504a7f3d) }
        static var settingsControllerSecretPhraseRequiredForBackup: String { Localization.translate(key: "Wallet.SettingsController.SecretPhraseRequiredForBackup", hash: 0xa00fd9678ae03e4f) }
        static var settingsControllerSettingUp: String { Localization.translate(key: "Wallet.SettingsController.SettingUp", hash: 0x707adbb1ef46ec03) }
        static var settingsControllerShowSecretPhrase: String { Localization.translate(key: "Wallet.SettingsController.ShowSecretPhrase", hash: 0xd91fdf49a0dc2d59) }
        static var settingsControllerShowSecretPhraseFailed: String { Localization.translate(key: "Wallet.SettingsController.ShowSecretPhraseFailed", hash: 0xf9d35838770497d7) }
        static var settingsControllerShowSecretPhraseInfo: String { Localization.translate(key: "Wallet.SettingsController.ShowSecretPhraseInfo", hash: 0x98867dbdc27f0568) }
        static var settingsControllerTopUp: String { Localization.translate(key: "Wallet.SettingsController.TopUp", hash: 0x2bb2934352e621a2) }
        static var settingsControllerUpdateSecretPhrase: String { Localization.translate(key: "Wallet.SettingsController.UpdateSecretPhrase", hash: 0xf907c37d59c9631e) }
        static var settingsControllerWalletChanged: String { Localization.translate(key: "Wallet.SettingsController.WalletChanged", hash: 0xd2da0e71637f217d) }
        static var settingsControllerWalletChangedInfo: String { Localization.translate(key: "Wallet.SettingsController.WalletChangedInfo", hash: 0x8460fef3dd2691ee) }
        static var settingsControllerWalletImported: String { Localization.translate(key: "Wallet.SettingsController.WalletImported", hash: 0x378bfde0dc952a3e) }
        static var settingsControllerWalletImportedInfo: String { Localization.translate(key: "Wallet.SettingsController.WalletImportedInfo", hash: 0xa888f263d2a4ce3e) }
        static var stakingDeposit: String { Localization.translate(key: "Wallet.Staking.Deposit", hash: 0x51267ebd3205faea) }
        static var stakingDepositReason: String { Localization.translate(key: "Wallet.Staking.DepositReason", hash: 0x3cd3b99d327ee780) }
        static func stakingEarnPerYear(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.EarnPerYear", hash: 0x85614a6ceefc61e8, [p1]) }
        static func stakingEarnText(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.EarnText", hash: 0x7c5fa68e412f20aa, [p1]) }
        static var stakingEarnTitle: String { Localization.translate(key: "Wallet.Staking.EarnTitle", hash: 0x48b34f8cb8242210) }
        static func stakingErrorInsufficientFunds(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.ErrorInsufficientFunds", hash: 0x344682185ea1dc62, [p1]) }
        static var stakingErrorTitle: String { Localization.translate(key: "Wallet.Staking.ErrorTitle", hash: 0x87a41379a13f36b5) }
        static func stakingPartLater(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Wallet.Staking.PartLater", hash: 0x16722bf7ac1e1612, [p1, p2]) }
        static func stakingPartNow(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.PartNow", hash: 0xe65308c3fed9c684, [p1]) }
        static var stakingRate: String { Localization.translate(key: "Wallet.Staking.Rate", hash: 0x1fe560b3547c567a) }
        static func stakingRatePerYear(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.RatePerYear", hash: 0x50055f5787d36c5a, [p1]) }
        static var stakingReason: String { Localization.translate(key: "Wallet.Staking.Reason", hash: 0xcc9f5bef6d433e0b) }
        static func stakingReturningIn(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.ReturningIn", hash: 0xadbf1b723fcae3f7, [p1]) }
        static var stakingStake: String { Localization.translate(key: "Wallet.Staking.Stake", hash: 0x13ae1fbad67aa82d) }
        static var stakingStakeAll: String { Localization.translate(key: "Wallet.Staking.StakeAll", hash: 0xfcbd559534b02b81) }
        static func stakingStakeAllReward(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakeAllReward", hash: 0x1be959b0204e9c79, [p1]) }
        static func stakingStakeAllRewardInfo(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakeAllRewardInfo", hash: 0xcf985a7800df125c, [p1]) }
        static var stakingStakeGrams: String { Localization.translate(key: "Wallet.Staking.StakeGrams", hash: 0xd018e95219949548) }
        static func stakingStakeMaximum(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakeMaximum", hash: 0x6bdce4caed85053a, [p1]) }
        static var stakingStakeMore: String { Localization.translate(key: "Wallet.Staking.StakeMore", hash: 0x1532237ed60b6582) }
        static func stakingStakeRemaining(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakeRemaining", hash: 0x490649670fbf5a8d, [p1]) }
        static func stakingStakeReward(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakeReward", hash: 0x0ec9d49640f56caa, [p1]) }
        static var stakingStaked: String { Localization.translate(key: "Wallet.Staking.Staked", hash: 0x385f4a130364fd2b) }
        static func stakingStakedAmount(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakedAmount", hash: 0xe4ae5c9baf52e6c8, [p1]) }
        static func stakingStakedBalance(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StakedBalance", hash: 0x2643d73f9eb1333d, [p1]) }
        static func stakingStakedReward(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Wallet.Staking.StakedReward", hash: 0xf97d5df3c3a9e369, [p1, p2]) }
        static var stakingStatus: String { Localization.translate(key: "Wallet.Staking.Status", hash: 0x14569f28e96d0c92) }
        static var stakingStatusCompleted: String { Localization.translate(key: "Wallet.Staking.StatusCompleted", hash: 0x92b9da4ef5a58c9f) }
        static func stakingStatusUnlocksIn(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.StatusUnlocksIn", hash: 0x324f0aeff7a2e7b3, [p1]) }
        static var stakingTitle: String { Localization.translate(key: "Wallet.Staking.Title", hash: 0x28a7fd0fd5d4e27a) }
        static var stakingUnderstood: String { Localization.translate(key: "Wallet.Staking.Understood", hash: 0x516f73a52360c282) }
        static func stakingUnlocksInBanner(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Wallet.Staking.UnlocksInBanner", hash: 0x892866efcc8d0994, [p1, p2]) }
        static var stakingUnstake: String { Localization.translate(key: "Wallet.Staking.Unstake", hash: 0x10e74fdfa4e4ce88) }
        static var stakingUnstakeAll: String { Localization.translate(key: "Wallet.Staking.UnstakeAll", hash: 0x9303af1c026c028c) }
        static var stakingWithdrawAnyTime: String { Localization.translate(key: "Wallet.Staking.WithdrawAnyTime", hash: 0xe71922d0b2c31a87) }
        static var stakingWithdrawText: String { Localization.translate(key: "Wallet.Staking.WithdrawText", hash: 0x425f0e66e79c9832) }
        static var stakingWithdrawTitle: String { Localization.translate(key: "Wallet.Staking.WithdrawTitle", hash: 0x2505c9ffaaee0938) }
        static var stakingWithdrawal: String { Localization.translate(key: "Wallet.Staking.Withdrawal", hash: 0x7241e832143f3b45) }
        static var stakingWithdrawalReason: String { Localization.translate(key: "Wallet.Staking.WithdrawalReason", hash: 0x0de79bc87aee7bac) }
        static func stakingWithdrawalUnlocksIn(_ p1: String) -> String { Localization.translate(key: "Wallet.Staking.WithdrawalUnlocksIn", hash: 0x36bc2e15449673fe, [p1]) }
        static var stakingYourStake: String { Localization.translate(key: "Wallet.Staking.YourStake", hash: 0x565108beba42c6d8) }
        static func stickerColorRestricted(_ p1: String) -> String { Localization.translate(key: "Wallet.Sticker.ColorRestricted", hash: 0x9eb6283c15a0bd0e, [p1]) }
        static func stickerColorRestrictedCollection(_ p1: String) -> String { Localization.translate(key: "Wallet.Sticker.ColorRestrictedCollection", hash: 0xe617d4891cd38719, [p1]) }
        static var stickerTutorialCard: String { Localization.translate(key: "Wallet.StickerTutorial.Card", hash: 0x4746674f1e611b44) }
        static var stickerTutorialDone: String { Localization.translate(key: "Wallet.StickerTutorial.Done", hash: 0x92934d76b9654081) }
        static var stickerTutorialTile: String { Localization.translate(key: "Wallet.StickerTutorial.Tile", hash: 0x93cd9dc4472efb9c) }
        static var tonConnectSecretPhraseRequiredInfo: String { Localization.translate(key: "Wallet.TonConnect.SecretPhraseRequiredInfo", hash: 0x32af5d72f96e9bff) }
        static var tonConnectSigningRowItemBinaryTitle: String { Localization.translate(key: "Wallet.TonConnectSigningRowItem.BinaryTitle", hash: 0xe72c8cfb6cab0951) }
        static var tonConnectSigningRowItemBinaryWarning: String { Localization.translate(key: "Wallet.TonConnectSigningRowItem.BinaryWarning", hash: 0x5d2764dfc7fdfc20) }
        static var transactionAmountRowItemFailed: String { Localization.translate(key: "Wallet.TransactionAmountRowItem.Failed", hash: 0x28a215baf398c53f) }
        static var transactionAmountRowItemGram: String { Localization.translate(key: "Wallet.TransactionAmountRowItem.Gram", hash: 0xf076f8254d16cff6) }
        static var transactionAmountRowItemProcessing: String { Localization.translate(key: "Wallet.TransactionAmountRowItem.Processing", hash: 0x36dfd8df5d21ae79) }
        static var transactionAmountRowItemUsdt: String { Localization.translate(key: "Wallet.TransactionAmountRowItem.Usdt", hash: 0x34a17ecab696325d) }
        static var transactionControllerAnonymousNumber: String { Localization.translate(key: "Wallet.TransactionController.AnonymousNumber", hash: 0x14483e53fb188989) }
        static var transactionControllerCancel: String { Localization.translate(key: "Wallet.TransactionController.Cancel", hash: 0xee4b2c78476af0fa) }
        static var transactionControllerCollectibleGift: String { Localization.translate(key: "Wallet.TransactionController.CollectibleGift", hash: 0x1b84ae5e45e2d0b1) }
        static var transactionControllerCollectibleTopUpInfo: String { Localization.translate(key: "Wallet.TransactionController.CollectibleTopUpInfo", hash: 0xf4dbdea40229644f) }
        static var transactionControllerCommentEncryptedPrivacy: String { Localization.translate(key: "Wallet.TransactionController.CommentEncryptedPrivacy", hash: 0x51d31eee94915028) }
        static var transactionControllerCommentPlaceholder: String { Localization.translate(key: "Wallet.TransactionController.CommentPlaceholder", hash: 0x796788e55904ddca) }
        static var transactionControllerCommentPublicPrivacy: String { Localization.translate(key: "Wallet.TransactionController.CommentPublicPrivacy", hash: 0x0ea4d40f73e28ace) }
        static var transactionControllerCommentTooLongInfo: String { Localization.translate(key: "Wallet.TransactionController.CommentTooLongInfo", hash: 0x4e93b9bc27af0ea6) }
        static var transactionControllerCommentTooLongTitle: String { Localization.translate(key: "Wallet.TransactionController.CommentTooLongTitle", hash: 0xf94feee368abf9c0) }
        static var transactionControllerConfirmation: String { Localization.translate(key: "Wallet.TransactionController.Confirmation", hash: 0x01518561318bc9f2) }
        static var transactionControllerDecryptFailedInfo: String { Localization.translate(key: "Wallet.TransactionController.DecryptFailedInfo", hash: 0xa1e1e702f5eda039) }
        static var transactionControllerDecryptFailedTitle: String { Localization.translate(key: "Wallet.TransactionController.DecryptFailedTitle", hash: 0xc6e63ddf99093d22) }
        static var transactionControllerEncryptFailedInfo: String { Localization.translate(key: "Wallet.TransactionController.EncryptFailedInfo", hash: 0x921c0ab484658bf6) }
        static var transactionControllerEncryptFailedTitle: String { Localization.translate(key: "Wallet.TransactionController.EncryptFailedTitle", hash: 0xecd55adf41eea9a1) }
        static var transactionControllerEncryptRecipientUnavailableInfo: String { Localization.translate(key: "Wallet.TransactionController.EncryptRecipientUnavailableInfo", hash: 0x0be0bd853752bd77) }
        static var transactionControllerEncryptedComment: String { Localization.translate(key: "Wallet.TransactionController.EncryptedComment", hash: 0xc1c7837711b84f52) }
        static var transactionControllerFeeFree: String { Localization.translate(key: "Wallet.TransactionController.FeeFree", hash: 0x50b6b7beb16f4da1) }
        static var transactionControllerNetworkFee: String { Localization.translate(key: "Wallet.TransactionController.NetworkFee", hash: 0xabcc54aa8d711a42) }
        static func transactionControllerNetworkFeeGasless(_ p1: Int) -> String { Localization.translate(key: "Wallet.TransactionController.NetworkFeeGasless_other", pluralHashes: .init(zeroHolder: 0x8b8e721c0daaa898, zero: 0x74e055164914fa16, one: 0x0467830ab1b7f4f4, two: 0x051f30e1c55d14e4, few: 0x4bb3fa9e7849aed5, many: 0xb11796c5d97abf72, other: 0x55d7bac259fac3f5), [p1]) }
        static var transactionControllerNetworkFeeInfo: String { Localization.translate(key: "Wallet.TransactionController.NetworkFeeInfo", hash: 0x67b42799d9eacb76) }
        static var transactionControllerNetworkFeesTitle: String { Localization.translate(key: "Wallet.TransactionController.NetworkFeesTitle", hash: 0x3ad3ea9fef2151ab) }
        static var transactionControllerNft: String { Localization.translate(key: "Wallet.TransactionController.Nft", hash: 0x08938aee0b106a0f) }
        static var transactionControllerNotEnoughGramsTitle: String { Localization.translate(key: "Wallet.TransactionController.NotEnoughGramsTitle", hash: 0xc8a72a1882da9bac) }
        static var transactionControllerOk: String { Localization.translate(key: "Wallet.TransactionController.Ok", hash: 0x5fd2a7fac215a242) }
        static var transactionControllerOpenMyMoney: String { Localization.translate(key: "Wallet.TransactionController.OpenMyMoney", hash: 0xc17eb916db874888) }
        static var transactionControllerPlatformFee: String { Localization.translate(key: "Wallet.TransactionController.PlatformFee", hash: 0x5445a27ca2c07886) }
        static var transactionControllerProceed: String { Localization.translate(key: "Wallet.TransactionController.Proceed", hash: 0xc8213204ded9f275) }
        static var transactionControllerSecretPhraseRequiredInfo: String { Localization.translate(key: "Wallet.TransactionController.SecretPhraseRequiredInfo", hash: 0xe1de39bd845c6394) }
        static var transactionControllerSecretPhraseRequiredTitle: String { Localization.translate(key: "Wallet.TransactionController.SecretPhraseRequiredTitle", hash: 0xa0fa2fbe16116efa) }
        static var transactionControllerSend: String { Localization.translate(key: "Wallet.TransactionController.Send", hash: 0x4bc5ce2d253e5f5b) }
        static func transactionControllerSendAmount(_ p1: String) -> String { Localization.translate(key: "Wallet.TransactionController.SendAmount", hash: 0x8c3f2150377d0269, [p1]) }
        static var transactionControllerSendCollectible: String { Localization.translate(key: "Wallet.TransactionController.SendCollectible", hash: 0x65fe94b7431bd38c) }
        static var transactionControllerShowMore: String { Localization.translate(key: "Wallet.TransactionController.ShowMore", hash: 0xbbffb86ef46bab66) }
        static var transactionControllerTopUp: String { Localization.translate(key: "Wallet.TransactionController.TopUp", hash: 0xfd7f51c9015a987e) }
        static var transactionControllerTransaction: String { Localization.translate(key: "Wallet.TransactionController.Transaction", hash: 0x0912e5281c7f9b84) }
        static var transactionControllerTransferFailedInfo: String { Localization.translate(key: "Wallet.TransactionController.TransferFailedInfo", hash: 0x19e0393391e245dc) }
        static var transactionControllerTransferFailedTitle: String { Localization.translate(key: "Wallet.TransactionController.TransferFailedTitle", hash: 0xbb049eab1033486f) }
        static var transactionControllerUnknownAddress: String { Localization.translate(key: "Wallet.TransactionController.UnknownAddress", hash: 0x2a51e27a4f0f6f8e) }
        static var transactionControllerUsername: String { Localization.translate(key: "Wallet.TransactionController.Username", hash: 0x2a1ed67a7daab98c) }
        static var transactionControllerViewInExplorer: String { Localization.translate(key: "Wallet.TransactionController.ViewInExplorer", hash: 0xe96ba5d8fe291ea0) }
        static var transactionControllerWhatIsGram: String { Localization.translate(key: "Wallet.TransactionController.WhatIsGram", hash: 0x242bcb52f23c9939) }
        static var transactionControllerWhatsGram: String { Localization.translate(key: "Wallet.TransactionController.WhatsGram", hash: 0xb60e8bdb7a3a4e16) }
        static var transactionKeyUpdateRowItemTitle: String { Localization.translate(key: "Wallet.TransactionKeyUpdateRowItem.Title", hash: 0xcd1c1992f238e65b) }
        static var transactionRowItemAnonymousNumber: String { Localization.translate(key: "Wallet.TransactionRowItem.AnonymousNumber", hash: 0x77f7db827ea3a854) }
        static var transactionRowItemCardTopUp: String { Localization.translate(key: "Wallet.TransactionRowItem.CardTopUp", hash: 0xd713e00554d76dda) }
        static var transactionRowItemCollectible: String { Localization.translate(key: "Wallet.TransactionRowItem.Collectible", hash: 0x9776778ac2997dc4) }
        static var transactionRowItemCollectibleGift: String { Localization.translate(key: "Wallet.TransactionRowItem.CollectibleGift", hash: 0xf568fed025570c83) }
        static var transactionRowItemCryptoTopUp: String { Localization.translate(key: "Wallet.TransactionRowItem.CryptoTopUp", hash: 0xd390b3abc8982d06) }
        static var transactionRowItemDeposit: String { Localization.translate(key: "Wallet.TransactionRowItem.Deposit", hash: 0x16217530551b17a6) }
        static var transactionRowItemFailed: String { Localization.translate(key: "Wallet.TransactionRowItem.Failed", hash: 0xa60e9f2c76ac4ef2) }
        static var transactionRowItemIncomingCollectible: String { Localization.translate(key: "Wallet.TransactionRowItem.IncomingCollectible", hash: 0x39d595a43e6344c5) }
        static var transactionRowItemIncomingItem: String { Localization.translate(key: "Wallet.TransactionRowItem.IncomingItem", hash: 0x955b5ff5c3f3119c) }
        static var transactionRowItemIncomingTransfer: String { Localization.translate(key: "Wallet.TransactionRowItem.IncomingTransfer", hash: 0xc12f287ce3fb200f) }
        static var transactionRowItemKeyUpdate: String { Localization.translate(key: "Wallet.TransactionRowItem.KeyUpdate", hash: 0x19f9643f8d4586e0) }
        static var transactionRowItemMovedFromProfile: String { Localization.translate(key: "Wallet.TransactionRowItem.MovedFromProfile", hash: 0x89dcf877bfd37478) }
        static var transactionRowItemMovedToProfile: String { Localization.translate(key: "Wallet.TransactionRowItem.MovedToProfile", hash: 0x0936a5f750c7e644) }
        static var transactionRowItemOfferAccepted: String { Localization.translate(key: "Wallet.TransactionRowItem.OfferAccepted", hash: 0x9fe1b8d05e8cd80f) }
        static var transactionRowItemOfferCancelled: String { Localization.translate(key: "Wallet.TransactionRowItem.OfferCancelled", hash: 0x90122d7a750919b5) }
        static var transactionRowItemOfferDeclined: String { Localization.translate(key: "Wallet.TransactionRowItem.OfferDeclined", hash: 0xfb1182c54861621f) }
        static var transactionRowItemOfferExpired: String { Localization.translate(key: "Wallet.TransactionRowItem.OfferExpired", hash: 0xfbf9d705bf5c6058) }
        static var transactionRowItemOfferSent: String { Localization.translate(key: "Wallet.TransactionRowItem.OfferSent", hash: 0x7020238852382353) }
        static var transactionRowItemOnChainGift: String { Localization.translate(key: "Wallet.TransactionRowItem.OnChainGift", hash: 0x978727e63b0c4030) }
        static var transactionRowItemOutgoingCollectible: String { Localization.translate(key: "Wallet.TransactionRowItem.OutgoingCollectible", hash: 0xd132b0a985e99505) }
        static var transactionRowItemOutgoingItem: String { Localization.translate(key: "Wallet.TransactionRowItem.OutgoingItem", hash: 0x3488c626d6cbf63d) }
        static var transactionRowItemOutgoingTransfer: String { Localization.translate(key: "Wallet.TransactionRowItem.OutgoingTransfer", hash: 0x6c9e1054f0d13e45) }
        static var transactionRowItemPurchased: String { Localization.translate(key: "Wallet.TransactionRowItem.Purchased", hash: 0x946a2436b6a92450) }
        static var transactionRowItemPutOnSale: String { Localization.translate(key: "Wallet.TransactionRowItem.PutOnSale", hash: 0xa247314f17ca6ea5) }
        static func transactionRowItemPutOnSaleFor(_ p1: String) -> String { Localization.translate(key: "Wallet.TransactionRowItem.PutOnSaleFor", hash: 0x80479ddf1565e62c, [p1]) }
        static var transactionRowItemReceived: String { Localization.translate(key: "Wallet.TransactionRowItem.Received", hash: 0x309da9a583cda54e) }
        static var transactionRowItemRemovedFromSale: String { Localization.translate(key: "Wallet.TransactionRowItem.RemovedFromSale", hash: 0x2cfb6b7334062ef7) }
        static func transactionRowItemRepriced(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Wallet.TransactionRowItem.Repriced", hash: 0x25993d4faeb582db, [p1, p2]) }
        static func transactionRowItemRepricedTo(_ p1: String) -> String { Localization.translate(key: "Wallet.TransactionRowItem.RepricedTo", hash: 0x316fa60c1f1265e1, [p1]) }
        static var transactionRowItemSending: String { Localization.translate(key: "Wallet.TransactionRowItem.Sending", hash: 0xf57aca339ca143bb) }
        static var transactionRowItemSent: String { Localization.translate(key: "Wallet.TransactionRowItem.Sent", hash: 0x613610b112c39498) }
        static var transactionRowItemSold: String { Localization.translate(key: "Wallet.TransactionRowItem.Sold", hash: 0x40054b4eea9a1cee) }
        static var transactionRowItemTelegram: String { Localization.translate(key: "Wallet.TransactionRowItem.Telegram", hash: 0x1286bb095ff492d1) }
        static var transactionRowItemTelegramUser: String { Localization.translate(key: "Wallet.TransactionRowItem.TelegramUser", hash: 0xd8cb04788296cbf7) }
        static var transactionRowItemUnknownAddress: String { Localization.translate(key: "Wallet.TransactionRowItem.UnknownAddress", hash: 0xdcf42b9b288b5369) }
        static var transactionRowItemUsername: String { Localization.translate(key: "Wallet.TransactionRowItem.Username", hash: 0x9728dd0bd0bb76fa) }
        static var transactionRowItemWithdrawal: String { Localization.translate(key: "Wallet.TransactionRowItem.Withdrawal", hash: 0x25216ff56d2a02fd) }
        static var transferPresentationAllBalance: String { Localization.translate(key: "Wallet.TransferPresentation.AllBalance", hash: 0xa9cd7ece1d79d87c) }
        static var transferPresentationFee: String { Localization.translate(key: "Wallet.TransferPresentation.Fee", hash: 0xb9f5da828846a453) }
        static func transferPresentationRecipients(_ p1: Int) -> String { Localization.translate(key: "Wallet.TransferPresentation.Recipients_other", pluralHashes: .init(zeroHolder: 0x927f8ff6b39bcc5a, zero: 0x8026591f356d6848, one: 0x43baadd2b54caa3e, two: 0x7ba76adfa75bb6a8, few: 0xa605f32f2aea2169, many: 0x643c13a838b3ae4f, other: 0x7bdf0b7b62a07abc), [p1]) }
        static var transferPresentationSignMessageExplanation: String { Localization.translate(key: "Wallet.TransferPresentation.SignMessageExplanation", hash: 0xd6ee65a6e140af82) }
        static var transferPresentationSignTextExplanation: String { Localization.translate(key: "Wallet.TransferPresentation.SignTextExplanation", hash: 0xf2c9df1d78b074f7) }
        static func transferPresentationSubmitUntil(_ p1: String) -> String { Localization.translate(key: "Wallet.TransferPresentation.SubmitUntil", hash: 0xb891e4c72f21aa1f, [p1]) }
        static var transferPresentationUnavailable: String { Localization.translate(key: "Wallet.TransferPresentation.Unavailable", hash: 0x59e7e21607a964a9) }
        static var transferPresentationWillSubmit: String { Localization.translate(key: "Wallet.TransferPresentation.WillSubmit", hash: 0x2024a5633f1de6f9) }
        static var wordsControllerAllDoneInfo: String { Localization.translate(key: "Wallet.WordsController.AllDoneInfo", hash: 0x10c7f59a538938d2) }
        static var wordsControllerAllDoneTitle: String { Localization.translate(key: "Wallet.WordsController.AllDoneTitle", hash: 0x66299c038a57416f) }
        static var wordsControllerCancelDisabling: String { Localization.translate(key: "Wallet.WordsController.CancelDisabling", hash: 0x9b19a813e0b322ad) }
        static var wordsControllerCancelDisablingInfo: String { Localization.translate(key: "Wallet.WordsController.CancelDisablingInfo", hash: 0xf2b4ee03160057a5) }
        static var wordsControllerCancelDisablingTitle: String { Localization.translate(key: "Wallet.WordsController.CancelDisablingTitle", hash: 0xa992aca106236a06) }
        static var wordsControllerContinue: String { Localization.translate(key: "Wallet.WordsController.Continue", hash: 0xe1506d6bba4da945) }
        static var wordsControllerDone: String { Localization.translate(key: "Wallet.WordsController.Done", hash: 0xdb75227f9f246429) }
        static var wordsControllerNewPhraseInfo: String { Localization.translate(key: "Wallet.WordsController.NewPhraseInfo", hash: 0x8c5fed3a357cdb6a) }
        static var wordsControllerNewPhraseTitle: String { Localization.translate(key: "Wallet.WordsController.NewPhraseTitle", hash: 0xef721687ca732c86) }
        static var wordsControllerOkSorry: String { Localization.translate(key: "Wallet.WordsController.OkSorry", hash: 0x851610c97d0456b0) }
        static var wordsControllerPhraseInfo: String { Localization.translate(key: "Wallet.WordsController.PhraseInfo", hash: 0xfd36aee8afcf6eb4) }
        static var wordsControllerPhraseTitle: String { Localization.translate(key: "Wallet.WordsController.PhraseTitle", hash: 0xc7b36634139c1bf4) }
        static var wordsControllerTitle: String { Localization.translate(key: "Wallet.WordsController.Title", hash: 0x855d40a01a42f79e) }
    }

    enum walletUI {
        static var integrationAwaitOnchainConfirmation: String { Localization.translate(key: "WalletUI.Integration.AwaitOnchainConfirmation", hash: 0x1230a1647b2f9f35) }
        static var integrationAwaitWalletFunds: String { Localization.translate(key: "WalletUI.Integration.AwaitWalletFunds", hash: 0x7538d9f3fcc1b92c) }
        static var integrationBuyFromFragment: String { Localization.translate(key: "WalletUI.Integration.BuyFromFragment", hash: 0x2f1bc7390f741360) }
        static func integrationBuyGift(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.BuyGift", hash: 0x9245e1174aab0324, [p1]) }
        static func integrationBuyGiftForRecipient(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.BuyGiftForRecipient", hash: 0xa3fcdfc097ea35c0, [p1]) }
        static var integrationBuyOnBlockchain: String { Localization.translate(key: "WalletUI.Integration.BuyOnBlockchain", hash: 0x65648d3d5a3e4932) }
        static var integrationChangePrice: String { Localization.translate(key: "WalletUI.Integration.ChangePrice", hash: 0xdf3949d1944c74bc) }
        static func integrationChangePriceConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.ChangePriceConfirmation", hash: 0x15674d336702fe81, [p1, p2]) }
        static var integrationCheckServiceChat: String { Localization.translate(key: "WalletUI.Integration.CheckServiceChat", hash: 0x11e47ac889f0aba7) }
        static var integrationCheckWithdrawalStatus: String { Localization.translate(key: "WalletUI.Integration.CheckWithdrawalStatus", hash: 0xbe2d060949997be1) }
        static var integrationConfirm: String { Localization.translate(key: "WalletUI.Integration.Confirm", hash: 0xdd840e3d7d9836b6) }
        static var integrationConfirmSale: String { Localization.translate(key: "WalletUI.Integration.ConfirmSale", hash: 0x88e5b3997ba7ee9b) }
        static var integrationContractFee: String { Localization.translate(key: "WalletUI.Integration.ContractFee", hash: 0xc69f34478cdf8ac9) }
        static var integrationContractPayment: String { Localization.translate(key: "WalletUI.Integration.ContractPayment", hash: 0x774ee80b917cc685) }
        static var integrationContractPaymentIncludesFees: String { Localization.translate(key: "WalletUI.Integration.ContractPaymentIncludesFees", hash: 0x04a07314395acb9c) }
        static var integrationDeclineRequested: String { Localization.translate(key: "WalletUI.Integration.DeclineRequested", hash: 0x458eefafe5c7e489) }
        static func integrationEarlyWithdrawalCost(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.EarlyWithdrawalCost", hash: 0xf407df50e5de7f8a, [p1, p2]) }
        static var integrationEarningsInWallet: String { Localization.translate(key: "WalletUI.Integration.EarningsInWallet", hash: 0x527eaca433fc4cc9) }
        static var integrationEstimatedNetworkFee: String { Localization.translate(key: "WalletUI.Integration.EstimatedNetworkFee", hash: 0x977d3deb4ef783a5) }
        static var integrationGaslessAlternative: String { Localization.translate(key: "WalletUI.Integration.GaslessAlternative", hash: 0xb1f29a8a89c72bd5) }
        static var integrationGiftNotFound: String { Localization.translate(key: "WalletUI.Integration.GiftNotFound", hash: 0x4adb634a96866f1f) }
        static var integrationGiftOfferIneligible: String { Localization.translate(key: "WalletUI.Integration.GiftOfferIneligible", hash: 0xe9a206eeb593e9fd) }
        static func integrationGramHeldUntil(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.GramHeldUntil", hash: 0x79340c26c3a0c8b3, [p1, p2]) }
        static func integrationIssuedAvailability(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "WalletUI.Integration.IssuedAvailability_other", pluralHashes: .init(zeroHolder: 0xc1064cda27f369d1, zero: 0x2787d1d76e8ad920, one: 0xa024092570855281, two: 0x83ca6f9e567dd5ac, few: 0xca7876a90e52dee0, many: 0x98d43e1e47d1c8f8, other: 0x64fcfb477d53031a), [p1, p2, p3]) }
        static func integrationListGiftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.ListGiftConfirmation", hash: 0xd5524d5819608663, [p1, p2]) }
        static var integrationListOnFragment: String { Localization.translate(key: "WalletUI.Integration.ListOnFragment", hash: 0x6a7d3dd1763d20e4) }
        static var integrationListingPrice: String { Localization.translate(key: "WalletUI.Integration.ListingPrice", hash: 0x30818ef99b819258) }
        static var integrationListingTransactionInProgress: String { Localization.translate(key: "WalletUI.Integration.ListingTransactionInProgress", hash: 0x2695742fe23fab0e) }
        static var integrationListingsUnavailable: String { Localization.translate(key: "WalletUI.Integration.ListingsUnavailable", hash: 0x191df8be91e679d0) }
        static func integrationMoveEarningsPassword(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.MoveEarningsPassword", hash: 0x3780f0849aaaf62c, [p1]) }
        static func integrationMoveGramEarnings(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.MoveGramEarnings", hash: 0x302d67339832587f, [p1]) }
        static func integrationNetworkFee(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.NetworkFee", hash: 0xe87594d5f7cf8863, [p1]) }
        static var integrationNewListingPrice: String { Localization.translate(key: "WalletUI.Integration.NewListingPrice", hash: 0x2ebe5ac3d6987439) }
        static var integrationNotForSale: String { Localization.translate(key: "WalletUI.Integration.NotForSale", hash: 0xac24835f58aa8e30) }
        static var integrationNotMinted: String { Localization.translate(key: "WalletUI.Integration.NotMinted", hash: 0xe02cf6b2ea0f2611) }
        static var integrationNotOwner: String { Localization.translate(key: "WalletUI.Integration.NotOwner", hash: 0x842348ae73a4197a) }
        static var integrationOfferActionExpired: String { Localization.translate(key: "WalletUI.Integration.OfferActionExpired", hash: 0xbcda522b469d7402) }
        static var integrationOfferActionInProgress: String { Localization.translate(key: "WalletUI.Integration.OfferActionInProgress", hash: 0x1e6093d1048911ce) }
        static var integrationOfferExpires: String { Localization.translate(key: "WalletUI.Integration.OfferExpires", hash: 0x6048882d390294fb) }
        static func integrationOfferGiftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.OfferGiftConfirmation", hash: 0x3e1cbb92d353e3f7, [p1, p2]) }
        static var integrationOfferRefundNote: String { Localization.translate(key: "WalletUI.Integration.OfferRefundNote", hash: 0xd778a409232737de) }
        static var integrationOfferSent: String { Localization.translate(key: "WalletUI.Integration.OfferSent", hash: 0x21c8fc0e6f559cc6) }
        static var integrationOfferSubmitted: String { Localization.translate(key: "WalletUI.Integration.OfferSubmitted", hash: 0x4709499f0b513032) }
        static var integrationOfferUnavailable: String { Localization.translate(key: "WalletUI.Integration.OfferUnavailable", hash: 0x72bc6038a47bbe53) }
        static var integrationOpenWallet: String { Localization.translate(key: "WalletUI.Integration.OpenWallet", hash: 0x75220a9e97354cb2) }
        static var integrationOpenWalletToContinue: String { Localization.translate(key: "WalletUI.Integration.OpenWalletToContinue", hash: 0xeb0ae55aa06d2645) }
        static var integrationOwnerReceives: String { Localization.translate(key: "WalletUI.Integration.OwnerReceives", hash: 0x13b68f35fead8f3a) }
        static var integrationPaidMessageRequired: String { Localization.translate(key: "WalletUI.Integration.PaidMessageRequired", hash: 0x5a6720a89e90aeb4) }
        static var integrationPrice: String { Localization.translate(key: "WalletUI.Integration.Price", hash: 0x4d763cf0e8268bbc) }
        static var integrationPriceChanged: String { Localization.translate(key: "WalletUI.Integration.PriceChanged", hash: 0xa46ae156ae03f524) }
        static var integrationPriceInvalid: String { Localization.translate(key: "WalletUI.Integration.PriceInvalid", hash: 0x643c3a585646fb8f) }
        static var integrationRecipient: String { Localization.translate(key: "WalletUI.Integration.Recipient", hash: 0x781c24c46af7f04f) }
        static var integrationRefundAfterConfirmation: String { Localization.translate(key: "WalletUI.Integration.RefundAfterConfirmation", hash: 0xfead5b1a550ad312) }
        static func integrationRequiredWalletBalance(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.RequiredWalletBalance", hash: 0x17d5303616da02e5, [p1]) }
        static var integrationSaleActive: String { Localization.translate(key: "WalletUI.Integration.SaleActive", hash: 0xbe5734c0c47abce5) }
        static var integrationSaleContract: String { Localization.translate(key: "WalletUI.Integration.SaleContract", hash: 0x96a16d1cf89aac35) }
        static var integrationSaleInactive: String { Localization.translate(key: "WalletUI.Integration.SaleInactive", hash: 0x9a65cc9d76a52a8a) }
        static var integrationSelfPurchase: String { Localization.translate(key: "WalletUI.Integration.SelfPurchase", hash: 0xb126f649af6d7cd9) }
        static func integrationSellGiftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.SellGiftConfirmation", hash: 0x3cb155b3ff77674c, [p1, p2]) }
        static var integrationSetUpWalletForOffer: String { Localization.translate(key: "WalletUI.Integration.SetUpWalletForOffer", hash: 0xd2c738117d0f52b2) }
        static var integrationSubmissionStatusUnknown: String { Localization.translate(key: "WalletUI.Integration.SubmissionStatusUnknown", hash: 0x82e9b92fbd6556cb) }
        static var integrationSubmittedToWallet: String { Localization.translate(key: "WalletUI.Integration.SubmittedToWallet", hash: 0xf4c12c42faad2d2f) }
        static var integrationTransactionCreationFailed: String { Localization.translate(key: "WalletUI.Integration.TransactionCreationFailed", hash: 0xfc2584690e3bcaf0) }
        static var integrationUnlistSummary: String { Localization.translate(key: "WalletUI.Integration.UnlistSummary", hash: 0x8728df6cf476082b) }
        static func integrationUnlistTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.UnlistTitle", hash: 0x00868e35afe3b517, [p1, p2]) }
        static var integrationUseGramEarnings: String { Localization.translate(key: "WalletUI.Integration.UseGramEarnings", hash: 0xfd1204ab767ce5eb) }
        static var integrationWalletBalanceUpdated: String { Localization.translate(key: "WalletUI.Integration.WalletBalanceUpdated", hash: 0x4683e102945bd20c) }
        static var integrationWalletCreating: String { Localization.translate(key: "WalletUI.Integration.WalletCreating", hash: 0xdc0441bcb6698401) }
        static var integrationWalletMayCoverFee: String { Localization.translate(key: "WalletUI.Integration.WalletMayCoverFee", hash: 0x42967d9e9459e4e3) }
        static var integrationWalletPayment: String { Localization.translate(key: "WalletUI.Integration.WalletPayment", hash: 0xa016933c6ce57ce2) }
        static var integrationWalletTransfer: String { Localization.translate(key: "WalletUI.Integration.WalletTransfer", hash: 0x529de2f662da8421) }
        static var integrationWalletUnavailable: String { Localization.translate(key: "WalletUI.Integration.WalletUnavailable", hash: 0xcf31a939bf48df01) }
        static func integrationWithdrawForFee(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.WithdrawForFee", hash: 0x049a8850ee5b359b, [p1]) }
        static var integrationWithdrawOffer: String { Localization.translate(key: "WalletUI.Integration.WithdrawOffer", hash: 0xe6980401fdf3dbd2) }
        static func integrationWithdrawOfferConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.WithdrawOfferConfirmation", hash: 0xd3162a628d12b90b, [p1, p2]) }
        static var integrationWithdrawalStatusUnknown: String { Localization.translate(key: "WalletUI.Integration.WithdrawalStatusUnknown", hash: 0x5b9b1118204e479d) }
        static var integrationWithdrawalSubmitted: String { Localization.translate(key: "WalletUI.Integration.WithdrawalSubmitted", hash: 0x02769c64b6999608) }
        static var integrationYouReceive: String { Localization.translate(key: "WalletUI.Integration.YouReceive", hash: 0xea939425f022a373) }
        static var integrationYourOffer: String { Localization.translate(key: "WalletUI.Integration.YourOffer", hash: 0x206c314843385d4b) }
    }
}
