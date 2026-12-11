import Foundation
import Localization

enum L {
    enum account {
        static var viewControllerWalletUnavailable: String { Localization.translate(key: "Account.ViewController.WalletUnavailable", hash: 0x45c123103df6c110) }
    }

    enum accountSettings {
        static var stars: String { Localization.translate(key: "AccountSettings.Stars", hash: 0x4064a58f62c9d4d4) }
    }

    enum affilateProgram {
        static var earn: String { Localization.translate(key: "AffilateProgram.Earn", hash: 0xb5f5669c576e1bab) }
        static var earnInfo: String { Localization.translate(key: "AffilateProgram.Earn.Info", hash: 0xebba41f3764c70e5) }
    }

    enum auction {
        static var errorNotExists: String { Localization.translate(key: "Auction.Error.NotExists", hash: 0x3f0731a705f1d354) }
    }

    enum birthday {
        static var addYourBirthday: String { Localization.translate(key: "Birthday.AddYourBirthday", hash: 0xf318b871684e3e11) }
        static var separatorToday: String { Localization.translate(key: "Birthday.Separator.Today", hash: 0xcd46374e753bc944) }
        static var separatorTomorrow: String { Localization.translate(key: "Birthday.Separator.Tomorrow", hash: 0xa07675f956fc6850) }
        static var separatorYesterday: String { Localization.translate(key: "Birthday.Separator.Yesterday", hash: 0x90fe657551c452e7) }
    }

    enum chat {
        static var openMessageNotExist: String { Localization.translate(key: "Chat.Open.MessageNotExist", hash: 0x7255546afa46b759) }
        static var serviceGiftRibbonGift: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Gift", hash: 0xfa0863e2e7a9e2c0) }
        static var serviceGiftView: String { Localization.translate(key: "Chat.Service.Gift.View", hash: 0x392ae5f189c7617e) }
        static var serviceOfferExpired: String { Localization.translate(key: "Chat.Service.Offer.Expired", hash: 0x6d8c58b96f2832da) }
        static var serviceOfferRejected: String { Localization.translate(key: "Chat.Service.Offer.Rejected", hash: 0x11ae05746bbeb64e) }
        static func servicePremiumGiftSent(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PremiumGift.Sent", hash: 0x9d11ff34e7c563c9, [p1, p2]) }
        static func servicePremiumGiftSentChannel(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.PremiumGift.Sent.Channel", hash: 0xa3668d3c60da0fe6, [p1, p2, p3]) }
        static func serviceStarGiftFrom(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.From", hash: 0x61e7ec7f6113228a, [p1]) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
        static var contextPin: String { Localization.translate(key: "ChatList.Context.Pin", hash: 0xa6c9afe024ff50e6) }
        static var contextUnpin: String { Localization.translate(key: "ChatList.Context.Unpin", hash: 0xc341becbcf34818c) }
        static var upcomingAuction: String { Localization.translate(key: "ChatList.UpcomingAuction", hash: 0x4a422a2e1a13d86e) }
    }

    enum chatTheme {
        static func uniqueGiftReplaceConfirm(_ p1: String) -> String { Localization.translate(key: "ChatTheme.UniqueGift.Replace.Confirm", hash: 0xb29f1f06951b8ae3, [p1]) }
        static var uniqueGiftReplaceTitle: String { Localization.translate(key: "ChatTheme.UniqueGift.Replace.Title", hash: 0xa33217fe57ba0aac) }
    }

    enum checkout {
        static var errorInvoiceAlreadyPaid: String { Localization.translate(key: "Checkout.ErrorInvoiceAlreadyPaid", hash: 0xc58701b7c88a091c) }
        static var errorPaymentFailed: String { Localization.translate(key: "Checkout.ErrorPaymentFailed", hash: 0x50a4238577427f0f) }
        static var errorPrecheckoutFailed: String { Localization.translate(key: "Checkout.ErrorPrecheckoutFailed", hash: 0xcc78bec02ca2b541) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum exampleApps {
        static var header: String { Localization.translate(key: "ExampleApps.Header", hash: 0x10bb9ce7759da8a3) }
        static var title: String { Localization.translate(key: "ExampleApps.Title", hash: 0xfee85e9f033fd820) }
    }

    enum fragment {
        static var adsInfoOK: String { Localization.translate(key: "Fragment.AdsInfo.OK", hash: 0x6d819e0ae30f9e76) }
        static var starAmountPlaceholder: String { Localization.translate(key: "Fragment.Star.AmountPlaceholder", hash: 0x3953440ffee06148) }
        static var starWithdraw: String { Localization.translate(key: "Fragment.Star.Withdraw", hash: 0x2d73808f3b4005a5) }
        static var tonAddFundsLink: String { Localization.translate(key: "Fragment.Ton.AddFunds.Link", hash: 0xa002ddb5a4215c30) }
    }

    enum fragmentGift {
        static func priceAllowedPrice(_ p1: String, _ p2: String) -> String { Localization.translate(key: "FragmentGift.Price.AllowedPrice", hash: 0xdebaba8f290f6c45, [p1, p2]) }
        static var priceListOnFragment: String { Localization.translate(key: "FragmentGift.Price.ListOnFragment", hash: 0x0a3af9a9621bfd3c) }
        static var pricePriceInTON: String { Localization.translate(key: "FragmentGift.Price.PriceInTON", hash: 0x735003f8d3645bc3) }
    }

    enum gift {
        static var contextHide: String { Localization.translate(key: "Gift.Context.Hide", hash: 0xa29a0e06f114fd7f) }
        static var contextMenuSetAsTheme: String { Localization.translate(key: "Gift.ContextMenu.SetAsTheme", hash: 0x29c42ef41a9ff4d2) }
        static var contextShow: String { Localization.translate(key: "Gift.Context.Show", hash: 0xd2da51cae101eca6) }
        static var contextTakeOff: String { Localization.translate(key: "Gift.Context.TakeOff", hash: 0x5cac0894d32cb59a) }
        static var contextTransfer: String { Localization.translate(key: "Gift.Context.Transfer", hash: 0x5061acd14b1a309d) }
        static var contextWear: String { Localization.translate(key: "Gift.Context.Wear", hash: 0x4c42f15c95569cca) }
        static var deleteSuccess: String { Localization.translate(key: "Gift.Delete.Success", hash: 0xe80cdcb8297aab9e) }
        static var deleteText: String { Localization.translate(key: "Gift.Delete.Text", hash: 0x8520615e4087096c) }
        static var deleteTitle: String { Localization.translate(key: "Gift.Delete.Title", hash: 0x5d0784ba21f5e6c4) }
        static var marketAllListings: String { Localization.translate(key: "Gift.Market.AllListings", hash: 0x8701350cff0914ab) }
        static func marketCollectionsLimit(_ p1: Int) -> String { Localization.translate(key: "Gift.Market.CollectionsLimit", hash: 0xa7898b1405a709f8, [p1]) }
        static func marketOnSale(_ p1: String) -> String { Localization.translate(key: "Gift.Market.OnSale", hash: 0x8e8da6d772bacd81, [p1]) }
        static var marketRecent: String { Localization.translate(key: "Gift.Market.Recent", hash: 0x07a24c184ebf582f) }
        static var marketSearch: String { Localization.translate(key: "Gift.Market.Search", hash: 0xd944d3cf811dced3) }
        static var marketShowResults: String { Localization.translate(key: "Gift.Market.ShowResults", hash: 0x43c96e3e1f5e9c60) }
        static var marketSortNewest: String { Localization.translate(key: "Gift.Market.Sort.Newest", hash: 0xd1b327ad59de4b59) }
        static var marketSortNumber: String { Localization.translate(key: "Gift.Market.Sort.Number", hash: 0x557ff1b20af1dad8) }
        static var marketSortPriceAscending: String { Localization.translate(key: "Gift.Market.Sort.PriceAscending", hash: 0x23dec67403a52a4c) }
        static var marketSortPriceDescending: String { Localization.translate(key: "Gift.Market.Sort.PriceDescending", hash: 0x9f7f5e2e4e2ee731) }
        static var marketStarsOnly: String { Localization.translate(key: "Gift.Market.StarsOnly", hash: 0xec4486252d9d9967) }
        static var marketTitle: String { Localization.translate(key: "Gift.Market.Title", hash: 0x8da32217905f5274) }
        static var marketplaceAttrPrice: String { Localization.translate(key: "Gift.Marketplace.Attr.Price", hash: 0xcb1e594c6fe58152) }
        static var marketplaceEmptyFilters: String { Localization.translate(key: "Gift.Marketplace.EmptyFilters", hash: 0xca186635c10d43b1) }
        static var marketplaceEmptyFiltersClear: String { Localization.translate(key: "Gift.Marketplace.EmptyFilters.Clear", hash: 0x56e0091302919c36) }
        static var marketplaceSelectAll: String { Localization.translate(key: "Gift.Marketplace.SelectAll", hash: 0xfe1936a3531ea785) }
        static func notAccepting(_ p1: String) -> String { Localization.translate(key: "Gift.NotAccepting", hash: 0x4dd6de7cf6d89886, [p1]) }
        static var optionsGiftBuyLimitReached: String { Localization.translate(key: "Gift.Options.Gift.BuyLimitReached", hash: 0xad821925a9ad8fe7) }
        static var optionsGiftSelfText: String { Localization.translate(key: "Gift.Options.GiftSelf.Text", hash: 0xa03f369c755b3f1f) }
        static func premiumHeader(_ p1: String) -> String { Localization.translate(key: "Gift.Premium.Header", hash: 0x781c5a7d7538985c, [p1]) }
        static func premiumPayOrStars(_ p1: String) -> String { Localization.translate(key: "Gift.Premium.PayOrStars", hash: 0x099e6446bb8978af, [p1]) }
        static func premiumPayWith(_ p1: String) -> String { Localization.translate(key: "Gift.Premium.PayWith", hash: 0xef99110f5c69012f, [p1]) }
        static func premiumPreviewInfo(_ p1: String) -> String { Localization.translate(key: "Gift.Premium.PreviewInfo", hash: 0x192b017ba78e5e77, [p1]) }
        static var premiumText: String { Localization.translate(key: "Gift.Premium.Text", hash: 0x750b15717d71469f) }
        static func premiumYourBalance(_ p1: String) -> String { Localization.translate(key: "Gift.Premium.YourBalance", hash: 0xbc931fa9c75d5d30, [p1]) }
        static var resale: String { Localization.translate(key: "Gift.Resale", hash: 0x256c55dc5d99d9a5) }
        static var resalePriceUpdate: String { Localization.translate(key: "Gift.Resale.PriceUpdate", hash: 0xc82a81f7bf86f0a6) }
        static var resaleSetSuccess: String { Localization.translate(key: "Gift.Resale.SetSuccess", hash: 0x948edeb405116353) }
        static func resaleUnavailableText(_ p1: String) -> String { Localization.translate(key: "Gift.Resale.Unavailable.Text", hash: 0xc0d6b5b4c88145be, [p1]) }
        static var resaleUnavailableTitle: String { Localization.translate(key: "Gift.Resale.Unavailable.Title", hash: 0xd8b68a3f0670e7fb) }
        static var sale: String { Localization.translate(key: "Gift.Sale", hash: 0x24b0638535ed3dca) }
        static func sellConfirmText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Gift.Sell.Confirm.Text", hash: 0xd3267d3bc652ed30, [p1, p2]) }
        static var sellConfirmTitle: String { Localization.translate(key: "Gift.Sell.Confirm.Title", hash: 0x8d37a6d6deaed5ce) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
        static func sendErrorLimitReached(_ p1: Int) -> String { Localization.translate(key: "Gift.Send.Error.LimitReached_other", pluralHashes: .init(zeroHolder: 0xd501f5c70dacdc4e, zero: 0x475700d7e1733f38, one: 0x5925269c325ecf5f, two: 0xfcc33239d9a9c60c, few: 0x0d8041f42ad937c1, many: 0x2e6920ee82b38bad, other: 0x7cd56d0f4f6fe5cf), [p1]) }
        static var sendSelfHideMyNameInfo: String { Localization.translate(key: "Gift.SendSelf.HideMyName.Info", hash: 0x6fa0181db8a4a216) }
        static func sendUpgrade(_ p1: String) -> String { Localization.translate(key: "Gift.Send.Upgrade", hash: 0x484d679d16b1530e, [p1]) }
        static func sendUpgradeInfo(_ p1: String) -> String { Localization.translate(key: "Gift.Send.Upgrade.Info", hash: 0xf9c1ed3462fd1bb6, [p1]) }
        static var soldOut: String { Localization.translate(key: "Gift.SoldOut", hash: 0x0410b7ffe8ef3c7b) }
        static var soldOutError: String { Localization.translate(key: "Gift.SoldOut.Error", hash: 0x8fbba32b7282abd3) }
        static var tooltipPinned: String { Localization.translate(key: "Gift.Tooltip.Pinned", hash: 0x861ea3208c143b82) }
        static var tooltipUnpinned: String { Localization.translate(key: "Gift.Tooltip.Unpinned", hash: 0x2ed01c6306d63c33) }
        static func transferConfirmationText(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Gift.Transfer.Confirmation.Text", hash: 0xae2f05a9e06bd887, [p1, p2, p3]) }
        static func transferConfirmationTextFree(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Gift.Transfer.Confirmation.TextFree", hash: 0x2ea1f8d86b379c5e, [p1, p2]) }
        static var transferConfirmationTitle: String { Localization.translate(key: "Gift.Transfer.Confirmation.Title", hash: 0x422542499e773ff1) }
        static var transferConfirmationTransfer: String { Localization.translate(key: "Gift.Transfer.Confirmation.Transfer", hash: 0x9d5e1e9e0fbc3480) }
        static var transferConfirmationTransferFree: String { Localization.translate(key: "Gift.Transfer.Confirmation.TransferFree", hash: 0x5e17b7a638ddb4bf) }
        static var transferControllerFrequentContacts: String { Localization.translate(key: "Gift.TransferController.FrequentContacts", hash: 0x4b6be052da328f42) }
        static var transferControllerTitle: String { Localization.translate(key: "Gift.TransferController.Title", hash: 0x8ae1c61726cb2180) }
        static var transferMoveToGifts: String { Localization.translate(key: "Gift.Transfer.MoveToGifts", hash: 0x4cd76fc32b983cd5) }
        static func transferSendUnlocks(_ p1: String) -> String { Localization.translate(key: "Gift.Transfer.SendUnlocks", hash: 0xf562b22c4810b43f, [p1]) }
        static func transferUnavailableText(_ p1: String) -> String { Localization.translate(key: "Gift.Transfer.Unavailable.Text", hash: 0x5ee3378ba37fa130, [p1]) }
        static var transferUnavailableTitle: String { Localization.translate(key: "Gift.Transfer.Unavailable.Title", hash: 0x894b62eceec14a5d) }
        static func transferUnlockPendingText(_ p1: String) -> String { Localization.translate(key: "Gift.Transfer.UnlockPending.Text", hash: 0x02fddf822b11fd6c, [p1]) }
        static var transferUnlockPendingTitle: String { Localization.translate(key: "Gift.Transfer.UnlockPending.Title", hash: 0xc373d7af2158e1cb) }
        static var unavailable: String { Localization.translate(key: "Gift.Unavailable", hash: 0x60d35071374e6cb8) }
        static var uniqueBackdrop: String { Localization.translate(key: "Gift.Unique.Backdrop", hash: 0xbe76dfb54d867161) }
        static var uniqueModel: String { Localization.translate(key: "Gift.Unique.Model", hash: 0x5f3c1181504b1f2f) }
        static var uniqueNeedsPremium: String { Localization.translate(key: "Gift.Unique.Needs.Premium", hash: 0x7e6c234ec7945daa) }
        static func uniqueOriginalInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Gift.Unique.OriginalInfo", hash: 0xfc29f8eed3f273e8, [p1, p2]) }
        static func uniqueOriginalInfoSender(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Gift.Unique.OriginalInfoSender", hash: 0xac21ec49bbc01644, [p1, p2, p3]) }
        static func uniqueOriginalInfoSenderWithText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Gift.Unique.OriginalInfoSenderWithText", hash: 0x3993fe3776f4f668, [p1, p2, p3, p4]) }
        static func uniqueOriginalInfoWithText(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Gift.Unique.OriginalInfoWithText", hash: 0x5d5595d1cb456b10, [p1, p2, p3]) }
        static var uniqueOwner: String { Localization.translate(key: "Gift.Unique.Owner", hash: 0xfe4cdc0e292ebb32) }
        static var uniqueRarityEpic: String { Localization.translate(key: "Gift.Unique.Rarity.Epic", hash: 0xbc3c792b270442b4) }
        static var uniqueRarityLegendary: String { Localization.translate(key: "Gift.Unique.Rarity.Legendary", hash: 0x532114d6dae0c6fb) }
        static var uniqueRarityRare: String { Localization.translate(key: "Gift.Unique.Rarity.Rare", hash: 0x293f34944902c812) }
        static var uniqueRarityUncommon: String { Localization.translate(key: "Gift.Unique.Rarity.Uncommon", hash: 0xff26cbff66734b9e) }
        static var uniqueSymbol: String { Localization.translate(key: "Gift.Unique.Symbol", hash: 0xda0d82a80ae5dad2) }
        static var uniqueTelegram: String { Localization.translate(key: "Gift.Unique.Telegram", hash: 0x6299f6a192b442e5) }
        static var uniqueTransfer: String { Localization.translate(key: "Gift.Unique.Transfer", hash: 0xb0e40170840ae50f) }
        static var unlistConfirmOk: String { Localization.translate(key: "Gift.Unlist.Confirm.Ok", hash: 0xf738f70779a0e76c) }
        static var unlistConfirmText: String { Localization.translate(key: "Gift.Unlist.Confirm.Text", hash: 0xf63e566ce342323c) }
        static var unlistConfirmTitle: String { Localization.translate(key: "Gift.Unlist.Confirm.Title", hash: 0xbfccadf67341f68e) }
        static var upgradeAddName: String { Localization.translate(key: "Gift.Upgrade.AddName", hash: 0x9caa895584f82adb) }
        static var upgradeAddNameAndComment: String { Localization.translate(key: "Gift.Upgrade.AddNameAndComment", hash: 0x2d786e93316a64a2) }
        static var upgradeConfirm: String { Localization.translate(key: "Gift.Upgrade.Confirm", hash: 0x3c053e55414ad477) }
        static var upgradeDescription: String { Localization.translate(key: "Gift.Upgrade.Description", hash: 0x85ffe49312b63f66) }
        static func upgradeIncludeDescription(_ p1: String) -> String { Localization.translate(key: "Gift.Upgrade.IncludeDescription", hash: 0x181f5d226e07606b, [p1]) }
        static var upgradeIncludeTitle: String { Localization.translate(key: "Gift.Upgrade.IncludeTitle", hash: 0x57724277867dc630) }
        static func upgradePay(_ p1: String) -> String { Localization.translate(key: "Gift.Upgrade.Pay", hash: 0x1e434133d87120f3, [p1]) }
        static var upgradeTitle: String { Localization.translate(key: "Gift.Upgrade.Title", hash: 0x2b092909bc4fe941) }
        static var upgradeTradableTitle: String { Localization.translate(key: "Gift.Upgrade.Tradable.Title", hash: 0x3ef4bbdcaedda7e7) }
        static var upgradeTransferableDescription: String { Localization.translate(key: "Gift.Upgrade.Transferable.Description", hash: 0xa85085846eb56eab) }
        static var upgradeTransferableIncludeDescription: String { Localization.translate(key: "Gift.Upgrade.Transferable.IncludeDescription", hash: 0x115f44ffbcfd4972) }
        static var upgradeTransferableTitle: String { Localization.translate(key: "Gift.Upgrade.Transferable.Title", hash: 0xd9089b5523decc11) }
        static var upgradeUniqueDescription: String { Localization.translate(key: "Gift.Upgrade.Unique.Description", hash: 0x998a5f1d4469885a) }
        static var upgradeUniqueIncludeDescription: String { Localization.translate(key: "Gift.Upgrade.Unique.IncludeDescription", hash: 0x0f147e271b181e5f) }
        static var upgradeUniqueTitle: String { Localization.translate(key: "Gift.Upgrade.Unique.Title", hash: 0x48557b3de6932de8) }
        static var upgradeUpgrade: String { Localization.translate(key: "Gift.Upgrade.Upgrade", hash: 0x7342097b6b0e2ed9) }
        static var viewContextDelete: String { Localization.translate(key: "Gift.View.Context.Delete", hash: 0xf2c6d2e449cab556) }
        static var viewContextHideFromProfile: String { Localization.translate(key: "Gift.View.Context.HideFromProfile", hash: 0x7bdc545cd65b4429) }
        static var viewContextShowOnProfile: String { Localization.translate(key: "Gift.View.Context.ShowOnProfile", hash: 0xb3379cc6b4c46c7d) }
        static func viewKeepOrConvertDescriptionChannel(_ p1: String) -> String { Localization.translate(key: "Gift.View.KeepOrConvertDescription.Channel", hash: 0xf394a977bc7e91b9, [p1]) }
        static func viewKeepUpgradeOrConvertDescriptionChannel(_ p1: String) -> String { Localization.translate(key: "Gift.View.KeepUpgradeOrConvertDescription.Channel", hash: 0x750b7f1b4a006bb3, [p1]) }
        static var viewStatus: String { Localization.translate(key: "Gift.View.Status", hash: 0xc258e1af3037e261) }
        static var viewStatusNonUnique: String { Localization.translate(key: "Gift.View.Status.NonUnique", hash: 0x057ff06448a7df29) }
        static var wearBadgeText: String { Localization.translate(key: "Gift.Wear.Badge.Text", hash: 0x70d5c5e35689ef78) }
        static var wearBadgeTitle: String { Localization.translate(key: "Gift.Wear.Badge.Title", hash: 0xc6f40b9a996792e6) }
        static var wearDesignText: String { Localization.translate(key: "Gift.Wear.Design.Text", hash: 0x17363b7210c2db75) }
        static var wearDesignTitle: String { Localization.translate(key: "Gift.Wear.Design.Title", hash: 0xcab9ec9db41c7e9a) }
        static var wearProofText: String { Localization.translate(key: "Gift.Wear.Proof.Text", hash: 0xf6c15d8f8c169133) }
        static var wearProofTitle: String { Localization.translate(key: "Gift.Wear.Proof.Title", hash: 0xfd3e4ea7c224b720) }
        static var wearStart: String { Localization.translate(key: "Gift.Wear.Start", hash: 0xf062e213754107ba) }
        static var withdrawTitle: String { Localization.translate(key: "Gift.Withdraw.Title", hash: 0xe77791cb2bcb966e) }
    }

    enum gifting {
        static var myGifts: String { Localization.translate(key: "Gifting.MyGifts", hash: 0x481a626ac6931bee) }
        static func premWithStarsConfirmInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Gifting.PremWithStars.Confirm.Info", hash: 0x9b94cced2a31f846, [p1, p2]) }
        static var premWithStarsConfirmTitle: String { Localization.translate(key: "Gifting.PremWithStars.Confirm.Title", hash: 0x56cbb6a136760194) }
        static func premiumInfo(_ p1: String) -> String { Localization.translate(key: "Gifting.Premium.Info", hash: 0x91cad6541a9761b1, [p1]) }
        static var premiumTitle: String { Localization.translate(key: "Gifting.Premium.Title", hash: 0x82ef9a10bf7fb53c) }
        static var starGiftAll: String { Localization.translate(key: "Gifting.StarGift.All", hash: 0x0925437e4a018cd9) }
        static func starGiftBadgeRemaining(_ p1: Int) -> String { Localization.translate(key: "Gifting.StarGift.Badge.Remaining_other", pluralHashes: .init(zeroHolder: 0xfb808cbde33a7634, zero: 0xf97986f72d27ed9a, one: 0x564e41ed65f4c7d0, two: 0x0a5d530583139dbb, few: 0x7affd09a09c0c9f1, many: 0x493a18855c418824, other: 0x191809ffb1b61f3e), [p1]) }
        static func starGiftInfo(_ p1: String) -> String { Localization.translate(key: "Gifting.StarGift.Info", hash: 0xa7d84f6300e11169, [p1]) }
        static var starGiftInfoCollectibles: String { Localization.translate(key: "Gifting.StarGift.Info.Collectibles", hash: 0x3faf9ab611fce551) }
        static var starGiftLabelCollectibles: String { Localization.translate(key: "Gifting.StarGift.Label.Collectibles", hash: 0x53e070e03f18dfaa) }
        static var starGiftLimited: String { Localization.translate(key: "Gifting.StarGift.Limited", hash: 0x0d6064ebe6622b3c) }
        static var starGiftTitleBuy: String { Localization.translate(key: "Gifting.StarGift.Title.Buy", hash: 0x0461a49ec9e5d201) }
        static var starGiftTitleSend: String { Localization.translate(key: "Gifting.StarGift.Title.Send", hash: 0x7cf5fa5f296b7e99) }
        static var title: String { Localization.translate(key: "Gifting.Title", hash: 0x5e52c40a7aff4cb6) }
    }

    enum giftingController {
        static var giftLocked: String { Localization.translate(key: "GiftingController.GiftLocked", hash: 0xcd3c5a9eb2c9cfc5) }
    }

    enum giveaway {
        static func paymentOptionsMonths(_ p1: Int) -> String { Localization.translate(key: "Giveaway.PaymentOptions.Months", hash: 0x9cf1da7832639aef, [p1]) }
        static var paymentOptionsYear: String { Localization.translate(key: "Giveaway.PaymentOptions.Year", hash: 0x590b9c406b245209) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum message {
        static var contextPin: String { Localization.translate(key: "Message.Context.Pin", hash: 0xcda5d2986dc8b6ce) }
        static var contextUnpin: String { Localization.translate(key: "Message.Context.Unpin", hash: 0x13ef4fb4aa5339d4) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var reset: String { Localization.translate(key: "Modal.Reset", hash: 0xb4eb4842bfdcd329) }
        static var share: String { Localization.translate(key: "Modal.Share", hash: 0xf70fa54a581bb2f4) }
        static var yes: String { Localization.translate(key: "Modal.Yes", hash: 0xadcb56e3dab8a06a) }
    }

    enum monetization {
        static var introUnderstood: String { Localization.translate(key: "Monetization.Intro.Understood", hash: 0x36d9154435c6247c) }
        static var overviewAvailable: String { Localization.translate(key: "Monetization.Overview.Available", hash: 0x3660c9c0570d6440) }
        static var overviewTitle: String { Localization.translate(key: "Monetization.OverviewTitle", hash: 0xed8f0181da804b53) }
        static var overviewTotal: String { Localization.translate(key: "Monetization.Overview.Total", hash: 0xe4c0cad30db53929) }
        static var transactionFailed: String { Localization.translate(key: "Monetization.Transaction.Failed", hash: 0x511229f0c2ba6ad2) }
        static var transactionPending: String { Localization.translate(key: "Monetization.Transaction.Pending", hash: 0xa1096e8b67940f33) }
        static var withdrawEnterPasswordText: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Text", hash: 0x04eb5ae53eeca11c) }
        static var withdrawEnterPasswordTitle: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Title", hash: 0xc50164f619dee3cc) }
        static var withdrawErrorText: String { Localization.translate(key: "Monetization.Withdraw.Error.Text", hash: 0x9d41ebd7395a37d9) }
    }

    enum notification {
        static var starGiftSelfTitle: String { Localization.translate(key: "Notification.StarGift.Self.Title", hash: 0x813a22d7f5c06230) }
        static func starsGiftSelfBought(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Self.Bought", hash: 0x45be32a720dd25b9, [p1]) }
        static var starsGiftSubtitleSelf: String { Localization.translate(key: "Notification.StarsGift.Subtitle.Self", hash: 0x6993728a02bf55c8) }
    }

    enum payments {
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var reportStory: String { Localization.translate(key: "Peer.ReportStory", hash: 0xee11e438f93230e7) }
        static var statusOnline: String { Localization.translate(key: "Peer.Status.online", hash: 0x4c12952407fac4c9) }
    }

    enum peerInfo {
        static var giftsChannelNotify: String { Localization.translate(key: "PeerInfo.Gifts.ChannelNotify", hash: 0x99896fc5246bc3b8) }
        static var giftsChannelNotifyDisabledTooltip: String { Localization.translate(key: "PeerInfo.Gifts.ChannelNotifyDisabledTooltip", hash: 0xdae502a6f5c3ae7a) }
        static var giftsChannelNotifyTooltip: String { Localization.translate(key: "PeerInfo.Gifts.ChannelNotifyTooltip", hash: 0xda7195723e715da8) }
        static var giftsDisplayed: String { Localization.translate(key: "PeerInfo.Gifts.Displayed", hash: 0x6428336afa2f58ab) }
        static var giftsHidden: String { Localization.translate(key: "PeerInfo.Gifts.Hidden", hash: 0x735d81b7e81bf185) }
        static var giftsLimited: String { Localization.translate(key: "PeerInfo.Gifts.Limited", hash: 0xd0031efe3a5cec46) }
        static var giftsSortByDate: String { Localization.translate(key: "PeerInfo.Gifts.SortByDate", hash: 0x2f7ee83c693eebc7) }
        static var giftsSortByValue: String { Localization.translate(key: "PeerInfo.Gifts.SortByValue", hash: 0xab79cecbc90e00c9) }
        static var giftsUnique: String { Localization.translate(key: "PeerInfo.Gifts.Unique", hash: 0xc7e6f049aeed752b) }
        static var giftsUnlimited: String { Localization.translate(key: "PeerInfo.Gifts.Unlimited", hash: 0x4cd756281262a96d) }
    }

    enum peerMedia {
        static var giftsCollectionAdd: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Add", hash: 0xa93fb729c3ed4753) }
        static func giftsCollectionAlertAdded(_ p1: String) -> String { Localization.translate(key: "PeerMedia.Gifts.Collection.Alert.Added", hash: 0xecd52d37b44027b7, [p1]) }
        static func giftsCollectionAlertRemoved(_ p1: String) -> String { Localization.translate(key: "PeerMedia.Gifts.Collection.Alert.Removed", hash: 0xfdd083f14e48072a, [p1]) }
        static var giftsCollectionAll: String { Localization.translate(key: "PeerMedia.Gifts.Collection.All", hash: 0x22842b8d96380b5e) }
        static var giftsCollectionContextAddCollection: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.AddCollection", hash: 0xf711d72edcf28706) }
        static var giftsCollectionContextAddGifts: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.AddGifts", hash: 0x6c0bfb269ee206f3) }
        static var giftsCollectionContextAddToCollection: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.AddToCollection", hash: 0xf7c363ebd2fb71b2) }
        static var giftsCollectionContextDelete: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.Delete", hash: 0x9dae40eb7f72c85f) }
        static func giftsCollectionContextDeleteConfirm(_ p1: String) -> String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.Delete.Confirm", hash: 0x12d907f49fada3fd, [p1]) }
        static var giftsCollectionContextNewCollection: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.NewCollection", hash: 0x2f6bccf1db61bffd) }
        static var giftsCollectionContextRename: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Context.Rename", hash: 0x7c98315363c201b4) }
        static var giftsCollectionEmptyAction: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Empty.Action", hash: 0xd786cc4b18a59f95) }
        static var giftsCollectionEmptyHeader: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Empty.Header", hash: 0x052e202ceb9896ca) }
        static var giftsCollectionEmptyText: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Empty.Text", hash: 0x9732df0d787d7d35) }
        static var giftsCollectionNewInfo: String { Localization.translate(key: "PeerMedia.Gifts.Collection.New.Info", hash: 0x8ea1415874f2ee81) }
        static var giftsCollectionNewOk: String { Localization.translate(key: "PeerMedia.Gifts.Collection.New.Ok", hash: 0x9badd7185c3e6dfe) }
        static var giftsCollectionNewPlaceholder: String { Localization.translate(key: "PeerMedia.Gifts.Collection.New.Placeholder", hash: 0x7efe3393339e67bc) }
        static var giftsCollectionNewTitle: String { Localization.translate(key: "PeerMedia.Gifts.Collection.New.Title", hash: 0x67fc381659128ff1) }
        static var giftsCollectionPanelAddGifts: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Panel.AddGifts", hash: 0x80766db1f5a7daf5) }
        static var giftsCollectionUpdateInfo: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Update.Info", hash: 0x56ecf8e46f5194fd) }
        static var giftsCollectionUpdateOk: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Update.Ok", hash: 0x6401c6f751d0f508) }
        static var giftsCollectionUpdatePlaceholder: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Update.Placeholder", hash: 0x67d9a472159291d3) }
        static var giftsCollectionUpdateTitle: String { Localization.translate(key: "PeerMedia.Gifts.Collection.Update.Title", hash: 0x075715644014e051) }
    }

    enum premium {
        static var boardingAppStoreCancelled: String { Localization.translate(key: "Premium.Boarding.AppStore.Cancelled", hash: 0x50fffec36ff05439) }
        static var boardingAvatarInfo: String { Localization.translate(key: "Premium.Boarding.Avatar.Info", hash: 0xfdba0149de36c5e4) }
        static var boardingAvatarTitle: String { Localization.translate(key: "Premium.Boarding.Avatar.Title", hash: 0xbbc6beeb96922ac2) }
        static var boardingBadgeInfo: String { Localization.translate(key: "Premium.Boarding.Badge.Info", hash: 0x32955799c9e46c08) }
        static var boardingBadgeTitle: String { Localization.translate(key: "Premium.Boarding.Badge.Title", hash: 0xeb678d487fb0af45) }
        static var boardingChatsInfo: String { Localization.translate(key: "Premium.Boarding.Chats.Info", hash: 0x7c336b9f4f204084) }
        static var boardingChatsTitle: String { Localization.translate(key: "Premium.Boarding.Chats.Title", hash: 0xd25dd5aa8a2764d4) }
        static var boardingColorsInfo: String { Localization.translate(key: "Premium.Boarding.Colors.Info", hash: 0xb889bf83471320f8) }
        static var boardingColorsTitle: String { Localization.translate(key: "Premium.Boarding.Colors.Title", hash: 0xa5b04aebf911dae3) }
        static func boardingDoubleInfo(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Premium.Boarding.Double.Info", hash: 0x76a1e0aa35b68f8d, [p1, p2, p3, p4]) }
        static var boardingDoubleTitle: String { Localization.translate(key: "Premium.Boarding.Double.Title", hash: 0x80823fb13d167783) }
        static var boardingDownloadInfo: String { Localization.translate(key: "Premium.Boarding.Download.Info", hash: 0xe9da53765b0d4635) }
        static var boardingDownloadTitle: String { Localization.translate(key: "Premium.Boarding.Download.Title", hash: 0xd646f61e252608dd) }
        static var boardingEmojiInfo: String { Localization.translate(key: "Premium.Boarding.Emoji.Info", hash: 0x8b459fa375843edb) }
        static var boardingEmojiTitle: String { Localization.translate(key: "Premium.Boarding.Emoji.Title", hash: 0xa481a1dd5fce8c9c) }
        static func boardingFileSizeInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.FileSize.Info", hash: 0x49dbb0e11f59b49a, [p1]) }
        static var boardingFileSizeTitle: String { Localization.translate(key: "Premium.Boarding.FileSize.Title", hash: 0x31a13b7efc5407de) }
        static var boardingLastSeenInfo: String { Localization.translate(key: "Premium.Boarding.LastSeen.Info", hash: 0x15144d0b1ba85c1a) }
        static var boardingLastSeenTitle: String { Localization.translate(key: "Premium.Boarding.LastSeen.Title", hash: 0xb0621d57080caca6) }
        static var boardingMessagePrivacyInfo: String { Localization.translate(key: "Premium.Boarding.MessagePrivacy.Info", hash: 0xd3fbf4c05138a95c) }
        static var boardingMessagePrivacyTitle: String { Localization.translate(key: "Premium.Boarding.MessagePrivacy.Title", hash: 0x12031323690f9a24) }
        static var boardingNoAdsInfo: String { Localization.translate(key: "Premium.Boarding.NoAds.Info", hash: 0xdbb16d4265ba82c4) }
        static var boardingNoAdsTitle: String { Localization.translate(key: "Premium.Boarding.NoAds.Title", hash: 0xdbcd6dc067486c5f) }
        static var boardingReactionsNewInfo: String { Localization.translate(key: "Premium.Boarding.ReactionsNew.Info", hash: 0x5c5af3bd1482cc31) }
        static var boardingReactionsNewTitle: String { Localization.translate(key: "Premium.Boarding.ReactionsNew.Title", hash: 0xd2233aa3ee773a43) }
        static var boardingSavedTagsInfo: String { Localization.translate(key: "Premium.Boarding.SavedTags.Info", hash: 0xc0a92bd3fd89080d) }
        static var boardingSavedTagsTitle: String { Localization.translate(key: "Premium.Boarding.SavedTags.Title", hash: 0x9eea07e014cd3c84) }
        static var boardingStatusInfo: String { Localization.translate(key: "Premium.Boarding.Status.Info", hash: 0xbaded7f15c302061) }
        static var boardingStatusTitle: String { Localization.translate(key: "Premium.Boarding.Status.Title", hash: 0xfa3ec4d5657dca5b) }
        static var boardingStickersInfo: String { Localization.translate(key: "Premium.Boarding.Stickers.Info", hash: 0x136f6a20cdaf0594) }
        static var boardingStickersTitle: String { Localization.translate(key: "Premium.Boarding.Stickers.Title", hash: 0xaa1a94d430863ce6) }
        static var boardingStoriesInfo: String { Localization.translate(key: "Premium.Boarding.Stories.Info", hash: 0xf63aef5d2652ef60) }
        static var boardingStoriesTitle: String { Localization.translate(key: "Premium.Boarding.Stories.Title", hash: 0xf722ad9cc80e15fd) }
        static var boardingTranslateInfo: String { Localization.translate(key: "Premium.Boarding.Translate.Info", hash: 0x439745c85cbde7a0) }
        static var boardingTranslateTitle: String { Localization.translate(key: "Premium.Boarding.Translate.Title", hash: 0xdef4cde65fecf3c8) }
        static var boardingVoiceInfo: String { Localization.translate(key: "Premium.Boarding.Voice.Info", hash: 0xd6602720db767744) }
        static var boardingVoiceTitle: String { Localization.translate(key: "Premium.Boarding.Voice.Title", hash: 0x5738563d977b7b35) }
        static var boardingWallpapersInfo: String { Localization.translate(key: "Premium.Boarding.Wallpapers.Info", hash: 0x8fb8d8d9d51c1219) }
        static var boardingWallpapersTitle: String { Localization.translate(key: "Premium.Boarding.Wallpapers.Title", hash: 0xaac8b3b3927ef3e9) }
        static var giftContactSelectionBuySelf: String { Localization.translate(key: "Premium.Gift.ContactSelection.BuySelf", hash: 0x600d78560e56c305) }
        static var giftContactSelectionThisIsYou: String { Localization.translate(key: "Premium.Gift.ContactSelection.ThisIsYou", hash: 0x99c3f2cc16d38aaf) }
        static func giftGetAccessMoreThanThree(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Gift.GetAccess.MoreThanThree", hash: 0x31bdb3a4b7f3c9f8, [p1, p2]) }
        static func giftGetAccessOneToThree(_ p1: String) -> String { Localization.translate(key: "Premium.Gift.GetAccess.OneToThree", hash: 0x3b7b5c323d7a3837, [p1]) }
        static func giftReceiveBoost(_ p1: String) -> String { Localization.translate(key: "Premium.Gift.ReceiveBoost", hash: 0x1d3ef66e59cd3d9d, [p1]) }
        static func giftSentMultipleMoreThanThree(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Gift.Sent.Multiple.MoreThanThree", hash: 0xb963844b1625f027, [p1, p2]) }
        static func giftSentMultipleOneToThree(_ p1: String) -> String { Localization.translate(key: "Premium.Gift.Sent.Multiple.OneToThree", hash: 0xf591b37a1ff9fc9b, [p1]) }
        static func giftSentOneText(_ p1: String) -> String { Localization.translate(key: "Premium.Gift.Sent.One.Text", hash: 0x3f47a64ff2a4b2b4, [p1]) }
        static var giftTerms: String { Localization.translate(key: "Premium.Gift.Terms", hash: 0x44a43c03c0b4ba6e) }
        static var giftTitle: String { Localization.translate(key: "Premium.Gift.Title", hash: 0x8547bdc056edb93f) }
        static var limitPremium: String { Localization.translate(key: "Premium.Limit.Premium", hash: 0xa6378c9675f3e598) }
        static var purchaseErrorCantMakePayments: String { Localization.translate(key: "Premium.Purchase.ErrorCantMakePayments", hash: 0x9422ff694beb7a8c) }
        static var purchaseErrorNetwork: String { Localization.translate(key: "Premium.Purchase.ErrorNetwork", hash: 0xa0fa784edc47c00e) }
        static var purchaseErrorNotAllowed: String { Localization.translate(key: "Premium.Purchase.ErrorNotAllowed", hash: 0xac2fa0f375903bfe) }
        static var purchaseErrorUnknown: String { Localization.translate(key: "Premium.Purchase.ErrorUnknown", hash: 0xca3795d6719bb3d0) }
        static var whatsIncluded: String { Localization.translate(key: "Premium.WhatsIncluded", hash: 0xe4aa4865ee2b0077) }
    }

    enum premiumBoarding {
        static var aiToolsInfo: String { Localization.translate(key: "PremiumBoarding.AIToolsInfo", hash: 0x20792e71a81aecff) }
        static var aiToolsTitle: String { Localization.translate(key: "PremiumBoarding.AIToolsTitle", hash: 0x77bc817fac34dd03) }
        static var businessAwayMessages: String { Localization.translate(key: "PremiumBoarding.Business.AwayMessages", hash: 0x1075e4606ff2f31b) }
        static var businessAwayMessagesInfo: String { Localization.translate(key: "PremiumBoarding.Business.AwayMessages.Info", hash: 0xa425bd580ae13fa1) }
        static var businessChatBots: String { Localization.translate(key: "PremiumBoarding.Business.ChatBots", hash: 0x6c63e28d1f981875) }
        static var businessChatBotsInfo: String { Localization.translate(key: "PremiumBoarding.Business.ChatBots.Info", hash: 0x1e5fe1810d0b0658) }
        static var businessGreetingMessages: String { Localization.translate(key: "PremiumBoarding.Business.GreetingMessages", hash: 0x74501b5daca3237a) }
        static var businessGreetingMessagesInfo: String { Localization.translate(key: "PremiumBoarding.Business.GreetingMessages.Info", hash: 0xce14e408db30599f) }
        static var businessIntro: String { Localization.translate(key: "PremiumBoarding.Business.Intro", hash: 0x13cdf63fc8c2de7f) }
        static var businessIntroInfo: String { Localization.translate(key: "PremiumBoarding.Business.Intro.Info", hash: 0x5d3c0cdf168c7394) }
        static var businessLinks: String { Localization.translate(key: "PremiumBoarding.Business.Links", hash: 0xf89e591dbd0914f0) }
        static var businessLinksInfo: String { Localization.translate(key: "PremiumBoarding.Business.Links.Info", hash: 0xd13eb394d2457d88) }
        static var businessLocation: String { Localization.translate(key: "PremiumBoarding.Business.Location", hash: 0x547f6a56725a555c) }
        static var businessLocationInfo: String { Localization.translate(key: "PremiumBoarding.Business.Location.Info", hash: 0x4ae4ef15161f2252) }
        static var businessOpeningHours: String { Localization.translate(key: "PremiumBoarding.Business.OpeningHours", hash: 0x1396522bf5e3caec) }
        static var businessOpeningHoursInfo: String { Localization.translate(key: "PremiumBoarding.Business.OpeningHours.Info", hash: 0x4ee6b9d645a19285) }
        static var businessQuickReplies: String { Localization.translate(key: "PremiumBoarding.Business.QuickReplies", hash: 0xa03861e4cdd7c7d5) }
        static var businessQuickRepliesInfo: String { Localization.translate(key: "PremiumBoarding.Business.QuickReplies.Info", hash: 0x3f7deecddaa88c61) }
        static var businessTelegramBusiness: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness", hash: 0x0c5418c9aae829c0) }
        static var businessTelegramBusinessInfo: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness.Info", hash: 0xb4af56fa415a4db6) }
        static var disableSharing: String { Localization.translate(key: "PremiumBoarding.DisableSharing", hash: 0xf0c330571012cfa9) }
        static var disableSharingInfo: String { Localization.translate(key: "PremiumBoarding.DisableSharingInfo", hash: 0x24a7e61486a7cf23) }
        static var richFormattingInfo: String { Localization.translate(key: "PremiumBoarding.RichFormattingInfo", hash: 0xe9390d49130f3d8b) }
        static var richFormattingTitle: String { Localization.translate(key: "PremiumBoarding.RichFormattingTitle", hash: 0xf45e495006010f73) }
        static var tagFolders: String { Localization.translate(key: "PremiumBoarding.TagFolders", hash: 0xf25d2aaab208d127) }
        static var tagFoldersInfo: String { Localization.translate(key: "PremiumBoarding.TagFolders.Info", hash: 0x9b8b274e5ee62979) }
        static var todo: String { Localization.translate(key: "PremiumBoarding.Todo", hash: 0x03bf3e7c48e7dd62) }
        static var todoInfo: String { Localization.translate(key: "PremiumBoarding.Todo.Info", hash: 0x041054ed7a5f2043) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum requestJoin {
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum select {
        static var giftsAccept: String { Localization.translate(key: "Select.Gifts.Accept", hash: 0xa25508d04977339f) }
        static var giftsLimitReached: String { Localization.translate(key: "Select.Gifts.LimitReached", hash: 0xd28782890b54c96d) }
        static var giftsTitle: String { Localization.translate(key: "Select.Gifts.Title", hash: 0x8fa9ad3a78a9f49f) }
    }

    enum selectGifts {
        static var filterUpgradable: String { Localization.translate(key: "SelectGifts.Filter.Upgradable", hash: 0xb094b7254b46aec9) }
    }

    enum selectPeers {
        static var titleSelectChat: String { Localization.translate(key: "SelectPeers.Title.SelectChat", hash: 0xb2e7d657397e4a08) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum star {
        static var auctionAcquiredAcceptedBid: String { Localization.translate(key: "Star.Auction.Acquired.AcceptedBid", hash: 0xa935b4fd3795d12f) }
        static func auctionAcquiredBidAtLeast(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Acquired.BidAtLeast", hash: 0x0045e2e94f924d9f, [p1]) }
        static func auctionAcquiredGiftNumber(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Auction.Acquired.GiftNumber", hash: 0x72d4b139d52ea115, [p1, p2, p3]) }
        static func auctionAcquiredItemsBought(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Acquired.ItemsBought_other", pluralHashes: .init(zeroHolder: 0x22ff5f685a19a485, zero: 0xa0bf49bf5bfe4573, one: 0xb29be4ac1842463a, two: 0x2bcec8ec55667607, few: 0x93d0c797ad15c663, many: 0x6956ebef2c8c3662, other: 0x13e934404a573c06), [p1]) }
        static var auctionAcquiredRecipient: String { Localization.translate(key: "Star.Auction.Acquired.Recipient", hash: 0xafe7c87f3f9a2c53) }
        static func auctionAcquiredTopRank(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Acquired.TopRank", hash: 0x57bfd658052c435c, [p1]) }
        static var auctionActiveListBeforeStart: String { Localization.translate(key: "Star.Auction.ActiveList.BeforeStart", hash: 0xb923a4a3dc71cb26) }
        static var auctionActiveListLeft: String { Localization.translate(key: "Star.Auction.ActiveList.Left", hash: 0x7a0a9b54a8d2e571) }
        static var auctionActiveListMinimum: String { Localization.translate(key: "Star.Auction.ActiveList.Minimum", hash: 0xeb454e7202c318ba) }
        static func auctionActiveListOutbid(_ p1: String) -> String { Localization.translate(key: "Star.Auction.ActiveList.Outbid", hash: 0x42227fbb678c388c, [p1]) }
        static var auctionActiveListRaiseBid: String { Localization.translate(key: "Star.Auction.ActiveList.RaiseBid", hash: 0xb82fb49b08ffde03) }
        static func auctionActiveListRanked(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Star.Auction.ActiveList.Ranked", hash: 0xae00ec04ecfd131a, [p1, p2]) }
        static func auctionActiveListRoundOf(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Star.Auction.ActiveList.RoundOf", hash: 0x8376f1b2eb745099, [p1, p2]) }
        static var auctionActiveListUntilNextDrop: String { Localization.translate(key: "Star.Auction.ActiveList.UntilNextDrop", hash: 0xfb9f0ab578bb4ece) }
        static func auctionBidAddStars(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Bid.AddStars", hash: 0x6c5a4372d20cc4f1, [p1]) }
        static func auctionBidBelowTop(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Bid.BelowTop", hash: 0xa4f5c7717d59f494, [p1]) }
        static var auctionBidCustom: String { Localization.translate(key: "Star.Auction.Bid.Custom", hash: 0x0bd8b4cb5a3712f0) }
        static func auctionBidCustomDescription(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Bid.CustomDescription", hash: 0x291e63e54a3af1db, [p1]) }
        static var auctionBidEnterBid: String { Localization.translate(key: "Star.Auction.Bid.EnterBid", hash: 0xd068183188a727eb) }
        static var auctionBidMax: String { Localization.translate(key: "Star.Auction.Bid.Max", hash: 0xe7b6b89cdb6db82b) }
        static var auctionBidPlaceCustomBid: String { Localization.translate(key: "Star.Auction.Bid.PlaceCustomBid", hash: 0x779a7fd3229de091) }
        static var auctionBidPlaceEarlyBid: String { Localization.translate(key: "Star.Auction.Bid.PlaceEarlyBid", hash: 0x4e240a33b565b4ec) }
        static var auctionBidPlacedTitle: String { Localization.translate(key: "Star.Auction.Bid.Placed.Title", hash: 0x3417f81c26e53b78) }
        static func auctionBidSubTitleBidders(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Bid.SubTitle.Bidders_other", pluralHashes: .init(zeroHolder: 0xf5ef51fd513938bb, zero: 0xbaa599c551b063b6, one: 0xf0ece1dfa271d4dd, two: 0xbf1dff77ba8c58f3, few: 0x37859e3ab1880b1b, many: 0x6e215ba7c90dfacf, other: 0xc6588478044ea0ac), [p1]) }
        static var auctionBidTop3Winners: String { Localization.translate(key: "Star.Auction.Bid.Top3Winners", hash: 0x8f4347a853312002) }
        static var auctionBidYouAreWinning: String { Localization.translate(key: "Star.Auction.Bid.YouAreWinning", hash: 0x369cafbd594c21a5) }
        static var auctionBidYouHaveBeenOutbid: String { Localization.translate(key: "Star.Auction.Bid.YouHaveBeenOutbid", hash: 0x165fca02ee385d56) }
        static var auctionBidYourBidWillBe: String { Localization.translate(key: "Star.Auction.Bid.YourBidWillBe", hash: 0x8b53fbc332a8f78f) }
        static func auctionChangePeerInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Auction.ChangePeer.Info", hash: 0x009d893700f00abb, [p1, p2]) }
        static var auctionChangePeerOk: String { Localization.translate(key: "Star.Auction.ChangePeer.Ok", hash: 0x41e3e6c04493ee69) }
        static var auctionChangePeerTitle: String { Localization.translate(key: "Star.Auction.ChangePeer.Title", hash: 0xda4879d2e73415be) }
        static var auctionContextMenuAbout: String { Localization.translate(key: "Star.Auction.ContextMenu.About", hash: 0xdebd4d3b2cf91d71) }
        static var auctionInfoBidCarryover: String { Localization.translate(key: "Star.Auction.Info.BidCarryover", hash: 0xf46123304f3bf1ae) }
        static func auctionInfoBidCarryoverDescription(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Info.BidCarryoverDescription", hash: 0xfd1628d1bef7560e, [p1]) }
        static var auctionInfoMissedBidders: String { Localization.translate(key: "Star.Auction.Info.MissedBidders", hash: 0x7c803474343521ce) }
        static var auctionInfoMissedBiddersDescription: String { Localization.translate(key: "Star.Auction.Info.MissedBiddersDescription", hash: 0xe9a6a3bd4e801d98) }
        static var auctionInfoSubtitle: String { Localization.translate(key: "Star.Auction.Info.Subtitle", hash: 0x342fcd5411938224) }
        static var auctionInfoTitle: String { Localization.translate(key: "Star.Auction.Info.Title", hash: 0x7176b4b2af0db7cb) }
        static func auctionInfoTopBidders(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Info.TopBidders", hash: 0x5cf7f3c104137e40, [p1]) }
        static func auctionInfoTopBiddersDescription(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Star.Auction.Info.TopBiddersDescription", hash: 0xaffc65438e33a8b3, [p1, p2]) }
        static func auctionItemsBought(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.ItemsBought_other", pluralHashes: .init(zeroHolder: 0xaf835ec947699c78, zero: 0x9f25d12d53dfb9ef, one: 0xc385ceeafabc0ce8, two: 0x36fa5fa14647f62c, few: 0xf90d8edaec96f311, many: 0x4aed0a8392d27120, other: 0xcd5ff2ea14ba41e7), [p1]) }
        static func auctionPlace(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Place", hash: 0xeaa3e71a3b7e791a, [p1]) }
        static var auctionPlaceBid: String { Localization.translate(key: "Star.Auction.PlaceBid", hash: 0x05c6436cbff3a4e5) }
        static var auctionPlaceEarlyBid: String { Localization.translate(key: "Star.Auction.PlaceEarlyBid", hash: 0xc2909e272a24da22) }
        static var auctionPreviewAuction: String { Localization.translate(key: "Star.Auction.Preview.Auction", hash: 0xb752ad714bb60440) }
        static func auctionPreviewAuctionStartsIn(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Preview.AuctionStartsIn", hash: 0x27603865aa57c1bb, [p1]) }
        static func auctionPreviewBidders(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Preview.Bidders_other", pluralHashes: .init(zeroHolder: 0x54e4436ac1763d19, zero: 0x940b39f8fc78275f, one: 0xe00e077710f42bb5, two: 0xef0e753472d5ad64, few: 0xeb1e0bd0b8f5a833, many: 0x51ec13d9fc241cc5, other: 0x07047fc60f6d9dd5), [p1]) }
        static func auctionPreviewDurationEach(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Preview.DurationEach", hash: 0xfc54aad7ee3d4b1f, [p1]) }
        static func auctionPreviewDurationExtendable(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Auction.Preview.DurationExtendable", hash: 0xdf75707b96c14410, [p1, p2, p3]) }
        static var auctionPreviewEnded: String { Localization.translate(key: "Star.Auction.Preview.Ended", hash: 0x1c94a8f852f758b8) }
        static func auctionPreviewGiftsDroppedInfo(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Star.Auction.Preview.GiftsDroppedInfo_other", pluralHashes: .init(zeroHolder: 0x1a3c3a6f3b7d20ad, zero: 0x480f10082bc4310a, one: 0xaa4a399e82b85634, two: 0x0fbb61e26ca3b7ed, few: 0x85a8af9371548c84, many: 0xf73b398cb0676cca, other: 0x8e558a434d32b77b), [p1, p2]) }
        static var auctionPreviewJoin: String { Localization.translate(key: "Star.Auction.Preview.Join", hash: 0xf570cf1b3aed9d43) }
        static func auctionPreviewLearnMore(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Auction.Preview.LearnMore", hash: 0x2abc2ffb57cda764, [p1, p2]) }
        static var auctionPreviewLearnMoreAboutGifts: String { Localization.translate(key: "Star.Auction.Preview.LearnMoreAboutGifts", hash: 0x3f0396dad44ee18b) }
        static func auctionPreviewLeft(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Preview.Left", hash: 0x1823d82f24b4fd18, [p1]) }
        static func auctionPreviewOf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Auction.Preview.Of", hash: 0x8668e3f6fb727890, [p1, p2]) }
        static func auctionPreviewRoundSingle(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Preview.RoundSingle", hash: 0x939d07e63d30301f, [p1]) }
        static func auctionPreviewRoundsRange(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Auction.Preview.RoundsRange", hash: 0x706311f21caf4173, [p1, p2]) }
        static var auctionPreviewSendLearnMore: String { Localization.translate(key: "Star.Auction.PreviewSend.LearnMore", hash: 0xd52a3d74f5b4d93f) }
        static func auctionPreviewTopBiddersOther(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Preview.TopBidders_other", pluralHashes: .init(zeroHolder: 0x1a53c3ae5c52ae97, zero: 0x45c38b3d9616c43b, one: 0xeee3ddfe250c53c8, two: 0x6b702084e43c33aa, few: 0xb95d1bd6515a2333, many: 0xc7cfd4da8396165c, other: 0x0235f1d89f531559), [p1]) }
        static func auctionPreviewViewVariants(_ p1: String) -> String { Localization.translate(key: "Star.Auction.Preview.ViewVariants", hash: 0xd55c65d0a7f506f6, [p1]) }
        static func auctionSendPreviewLeft(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.SendPreview.Left_other", pluralHashes: .init(zeroHolder: 0x96e70b73b9c4d730, zero: 0x4db00de567ba2921, one: 0xfd0615dc149828fb, two: 0xeaa47e760a4f6d91, few: 0xa8a270b070a229b2, many: 0x10aa336fb48cf9b7, other: 0xf5d0728402180f14), [p1]) }
        static func auctionSendPreviewSold(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.SendPreview.Sold_other", pluralHashes: .init(zeroHolder: 0xba03b147be106dc3, zero: 0x317e31acb4701151, one: 0xe9b8195b275e0284, two: 0x2684478c83060df1, few: 0x125eff301f594436, many: 0xa6c038faef979af3, other: 0xb5ced12cb82c565d), [p1]) }
        static func buyScreenGift(_ p1: String) -> String { Localization.translate(key: "Star.BuyScreen.Gift", hash: 0x42e1cffecac4d3d9, [p1]) }
        static var buyScreenMySubs: String { Localization.translate(key: "Star.BuyScreen.MySubs", hash: 0x759cc92b71a0ad50) }
        static func buyScreenProlongSubs(_ p1: String) -> String { Localization.translate(key: "Star.BuyScreen.ProlongSubs", hash: 0x257da391f440323f, [p1]) }
        static func buyScreenPurschaseSub(_ p1: String) -> String { Localization.translate(key: "Star.BuyScreen.PurschaseSub", hash: 0x044d13bc62a82f0c, [p1]) }
        static var giftLimited: String { Localization.translate(key: "Star.Gift.Limited", hash: 0x3e13bfdbb22c6c4f) }
        static var giftPreviewAvailableForResale: String { Localization.translate(key: "Star.Gift.Preview.AvailableForResale", hash: 0xf0bd1713bf41602c) }
        static func giftPreviewNextDropIn(_ p1: String) -> String { Localization.translate(key: "Star.Gift.Preview.NextDropIn", hash: 0x2bc231f1f16bb0bb, [p1]) }
        static var giftPreviewPlaceBid: String { Localization.translate(key: "Star.Gift.Preview.PlaceBid", hash: 0x86327f48ed9f9aa4) }
        static func listBuyAndUse(_ p1: String) -> String { Localization.translate(key: "Star.List.BuyAndUse", hash: 0x643dc083a2e11ef5, [p1]) }
        static var listBuyAndUserNobot: String { Localization.translate(key: "Star.List.BuyAndUser.Nobot", hash: 0x504ed803a092eee6) }
        static var listBuyMoreStars: String { Localization.translate(key: "Star.List.BuyMoreStars", hash: 0x6de4a73158fbfda6) }
        static func listBuySuccess(_ p1: Int) -> String { Localization.translate(key: "Star.List.Buy.Success_other", pluralHashes: .init(zeroHolder: 0xac34bdaed4e6c029, zero: 0xafa79331e2390d70, one: 0xea7a9c5b8ff2cc2e, two: 0xb75951ea5cb27d17, few: 0x174a3c8aee0667a8, many: 0xb60f4dff19501f7b, other: 0x7f2a4466b3299dc7), [p1]) }
        static var listGetStars: String { Localization.translate(key: "Star.List.GetStars", hash: 0x740604e6123b9b4d) }
        static var listHowMany: String { Localization.translate(key: "Star.List.HowMany", hash: 0xbf2cf0087987068e) }
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static var listItemShowMore: String { Localization.translate(key: "Star.List.Item.ShowMore", hash: 0xfe92b77344ecb858) }
        static func listMyBalance(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.List.MyBalance", hash: 0x102c8d06b1875722, [p1, p2]) }
        static var listRefund: String { Localization.translate(key: "Star.List.Refund", hash: 0x9ed4bc352e5d62a6) }
        static var listScreenAboveWithdrawalLimit: String { Localization.translate(key: "Star.ListScreen.AboveWithdrawalLimit", hash: 0xef01db6432db90b4) }
        static var listScreenAuthorizationExpired: String { Localization.translate(key: "Star.ListScreen.AuthorizationExpired", hash: 0x7f0e234b187fe1bd) }
        static var listScreenBelowWithdrawalMinimum: String { Localization.translate(key: "Star.ListScreen.BelowWithdrawalMinimum", hash: 0xcd1c7e53f16fe738) }
        static var listScreenCheckTransactionHistory: String { Localization.translate(key: "Star.ListScreen.CheckTransactionHistory", hash: 0x20e22adbe7be1a09) }
        static var listScreenDirectWithdrawalUnavailable: String { Localization.translate(key: "Star.ListScreen.DirectWithdrawalUnavailable", hash: 0xa5a1ae89a02b4a38) }
        static var listScreenFragmentWithdrawalAvailable: String { Localization.translate(key: "Star.ListScreen.FragmentWithdrawalAvailable", hash: 0x8080588521d3c19c) }
        static var listScreenGramBalance: String { Localization.translate(key: "Star.ListScreen.GramBalance", hash: 0x6f7832b93d8e752d) }
        static var listScreenGramBalanceInfo: String { Localization.translate(key: "Star.ListScreen.GramBalanceInfo", hash: 0xf9a8152330b298ee) }
        static func listScreenPasswordChangedRecently(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.PasswordChangedRecently", hash: 0x537a2042e0d9cf6c, [p1]) }
        static func listScreenSignedInRecently(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.SignedInRecently", hash: 0x7cb59fe6876a7a31, [p1]) }
        static var listScreenThroughFragment: String { Localization.translate(key: "Star.ListScreen.ThroughFragment", hash: 0x5333ddea03842315) }
        static var listScreenToGramWallet: String { Localization.translate(key: "Star.ListScreen.ToGramWallet", hash: 0xc42c2f4f922bc692) }
        static var listScreenTwoStepVerificationRequired: String { Localization.translate(key: "Star.ListScreen.TwoStepVerificationRequired", hash: 0x46a891b94f796594) }
        static var listScreenWalletCreating: String { Localization.translate(key: "Star.ListScreen.WalletCreating", hash: 0x2c68fa390de41654) }
        static var listScreenWithdrawMinimumGrams: String { Localization.translate(key: "Star.ListScreen.WithdrawMinimumGrams", hash: 0x4251e5ffb1079871) }
        static var listScreenWithdrawToGramWallet: String { Localization.translate(key: "Star.ListScreen.WithdrawToGramWallet", hash: 0xc89807386edf283b) }
        static var listScreenWithdrawalConfirmationInfo: String { Localization.translate(key: "Star.ListScreen.WithdrawalConfirmationInfo", hash: 0x424425b7c4f1e5ff) }
        static func listScreenWithdrawalDestinationInfo(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.WithdrawalDestinationInfo", hash: 0x1c81d04c9dce3e40, [p1]) }
        static var listScreenWithdrawalOptions: String { Localization.translate(key: "Star.ListScreen.WithdrawalOptions", hash: 0xd74d9bfa555e7d27) }
        static func listScreenWithdrawalPasswordDescription(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.WithdrawalPasswordDescription", hash: 0x6f732eb074a292cd, [p1]) }
        static var listScreenWithdrawalStatusUnknown: String { Localization.translate(key: "Star.ListScreen.WithdrawalStatusUnknown", hash: 0x1711d43e1a129183) }
        static var listScreenWithdrawalSubmitted: String { Localization.translate(key: "Star.ListScreen.WithdrawalSubmitted", hash: 0x8b8980d4762b2291) }
        static func listScreenWithdrawing(_ p1: String) -> String { Localization.translate(key: "Star.ListScreen.Withdrawing", hash: 0xa8259ac5dcfbfb7a, [p1]) }
        static var listSpendTopupUnavailable: String { Localization.translate(key: "Star.List.SpendTopupUnavailable", hash: 0x10cacc1c058ca7da) }
        static func listStarsNeeded(_ p1: Int) -> String { Localization.translate(key: "Star.List.StarsNeeded_other", pluralHashes: .init(zeroHolder: 0x3d20cb56ff1f2cfc, zero: 0x0cff2884e5beeecd, one: 0xa6b610762b02890b, two: 0x520fd2d93b7e7713, few: 0xbfea20fe46f8640f, many: 0x73cfd677ab818dc8, other: 0x62cddb75c8de5e79), [p1]) }
        static var listTelegramStars: String { Localization.translate(key: "Star.List.TelegramStars", hash: 0xe05d02bda69d5dd4) }
        static var listTopUp: String { Localization.translate(key: "Star.List.TopUp", hash: 0x5d6e319437acb03a) }
        static var listTos: String { Localization.translate(key: "Star.List.Tos", hash: 0x1f498061527a7087) }
        static var listTransactionAds: String { Localization.translate(key: "Star.List.Transaction.Ads", hash: 0x4ea4d5bf3bf48383) }
        static var listTransactionAppStore: String { Localization.translate(key: "Star.List.Transaction.AppStore", hash: 0x641142c6bcc0187d) }
        static var listTransactionFragment: String { Localization.translate(key: "Star.List.Transaction.Fragment", hash: 0xe388f70c53af38cb) }
        static var listTransactionPlayMarket: String { Localization.translate(key: "Star.List.Transaction.PlayMarket", hash: 0x7bb7adf95434a264) }
        static var listTransactionPremiumBot: String { Localization.translate(key: "Star.List.Transaction.PremiumBot", hash: 0x2265c119dd625b01) }
        static var listTransactionUnknown: String { Localization.translate(key: "Star.List.Transaction.Unknown", hash: 0xacdc7588c0383c98) }
        static var listTransactionsAll: String { Localization.translate(key: "Star.List.Transactions.All", hash: 0x795743efd1a064a8) }
        static var listTransactionsHeader: String { Localization.translate(key: "Star.List.Transactions.Header", hash: 0xb3c3ab89509847ea) }
        static var listTransactionsIncoming: String { Localization.translate(key: "Star.List.Transactions.Incoming", hash: 0xf6b40f5cfbcb5692) }
        static var listTransactionsOutgoing: String { Localization.translate(key: "Star.List.Transactions.Outgoing", hash: 0xae7059b2732a8dca) }
        static var listTransactionsShowMore: String { Localization.translate(key: "Star.List.Transactions.ShowMore", hash: 0x94d6c3274806e586) }
        static var listWithdraw: String { Localization.translate(key: "Star.List.Withdraw", hash: 0x2530a50786c67389) }
        static var listYourBalance: String { Localization.translate(key: "Star.List.YourBalance", hash: 0x7ae6e5d322f72e85) }
        static func marketplaceResaleAvailable(_ p1: Int) -> String { Localization.translate(key: "Star.Marketplace.ResaleAvailable_other", pluralHashes: .init(zeroHolder: 0x4852eac5ae55ae58, zero: 0xcbd12ffa605e6023, one: 0xc8d0ff10aaf30ce0, two: 0xbe331b679849950d, few: 0xc495494affe95b4e, many: 0xc6b784361b0cfb91, other: 0xb4fdad3a1383e4c0), [p1]) }
        static func nftBuyFor(_ p1: String) -> String { Localization.translate(key: "Star.Nft.BuyFor", hash: 0xa4f32655f9f78501, [p1]) }
        static func nftGiftBuyConfirm(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Confirm", hash: 0xdea68e70b460890d, [p1, p2, p3]) }
        static func nftGiftBuyConfirmSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Confirm.Self", hash: 0x17bc985d321c3057, [p1, p2]) }
        static func nftGiftBuySuccess(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Success", hash: 0x77ada23bbb7e397a, [p1, p2, p3]) }
        static func nftGiftBuySuccessSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Success.Self", hash: 0x1b71b4a840705f1e, [p1, p2]) }
        static func nftGiftConfirmOk(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Gift.Confirm.Ok", hash: 0x11bc066f1ffd2ae1, [p1]) }
        static var nftGiftConfirmTitle: String { Localization.translate(key: "Star.Nft.Gift.Confirm.Title", hash: 0x140cfc995865c12e) }
        static func nftGiftPriceChangedInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.PriceChanged.Info", hash: 0x5129f8f9708ca9bb, [p1, p2]) }
        static func nftGiftPriceChangedOK(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Gift.PriceChanged.OK", hash: 0xab4e9dff763161ef, [p1]) }
        static var nftGiftPriceChangedTitle: String { Localization.translate(key: "Star.Nft.Gift.PriceChanged.Title", hash: 0x9de4381a891c7fff) }
        static func nftOnSaleFor(_ p1: String) -> String { Localization.translate(key: "Star.Nft.OnSaleFor", hash: 0x6ce161651eda3c31, [p1]) }
        static var nftPriceEdit: String { Localization.translate(key: "Star.Nft.Price.Edit", hash: 0x3b98261c8d7f83e0) }
        static var nftSell: String { Localization.translate(key: "Star.Nft.Sell", hash: 0xfe762f40c2aa151d) }
        static var nftSellButtonSell: String { Localization.translate(key: "Star.Nft.Sell.Button.Sell", hash: 0x8e3ee72434cbcc1e) }
        static func nftSellFloor(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Sell.Floor", hash: 0x30c721af04f45e3e, [p1]) }
        static var nftSellHeader: String { Localization.translate(key: "Star.Nft.Sell.Header", hash: 0x45b1a8af73fe6b47) }
        static func nftSellInfo(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Sell.Info", hash: 0x2db598c6cc753c86, [p1]) }
        static var nftSellTitle: String { Localization.translate(key: "Star.Nft.Sell.Title", hash: 0x7706ffd41d09bfe0) }
        static var nftShare: String { Localization.translate(key: "Star.Nft.Share", hash: 0xde76d9798850e230) }
        static var nftTakeOff: String { Localization.translate(key: "Star.Nft.TakeOff", hash: 0xafc7562200766b5a) }
        static var nftTransfer: String { Localization.translate(key: "Star.Nft.Transfer", hash: 0xecc343152f17fa8b) }
        static var nftUnlist: String { Localization.translate(key: "Star.Nft.Unlist", hash: 0xd09e13c96bc6589f) }
        static var nftWear: String { Localization.translate(key: "Star.Nft.Wear", hash: 0xfa204574e0335bcb) }
        static var nftWearInfo: String { Localization.translate(key: "Star.Nft.Wear.Info", hash: 0x589bbe6b903438a2) }
        static func nftWearTitle(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Wear.Title", hash: 0xd1a0464e05500acb, [p1]) }
        static func purchaseBalance(_ p1: String) -> String { Localization.translate(key: "Star.Purchase.Balance", hash: 0x5b6f3c6f1415720c, [p1]) }
        static var purchaseConfirm: String { Localization.translate(key: "Star.Purchase.Confirm", hash: 0x4d00fe3e90b08634) }
        static func purchasePaidMediaSuccess(_ p1: String) -> String { Localization.translate(key: "Star.Purchase.PaidMedia.Success", hash: 0x2fd6f5e2073b0045, [p1]) }
        static func purchasePaidMediaText(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Purchase.PaidMedia.Text", hash: 0xfee8492d87d5725c, [p1, p2, p3]) }
        static func purchasePay(_ p1: String) -> String { Localization.translate(key: "Star.Purchase.Pay", hash: 0x5f57b51ba893788e, [p1]) }
        static func purchaseSuccess(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Purchase.Success", hash: 0xea9cb93f0f69ba01, [p1, p2, p3]) }
        static func purchaseText(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Purchase.Text", hash: 0x395b9f8f69a1ce5c, [p1, p2, p3]) }
        static func purchaseTextIn(_ p1: Int) -> String { Localization.translate(key: "Star.Purchase.Text.In_other", pluralHashes: .init(zeroHolder: 0xa9eb5c171024ee96, zero: 0x53bf14fb7c7cc82e, one: 0x3202f166d0d47e64, two: 0x4b7d7019927ae9d7, few: 0x45da09c6fc4d3f6b, many: 0xcf4b1fd61a29a21b, other: 0x618efb01244a0e8e), [p1]) }
        static var sellTonDescription: String { Localization.translate(key: "Star.Sell.Ton.Description", hash: 0xaa956899b149e90d) }
        static var sellTonOnlyAccept: String { Localization.translate(key: "Star.Sell.Ton.OnlyAccept", hash: 0x42f4d1a3f006132d) }
        static var sellTonTooltip: String { Localization.translate(key: "Star.Sell.Ton.Tooltip", hash: 0x2806a23adabb797c) }
        static var subScreenActionRenew: String { Localization.translate(key: "Star.SubScreen.Action.Renew", hash: 0x6efbad1c43a78fe1) }
        static var subScreenCancelledAlert: String { Localization.translate(key: "Star.SubScreen.Cancelled.Alert", hash: 0xc4e2073c73f05245) }
        static func subScreenPrice(_ p1: String) -> String { Localization.translate(key: "Star.SubScreen.Price", hash: 0xd979637dbf9a6768, [p1]) }
        static var subScreenRowRenew: String { Localization.translate(key: "Star.SubScreen.Row.Renew", hash: 0xfdb4c678fa4da4c7) }
        static var subScreenRowSub: String { Localization.translate(key: "Star.SubScreen.Row.Sub", hash: 0x3dd4919e32fa1803) }
        static var subScreenRowSubBot: String { Localization.translate(key: "Star.SubScreen.Row.SubBot", hash: 0x66f02c56c5492468) }
        static var subScreenRowSubd: String { Localization.translate(key: "Star.SubScreen.Row.Subd", hash: 0x6967445417c60af2) }
        static func subScreenStatusActive(_ p1: String) -> String { Localization.translate(key: "Star.SubScreen.Status.Active", hash: 0xe71523821ac48f55, [p1]) }
        static var subScreenStatusActiveCancel: String { Localization.translate(key: "Star.SubScreen.Status.Active.Cancel", hash: 0x3b6d1858adf7fd76) }
        static var subScreenStatusCancelled: String { Localization.translate(key: "Star.SubScreen.Status.Cancelled", hash: 0x85c7bdde976e379b) }
        static var subScreenStatusExpired: String { Localization.translate(key: "Star.SubScreen.Status.Expired", hash: 0xdacf747cc640c736) }
        static var subScreenTitle: String { Localization.translate(key: "Star.SubScreen.Title", hash: 0x129385315d7762ba) }
        static var subscriptionStatusActive: String { Localization.translate(key: "Star.Subscription.Status.Active", hash: 0xed8311ddd8755236) }
        static func subscriptionStatusActiveInfo(_ p1: String) -> String { Localization.translate(key: "Star.Subscription.Status.Active.Info", hash: 0x535aeb2f7d10aaab, [p1]) }
        static var subscriptionStatusCancelled: String { Localization.translate(key: "Star.Subscription.Status.Cancelled", hash: 0x7628bce0ddc0d145) }
        static func subscriptionStatusCancelledInfo(_ p1: String) -> String { Localization.translate(key: "Star.Subscription.Status.Cancelled.Info", hash: 0xb3d263fbbecc9817, [p1]) }
        static var subscriptionStatusExpired: String { Localization.translate(key: "Star.Subscription.Status.Expired", hash: 0xe32e03c647ac4eaf) }
        static func subscriptionStatusExpiredInfo(_ p1: String) -> String { Localization.translate(key: "Star.Subscription.Status.Expired.Info", hash: 0x1423b71e23becc49, [p1]) }
        static var transacitonReferredUser: String { Localization.translate(key: "Star.Transaciton.ReferredUser", hash: 0xe0ba608ecc80a17a) }
        static var transactionAvailability: String { Localization.translate(key: "Star.Transaction.Availability", hash: 0xf0b9304fba639d8f) }
        static func transactionAvailabilityOf(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.Availability.Of", hash: 0x8c056ce94aa8c198, [p1, p2]) }
        static func transactionAvailabilityOfLeft(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.Availability.OfLeft", hash: 0x8829209ca8b1467c, [p1, p2]) }
        static var transactionBotTos: String { Localization.translate(key: "Star.Transaction.BotTos", hash: 0x2ba20cc9ea2164ea) }
        static func transactionBroadcastMessages(_ p1: Int) -> String { Localization.translate(key: "Star.Transaction.BroadcastMessages_other", pluralHashes: .init(zeroHolder: 0x097696a2117489dc, zero: 0x2776474f901c25b8, one: 0x2c7a4fb1826f8851, two: 0xcf444be49565e21b, few: 0xb953c37c38033835, many: 0xaf3f56e1d3a9381a, other: 0xb424f5a7a91a9c79), [p1]) }
        static var transactionCommission: String { Localization.translate(key: "Star.Transaction.Commission", hash: 0x9f46522a511d8f85) }
        static var transactionConvertAlertHeader: String { Localization.translate(key: "Star.Transaction.ConvertAlert.Header", hash: 0x9ff36f3d7256b1da) }
        static func transactionConvertAlertInfoUntil(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Transaction.ConvertAlert.Info.Until", hash: 0xb6362d6cdb0acd9a, [p1, p2, p3]) }
        static var transactionConvertAlertOK: String { Localization.translate(key: "Star.Transaction.ConvertAlert.OK", hash: 0xadda8da7965e8d53) }
        static var transactionConvertAlertTooLate: String { Localization.translate(key: "Star.Transaction.ConvertAlert.TooLate", hash: 0xe76604ff5c1c8203) }
        static var transactionCopied: String { Localization.translate(key: "Star.Transaction.Copied", hash: 0xa57b738dcea68d1c) }
        static var transactionDate: String { Localization.translate(key: "Star.Transaction.Date", hash: 0x459ac0101b7aeea5) }
        static var transactionFirstSale: String { Localization.translate(key: "Star.Transaction.FirstSale", hash: 0x2bf7e84ff45664cf) }
        static var transactionFrom: String { Localization.translate(key: "Star.Transaction.From", hash: 0x8484c0ca7e80ffd0) }
        static var transactionGift: String { Localization.translate(key: "Star.Transaction.Gift", hash: 0x4324af910263a124) }
        static func transactionGiftCollectible(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.Gift.Collectible", hash: 0x9a2e65c6101e33ab, [p1]) }
        static var transactionGiftPurchase: String { Localization.translate(key: "Star.Transaction.GiftPurchase", hash: 0x626f434386b7f603) }
        static var transactionGiftSale: String { Localization.translate(key: "Star.Transaction.GiftSale", hash: 0xebeb614fc1d93e4c) }
        static func transactionGiftUpgradeIssued(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.GiftUpgrade.Issued", hash: 0x543467c8399eb3f4, [p1, p2]) }
        static var transactionId: String { Localization.translate(key: "Star.Transaction.Id", hash: 0x06e890e712f0a3e0) }
        static var transactionLastSale: String { Localization.translate(key: "Star.Transaction.LastSale", hash: 0xf897c9205468b3fc) }
        static func transactionMessageFee(_ p1: Int) -> String { Localization.translate(key: "Star.Transaction.MessageFee_other", pluralHashes: .init(zeroHolder: 0x3f36af43390d12fc, zero: 0xf241c70be716d322, one: 0x25bc163e740d45db, two: 0x643399209245c39b, few: 0xfd90901ea984fe61, many: 0xcfb08434ecd988a7, other: 0xa2afe4c24602d2d9), [p1]) }
        static func transactionMessageFeeInfo(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.MessageFee.Info", hash: 0x5f718f5e6175840b, [p1]) }
        static var transactionMessageId: String { Localization.translate(key: "Star.Transaction.MessageId", hash: 0x8369cca93ced139d) }
        static var transactionMiniApp: String { Localization.translate(key: "Star.Transaction.MiniApp", hash: 0x89d99c883306772e) }
        static var transactionOwner: String { Localization.translate(key: "Star.Transaction.Owner", hash: 0xc53b10f545547d5e) }
        static var transactionReactionId: String { Localization.translate(key: "Star.Transaction.ReactionId", hash: 0xba7d7cf2107098be) }
        static var transactionReason: String { Localization.translate(key: "Star.Transaction.Reason", hash: 0xb8c88bc381ab8db8) }
        static var transactionReasonAffiliate: String { Localization.translate(key: "Star.Transaction.ReasonAffiliate", hash: 0xd332786b4b1ebd64) }
        static var transactionReasonGiveaway: String { Localization.translate(key: "Star.Transaction.Reason.Giveaway", hash: 0x4ce4e2e666f94059) }
        static func transactionReleasedBy(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.Released.By", hash: 0x75c3a60d43831cba, [p1]) }
        static func transactionSaleFor(_ p1: Int) -> String { Localization.translate(key: "Star.Transaction.SaleFor_other", pluralHashes: .init(zeroHolder: 0x4c9a605a046271c2, zero: 0xe8073262c9fea572, one: 0x26437a64bc9ee2bb, two: 0x468a1fc319eb8bf8, few: 0xcc9b69f5913098ae, many: 0xc2e228b0f0784951, other: 0xf6d999c47db11db3), [p1]) }
        static var transactionSendGift: String { Localization.translate(key: "Star.Transaction.SendGift", hash: 0x97f6aaa3d7cb653b) }
        static var transactionStarGiftAnonymous: String { Localization.translate(key: "Star.Transaction.StarGift.Anonymous", hash: 0x1f55d605303fac6d) }
        static var transactionStarGiftConvertToStarsAlert: String { Localization.translate(key: "Star.Transaction.StarGift.ConvertToStars.Alert", hash: 0xac03ec92f19764b2) }
        static var transactionStarGiftDisplayOnPageAlert: String { Localization.translate(key: "Star.Transaction.StarGift.DisplayOnPage.Alert", hash: 0xde9bd62f6befa589) }
        static var transactionStarGiftHidInProfile: String { Localization.translate(key: "Star.Transaction.StarGift.HidInProfile", hash: 0xf33c7aca1eec1ffa) }
        static var transactionStarGiftHideFromMyPageAlert: String { Localization.translate(key: "Star.Transaction.StarGift.HideFromMyPage.Alert", hash: 0x230d1a9f2efedf85) }
        static var transactionStarGiftShownInProfile: String { Localization.translate(key: "Star.Transaction.StarGift.ShownInProfile", hash: 0x52a423a393366184) }
        static var transactionTo: String { Localization.translate(key: "Star.Transaction.To", hash: 0x095680aeefa3a46a) }
        static var transactionTonDescription: String { Localization.translate(key: "Star.Transaction.Ton.Description", hash: 0x18079b269df12df4) }
        static var transactionTos: String { Localization.translate(key: "Star.Transaction.Tos", hash: 0xb6c8881da6e005b2) }
        static var transactionTransactionUrl: String { Localization.translate(key: "Star.Transaction.TransactionUrl", hash: 0x1e0621b5187d5650) }
        static var transactionUnknwonUser: String { Localization.translate(key: "Star.Transaction.UnknwonUser", hash: 0x5781e1710463ff2b) }
        static var transactionValue: String { Localization.translate(key: "Star.Transaction.Value", hash: 0xa4de713f3a47a8b4) }
        static var transactionVisibility: String { Localization.translate(key: "Star.Transaction.Visibility", hash: 0xdce08844cdeb9bc9) }
        static var transactionVisibilityHide: String { Localization.translate(key: "Star.Transaction.Visibility.Hide", hash: 0x30a88833cf12c582) }
        static var transactionVisibilityInfo: String { Localization.translate(key: "Star.Transaction.Visibility.Info", hash: 0x9e7284eb47ae6120) }
    }

    enum starGift {
        static var actionLockedOpen: String { Localization.translate(key: "StarGift.ActionLockedOpen", hash: 0x04f32dbedef30c34) }
        static var actionLockedText: String { Localization.translate(key: "StarGift.ActionLockedText", hash: 0xc9c4b2ed210ad106) }
        static var actionLockedTitle: String { Localization.translate(key: "StarGift.ActionLockedTitle", hash: 0xe803a0b7c1ee6c64) }
        static var actionLockedURL: String { Localization.translate(key: "StarGift.ActionLocked.URL", hash: 0xb252f9afcbef2d06) }
        static var addMessageInputPlaceholder: String { Localization.translate(key: "StarGift.AddMessage.InputPlaceholder", hash: 0x49dc10a22a373e23) }
        static var addMessageMakePublic: String { Localization.translate(key: "StarGift.AddMessage.MakePublic", hash: 0x797c3e1806954b1e) }
        static var addMessagePreviewInChat: String { Localization.translate(key: "StarGift.AddMessage.PreviewInChat", hash: 0x989d6e832a4bc418) }
        static var addMessageSendNow: String { Localization.translate(key: "StarGift.AddMessage.SendNow", hash: 0x731e812ba45dadcb) }
        static var addMessageYourMessage: String { Localization.translate(key: "StarGift.AddMessage.YourMessage", hash: 0x7e145be5db87ca3c) }
        static var badgeAuction: String { Localization.translate(key: "StarGift.Badge.Auction", hash: 0x7743747034c80d1f) }
        static var badgeSoon: String { Localization.translate(key: "StarGift.Badge.Soon", hash: 0x6051b31d25afa844) }
        static var craftAnotherGift: String { Localization.translate(key: "StarGift.Craft.AnotherGift", hash: 0x8cb439d9ae9c04d4) }
        static func craftBackdropChanceHint(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Craft.BackdropChanceHint", hash: 0x7fdddc7641a23490, [p1, p2]) }
        static var craftCrafted: String { Localization.translate(key: "StarGift.Craft.Crafted", hash: 0xb3a0314342c9ff64) }
        static func craftGiftTooEarly(_ p1: String) -> String { Localization.translate(key: "StarGift.Craft.GiftTooEarly", hash: 0x88c0cd54fd5d8c18, [p1]) }
        static var craftHeaderInfo: String { Localization.translate(key: "StarGift.Craft.HeaderInfo", hash: 0x633ffa3ba1e2034d) }
        static var craftHeaderTitle: String { Localization.translate(key: "StarGift.Craft.HeaderTitle", hash: 0x9cebbbda93b0baac) }
        static var craftMenuItem: String { Localization.translate(key: "StarGift.Craft.MenuItem", hash: 0xda16e1830ecafe6b) }
        static func craftPatternChanceHint(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Craft.PatternChanceHint", hash: 0xce2eb5a28e227436, [p1, p2]) }
        static var craftStartCrafting: String { Localization.translate(key: "StarGift.Craft.StartCrafting", hash: 0x8b6685179f5cfb1e) }
        static func craftTooEarly(_ p1: String) -> String { Localization.translate(key: "StarGift.Craft.TooEarly", hash: 0x8ed890484f85e2aa, [p1]) }
        static var craftUnavailable: String { Localization.translate(key: "StarGift.Craft.Unavailable", hash: 0x9e79c1d16d8c1db0) }
        static var learnAboutDescription: String { Localization.translate(key: "StarGift.LearnAbout.Description", hash: 0x43b574cec1b7f0c7) }
        static var learnAboutTitle: String { Localization.translate(key: "StarGift.LearnAbout.Title", hash: 0x52c9e890f7beba79) }
        static var marketplaceNoOtherGifts: String { Localization.translate(key: "StarGift.Marketplace.NoOtherGifts", hash: 0x9f65aa52f049676d) }
        static func marketplaceSuitableGiftsOnSale(_ p1: Int) -> String { Localization.translate(key: "StarGift.Marketplace.SuitableGiftsOnSale", hash: 0x0421b5abb5a559be, [p1]) }
        static var marketplaceYourGifts: String { Localization.translate(key: "StarGift.Marketplace.YourGifts", hash: 0x16b28d8ead43771f) }
        static var modelBuilderBackdrops: String { Localization.translate(key: "StarGift.ModelBuilder.Backdrops", hash: 0x50fa4c0d0be3475b) }
        static func modelBuilderCollectionFeatures(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "StarGift.ModelBuilder.CollectionFeatures", hash: 0xed6eac2b26e64c11, [p1, p2]) }
        static func modelBuilderCollectionFeaturesOther(_ p1: Int) -> String { Localization.translate(key: "StarGift.ModelBuilder.CollectionFeatures_other", pluralHashes: .init(zeroHolder: 0x11ef88d9e501cc80, zero: 0x67f754ba7c3b4ad3, one: 0x309e1c962daf391f, two: 0xcf00ec213e8777da, few: 0x6c0d4805515524ff, many: 0x176b8947108ec136, other: 0x7a33163650f34188), [p1]) }
        static var modelBuilderCraftable: String { Localization.translate(key: "StarGift.ModelBuilder.Craftable", hash: 0x71f2539eed12c8bd) }
        static var modelBuilderModels: String { Localization.translate(key: "StarGift.ModelBuilder.Models", hash: 0xeb402bd17e4dc8a2) }
        static var modelBuilderPrimary: String { Localization.translate(key: "StarGift.ModelBuilder.Primary", hash: 0x84dc9a12dbae02ce) }
        static var modelBuilderRandomizeTraits: String { Localization.translate(key: "StarGift.ModelBuilder.RandomizeTraits", hash: 0xbcc60735ded81a29) }
        static var modelBuilderSelectedTraits: String { Localization.translate(key: "StarGift.ModelBuilder.SelectedTraits", hash: 0x605868d5767aa961) }
        static var modelBuilderSubtextBackdrop: String { Localization.translate(key: "StarGift.ModelBuilder.SubtextBackdrop", hash: 0x7e899decdbdcd797) }
        static var modelBuilderSubtextModel: String { Localization.translate(key: "StarGift.ModelBuilder.SubtextModel", hash: 0xe8bc687d1cf8465a) }
        static var modelBuilderSubtextSymbol: String { Localization.translate(key: "StarGift.ModelBuilder.SubtextSymbol", hash: 0x02d5af543981f20d) }
        static var modelBuilderSymbols: String { Localization.translate(key: "StarGift.ModelBuilder.Symbols", hash: 0xa97221d27eeb6638) }
        static func modelBuilderViewOtherModels(_ p1: String) -> String { Localization.translate(key: "StarGift.ModelBuilder.ViewOtherModels", hash: 0x3462f490fa6384f1, [p1]) }
        static var nftAcceptGift: String { Localization.translate(key: "StarGift.Nft.AcceptGift", hash: 0xf7b8e065c38e2933) }
        static var nftCantChooseFirst: String { Localization.translate(key: "StarGift.Nft.CantChooseFirst", hash: 0x11165fd7cfb7ed4f) }
        static var nftCantChooseFirstInfo: String { Localization.translate(key: "StarGift.Nft.CantChooseFirstInfo", hash: 0x28fc0550b05672a4) }
        static var nftConfirmSale: String { Localization.translate(key: "StarGift.Nft.ConfirmSale", hash: 0x752002f304e73c92) }
        static var nftControllerChangeFragmentPrice: String { Localization.translate(key: "StarGift.Nft.Controller.ChangeFragmentPrice", hash: 0xa572ea50e7abf545) }
        static var nftControllerChangePrice: String { Localization.translate(key: "StarGift.Nft.Controller.ChangePrice", hash: 0x5a4568ab4e3b70da) }
        static var nftControllerGiftDeliveredToRecipient: String { Localization.translate(key: "StarGift.Nft.Controller.GiftDeliveredToRecipient", hash: 0xf3a1768b1e41627c) }
        static var nftControllerGiftListed: String { Localization.translate(key: "StarGift.Nft.Controller.GiftListed", hash: 0x49e60c6963bf030e) }
        static var nftControllerGiftPurchased: String { Localization.translate(key: "StarGift.Nft.Controller.GiftPurchased", hash: 0xbed56b6dec908c68) }
        static var nftControllerListOnBlockchain: String { Localization.translate(key: "StarGift.Nft.Controller.ListOnBlockchain", hash: 0x0bc2d636c4cc53ef) }
        static var nftControllerListingPriceUpdated: String { Localization.translate(key: "StarGift.Nft.Controller.ListingPriceUpdated", hash: 0x027fa21cbd351502) }
        static var nftControllerListingRemoved: String { Localization.translate(key: "StarGift.Nft.Controller.ListingRemoved", hash: 0xa67dd2be9877b8c6) }
        static var nftControllerRemoveFromFragment: String { Localization.translate(key: "StarGift.Nft.Controller.RemoveFromFragment", hash: 0x8728b6ed393a0018) }
        static var nftControllerRemoveListing: String { Localization.translate(key: "StarGift.Nft.Controller.RemoveListing", hash: 0xddf8cb3657d6c254) }
        static var nftControllerTransactionPending: String { Localization.translate(key: "StarGift.Nft.Controller.TransactionPending", hash: 0x6f4ddda6e6570ff0) }
        static var nftControllerWaitingForConfirmation: String { Localization.translate(key: "StarGift.Nft.Controller.WaitingForConfirmation", hash: 0x1fc51eb7e6a8e276) }
        static var nftOfferToBuy: String { Localization.translate(key: "StarGift.Nft.OfferToBuy", hash: 0xc47ba06b69b3c924) }
        static func offerAmountHelp(_ p1: String) -> String { Localization.translate(key: "StarGift.Offer.AmountHelp", hash: 0x73e7166ab877977d, [p1]) }
        static func offerConfirmInfo(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "StarGift.Offer.ConfirmInfo", hash: 0x4f66d389c3b0c8c8, [p1, p2, p3]) }
        static var offerConfirmTitle: String { Localization.translate(key: "StarGift.Offer.ConfirmTitle", hash: 0x163d3eac4ed41e73) }
        static var offerConfirmationDuration: String { Localization.translate(key: "StarGift.Offer.ConfirmationDuration", hash: 0x57c110800d5cc069) }
        static var offerCurrencyStars: String { Localization.translate(key: "StarGift.Offer.CurrencyStars", hash: 0x59a590a1d72a27b9) }
        static var offerCurrencyTon: String { Localization.translate(key: "StarGift.Offer.CurrencyTon", hash: 0x312126f8ab512b77) }
        static var offerDuration: String { Localization.translate(key: "StarGift.Offer.Duration", hash: 0x6ef739f4ee1d8732) }
        static func offerDurationDescription(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Offer.DurationDescription", hash: 0xb3d7a1baee3d5cf8, [p1, p2]) }
        static var offerEnterOffer: String { Localization.translate(key: "StarGift.Offer.EnterOffer", hash: 0xfb1e8208749da584) }
        static var offerMessageFee: String { Localization.translate(key: "StarGift.Offer.MessageFee", hash: 0x330e6756047d06e3) }
        static var offerOfferLabel: String { Localization.translate(key: "StarGift.Offer.OfferLabel", hash: 0x9159ebc923fd41d2) }
        static var offerOfferStars: String { Localization.translate(key: "StarGift.Offer.OfferStars", hash: 0xadf5f521e614507c) }
        static var offerOfferTon: String { Localization.translate(key: "StarGift.Offer.OfferTon", hash: 0xcc86fa73bb651f60) }
        static func offerPayButton(_ p1: String) -> String { Localization.translate(key: "StarGift.Offer.PayButton", hash: 0xc75d6b4a00704cd6, [p1]) }
        static var offerStarsToOffer: String { Localization.translate(key: "StarGift.Offer.StarsToOffer", hash: 0xa26b11f4e7fa6ba7) }
        static func offerSubmitOffer(_ p1: String) -> String { Localization.translate(key: "StarGift.Offer.SubmitOffer", hash: 0xe6131f22730edbbf, [p1]) }
        static var offerTitle: String { Localization.translate(key: "StarGift.Offer.Title", hash: 0x840cf8e7f19a488a) }
        static var onBlockchainInfo: String { Localization.translate(key: "StarGift.OnBlockchain.Info", hash: 0x05d165f442b4114a) }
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
        static var onchainOfferFeeIncluded: String { Localization.translate(key: "StarGift.OnchainOffer.FeeIncluded", hash: 0x3285871525476d63) }
        static func onchainOfferFeeIncludedOwnerReceives(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.FeeIncludedOwnerReceives", hash: 0x479e717f3e0fe016, [p1]) }
        static var onchainOfferGiftPurchased: String { Localization.translate(key: "StarGift.OnchainOffer.GiftPurchased", hash: 0xb3c220039b3d95f6) }
        static var onchainOfferGramsToOffer: String { Localization.translate(key: "StarGift.OnchainOffer.GramsToOffer", hash: 0x2727111cf7e89f0c) }
        static func onchainOfferInsufficientFunds(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.InsufficientFunds", hash: 0x0af541f54cf29252, [p1]) }
        static var onchainOfferOfferAccepted: String { Localization.translate(key: "StarGift.OnchainOffer.OfferAccepted", hash: 0xbc9dd8281d55e4cf) }
        static func onchainOfferOfferAmount(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.OfferAmount", hash: 0xec271f979d7e1eec, [p1]) }
        static var onchainOfferOfferAmountExplanation: String { Localization.translate(key: "StarGift.OnchainOffer.OfferAmountExplanation", hash: 0xded67930483a5ff4) }
        static func onchainOfferOfferAmountLimits(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.OfferAmountLimits", hash: 0x270d4dbcaabe682c, [p1, p2]) }
        static var onchainOfferOfferDeclined: String { Localization.translate(key: "StarGift.OnchainOffer.OfferDeclined", hash: 0xe69454eec7f089c3) }
        static var onchainOfferOfferDurationHelp: String { Localization.translate(key: "StarGift.OnchainOffer.OfferDurationHelp", hash: 0x96ab25b30f9c55e0) }
        static func onchainOfferOfferExpiresIn(_ p1: String) -> String { Localization.translate(key: "StarGift.OnchainOffer.OfferExpiresIn", hash: 0xe597872ccb8aae34, [p1]) }
        static var onchainOfferOfferWithdrawn: String { Localization.translate(key: "StarGift.OnchainOffer.OfferWithdrawn", hash: 0x713c81fe27c179de) }
        static var onchainOfferPreparing: String { Localization.translate(key: "StarGift.OnchainOffer.Preparing", hash: 0xe72891288cfdf50a) }
        static var optionJoin: String { Localization.translate(key: "StarGift.Option.Join", hash: 0xa2e11ba414ef28fa) }
        static var previewTitle: String { Localization.translate(key: "StarGift.Preview.Title", hash: 0x13c9f24bd64b6bd4) }
        static var previewWishPlaceholder: String { Localization.translate(key: "StarGift.Preview.WishPlaceholder", hash: 0xca07118c56017615) }
        static func removeDescriptionConfirm(_ p1: String) -> String { Localization.translate(key: "StarGift.RemoveDescriptionConfirm", hash: 0x6c2348180014dafe, [p1]) }
        static var removeDescriptionInfo: String { Localization.translate(key: "StarGift.RemoveDescriptionInfo", hash: 0xc2652a1f74220909) }
        static var removeDescriptionTitle: String { Localization.translate(key: "StarGift.RemoveDescriptionTitle", hash: 0xe7e4fa033e231f29) }
        static var selfAuctionFreeUpgrade: String { Localization.translate(key: "StarGift.SelfAuction.FreeUpgrade", hash: 0xf56a3ca8c1fc4ba2) }
        static var selfAuctionLearnMore: String { Localization.translate(key: "StarGift.SelfAuction.LearnMore", hash: 0x2669cad3a9123788) }
        static var selfAuctionLimited: String { Localization.translate(key: "StarGift.SelfAuction.Limited", hash: 0x4efd7d3a2b5c11f3) }
        static var selfAuctionUpgraded: String { Localization.translate(key: "StarGift.SelfAuction.Upgraded", hash: 0xf88b2041f09fbd0b) }
        static var sellAlertOnlyTon: String { Localization.translate(key: "StarGift.Sell.Alert.OnlyTon", hash: 0x8df6a6b0c87942cc) }
        static var sellAlertTitleConfirmPayment: String { Localization.translate(key: "StarGift.Sell.Alert.Title.ConfirmPayment", hash: 0xe991db4d25039a95) }
        static var uniqueMake: String { Localization.translate(key: "StarGift.Unique.Make", hash: 0x8eb413fd6460bd40) }
        static var uniqueUpgradeNext: String { Localization.translate(key: "StarGift.Unique.UpgradeNext", hash: 0x3e93b9bb036e6afd) }
        static func valueAverageHelp(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Value.AverageHelp", hash: 0x3ed5bfb8fb0c6f95, [p1, p2]) }
        static var valueAveragePrice: String { Localization.translate(key: "StarGift.Value.AveragePrice", hash: 0x1e15474751ae67a1) }
        static func valueDescriptionAverage(_ p1: String) -> String { Localization.translate(key: "StarGift.Value.Description.Average", hash: 0xaaec9f350dcd325b, [p1]) }
        static func valueDescriptionLastSale(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Value.Description.LastSale", hash: 0x2b916187d47a30ff, [p1, p2]) }
        static func valueFloorHelp(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Value.FloorHelp", hash: 0xfa41ae3ab47da740, [p1, p2]) }
        static var valueInitialPrice: String { Localization.translate(key: "StarGift.Value.InitialPrice", hash: 0x6e44ca74ef245b58) }
        static var valueInitialSale: String { Localization.translate(key: "StarGift.Value.InitialSale", hash: 0x511b880cfde5b6d2) }
        static var valueLastPrice: String { Localization.translate(key: "StarGift.Value.LastPrice", hash: 0x17de1e548b0235af) }
        static func valueLetUserMakeUnique(_ p1: String) -> String { Localization.translate(key: "StarGift.Value.LetUserMakeUnique", hash: 0x1265915cc65648e1, [p1]) }
        static func valueListingFragment(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "StarGift.Value.Listing.Fragment", hash: 0x7792a2db697d3a8e, [p1, p2]) }
        static func valueListingTelegram(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "StarGift.Value.Listing.Telegram", hash: 0xe761cd341324cb02, [p1, p2]) }
        static var valueMinimumPrice: String { Localization.translate(key: "StarGift.Value.MinimumPrice", hash: 0x30d165faad6f6d32) }
        static func valuePayForUpgrade(_ p1: String) -> String { Localization.translate(key: "StarGift.Value.PayForUpgrade", hash: 0x61b2ac41b3f7a3d9, [p1]) }
        static var valueRowBadge: String { Localization.translate(key: "StarGift.Value.Row.Badge", hash: 0xd01676887d8ce33a) }
        static var valueRowLabel: String { Localization.translate(key: "StarGift.Value.Row.Label", hash: 0xc84f1a573cf67e67) }
        static var valueSourceFragment: String { Localization.translate(key: "StarGift.Value.Source.Fragment", hash: 0x90954a1e666a4b66) }
        static var valueSourceTelegram: String { Localization.translate(key: "StarGift.Value.Source.Telegram", hash: 0x3b958b50090eb048) }
        static func viewAllVariants(_ p1: String) -> String { Localization.translate(key: "StarGift.ViewAllVariants", hash: 0xc95953650c0c844a, [p1]) }
    }

    enum starList {
        static var tonWithdrawInfo: String { Localization.translate(key: "StarList.Ton.Withdraw.Info", hash: 0x072dbdd96779e4b9) }
    }

    enum starTransaction {
        static var giftRefundedInfo: String { Localization.translate(key: "StarTransaction.GiftRefundedInfo", hash: 0x880d78e8d251c6ce) }
    }

    enum stars {
        static var exampleAppsText: String { Localization.translate(key: "Stars.ExampleApps.Text", hash: 0xf0dd3c9dd367a3c7) }
        static func giftPreviewBuy(_ p1: String) -> String { Localization.translate(key: "Stars.GiftPreview.Buy", hash: 0x9aaed9ae658bcb7e, [p1]) }
        static func giftPreviewBuyMulti(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Stars.GiftPreview.BuyMulti_other", pluralHashes: .init(zeroHolder: 0x0f1d68bd7b6175ef, zero: 0x53da2a1b09aef206, one: 0xe4a47dc0a0fbb88e, two: 0xfd473b3c2330bf49, few: 0xc2ba09ba4bc0d2b0, many: 0x4023abef16a0e905, other: 0xb42320a3015d4dc0), [p1, p2]) }
        static func giftPreviewChannelDisplay(_ p1: String) -> String { Localization.translate(key: "Stars.GiftPreview.Channel.Display", hash: 0x11b45ee27ad54b85, [p1]) }
        static var giftPreviewCustomize: String { Localization.translate(key: "Stars.GiftPreview.Customize", hash: 0x3ea860d82656498f) }
        static func giftPreviewDisplay(_ p1: String) -> String { Localization.translate(key: "Stars.GiftPreview.Display", hash: 0xeb90d8a13468da30, [p1]) }
        static var giftPreviewHideMyName: String { Localization.translate(key: "Stars.GiftPreview.HideMyName", hash: 0x0af1aa7fc9f7ef35) }
        static func giftPreviewHideMyNameInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.GiftPreview.HideMyName.Info", hash: 0xea873fa6c679e941, [p1, p2]) }
        static var giftPreviewMessagePlaceholder: String { Localization.translate(key: "Stars.GiftPreview.MessagePlaceholder", hash: 0x2ed4dce050e18697) }
        static func giftPreviewSend(_ p1: String) -> String { Localization.translate(key: "Stars.GiftPreview.Send", hash: 0x38baa90118c0b0ff, [p1]) }
        static func giftPreviewSendMulti(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Stars.GiftPreview.SendMulti_other", pluralHashes: .init(zeroHolder: 0x08f477f9cb9f3283, zero: 0x8aa8a4d78b490c33, one: 0xad60c67f672499f5, two: 0x64bb7300189cdfc9, few: 0xf2274ef2a6f0623a, many: 0xc21296c87c2ca4c7, other: 0x9f11f07d319825de), [p1, p2]) }
        static var giftTitle: String { Localization.translate(key: "Stars.Gift.Title", hash: 0x7a5727ae1eb7bfce) }
        static func giftToFriends(_ p1: String) -> String { Localization.translate(key: "Stars.GiftToFriends", hash: 0x395e8ea534a22171, [p1]) }
        static var introTransactionTelegramBotApiTitle: String { Localization.translate(key: "Stars.Intro.Transaction.TelegramBotApi.Title", hash: 0x15ab7b02b6db6f8d) }
        static var promoHeader: String { Localization.translate(key: "Stars.Promo.Header", hash: 0x85d5d3675f8d323d) }
        static var promoHeaderInfo: String { Localization.translate(key: "Stars.Promo.HeaderInfo", hash: 0x268d07ceae64099e) }
        static var promoOption1Info: String { Localization.translate(key: "Stars.Promo.Option1.Info", hash: 0xa3b84ac61825eda9) }
        static var promoOption1Title: String { Localization.translate(key: "Stars.Promo.Option1.Title", hash: 0x447a342b0fca3afb) }
        static var promoOption2Info: String { Localization.translate(key: "Stars.Promo.Option2.Info", hash: 0xa82d69efea67a2f1) }
        static var promoOption2Title: String { Localization.translate(key: "Stars.Promo.Option2.Title", hash: 0x350b9e18fefb33e6) }
        static var promoOption3Info: String { Localization.translate(key: "Stars.Promo.Option3.Info", hash: 0x39eb42cab61a992a) }
        static var promoOption3Title: String { Localization.translate(key: "Stars.Promo.Option3.Title", hash: 0xa77994bd5be4bd96) }
        static var promoOption4Info: String { Localization.translate(key: "Stars.Promo.Option4.Info", hash: 0xbe285999616e3772) }
        static var promoOption4Title: String { Localization.translate(key: "Stars.Promo.Option4.Title", hash: 0xbf5cae9d40804343) }
        static func purchaseBotSubscribeAcceptMonth(_ p1: String) -> String { Localization.translate(key: "Stars.Purchase.BotSubscribe.Accept.Month", hash: 0x8475e5e95d6ce37c, [p1]) }
        static func purchaseBotSubscribeInfo(_ p1: String, _ p2: String, _ p3: Int) -> String { Localization.translate(key: "Stars.Purchase.BotSubscribe.Info_other", pluralHashes: .init(zeroHolder: 0x609973d709fbce0b, zero: 0x276977ad5bd84d20, one: 0x88299048d15e5e43, two: 0x66bafad7fb67aa81, few: 0x48563773501009c7, many: 0x2270ddb5c406586e, other: 0x0dcf435dd049b076), [p1, p2, p3]) }
        static func purchaseBotSubscribeSuccess(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.Purchase.BotSubscribe.Success", hash: 0x36607b84aa2fb422, [p1, p2]) }
        static var purchaseSubscribe: String { Localization.translate(key: "Stars.Purchase.Subscribe", hash: 0xf788ae245e208148) }
        static var purchaseSubscribeAction: String { Localization.translate(key: "Stars.Purchase.Subscribe.Action", hash: 0xe4b944cf1ac8f5fc) }
        static func purchaseSubscribeInfo(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Stars.Purchase.Subscribe.Info_other", pluralHashes: .init(zeroHolder: 0x6509c14692e7fb93, zero: 0x6c9bfa8769db6e05, one: 0x6e6709591e591af8, two: 0xb0385d5eb85dde6a, few: 0xa9a7c70f3cd6fb2f, many: 0x23e5f45f0d490eec, other: 0x5a2537d65d144d04), [p1, p2]) }
        static func purchaseSubscribeSuccess(_ p1: String) -> String { Localization.translate(key: "Stars.Purchase.Subscribe.Success", hash: 0x4bfebd98f10912ce, [p1]) }
        static var reactScreenAnonymous: String { Localization.translate(key: "Stars.ReactScreen.Anonymous", hash: 0x8730cd3ce4b6f9c5) }
        static var reactScreenFooter: String { Localization.translate(key: "Stars.ReactScreen.Footer", hash: 0x00c206eb0ff61d68) }
        static func reactScreenInfo(_ p1: String) -> String { Localization.translate(key: "Stars.ReactScreen.Info", hash: 0xfe7893f7e09ab2bf, [p1]) }
        static func reactScreenSend(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Stars.ReactScreen.Send_other", pluralHashes: .init(zeroHolder: 0x2a756d9a698c153c, zero: 0x4c4c2528c8b3d94a, one: 0x0498ea26acd4212f, two: 0x458469175d922343, few: 0xd869dab5c07fe420, many: 0x785268d4957e365f, other: 0xa07e796946000b3c), [p1, p2]) }
        static func reactScreenSentValue(_ p1: Int) -> String { Localization.translate(key: "Stars.ReactScreen.SentValue_other", pluralHashes: .init(zeroHolder: 0xfefff4f0186af06d, zero: 0xa08ed0cf37bda9cd, one: 0xfc11dc837c12d649, two: 0xb0e548da1327e4f6, few: 0x353be6a994e19d6a, many: 0x5b72267b801cfbbe, other: 0xe927e38d2c4cea1e), [p1]) }
        static var reactScreenShowMeInTop: String { Localization.translate(key: "Stars.ReactScreen.ShowMeInTop", hash: 0x40d06f10194013c4) }
        static var reactScreenTitle: String { Localization.translate(key: "Stars.ReactScreen.Title", hash: 0xb16f98cb92403d46) }
        static var reactScreenTopSenders: String { Localization.translate(key: "Stars.ReactScreen.TopSenders", hash: 0xa1c7d434e63f07b5) }
        static func starGiftTextConvertedIncoming(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Converted.Incoming", hash: 0x48965334765d2161, [p1]) }
        static func starGiftTextConvertedOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Converted.Outgoing", hash: 0x7e02f8365f811f94, [p1, p2]) }
        static func starGiftTextIncoming(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Incoming", hash: 0x9903dcaddebcd240, [p1]) }
        static var starGiftTextKeepOrHide: String { Localization.translate(key: "Stars.StarGift.Text.KeepOrHide", hash: 0x9d5bdf91d88390b3) }
        static var starGiftTextKeptOnPageIncoming: String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Incoming", hash: 0xe01b345938bdde5c) }
        static var starGiftTextKeptOnPageIncomingGifts: String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Incoming.Gifts", hash: 0x150ac98bc9267fd0) }
        static func starGiftTextKeptOnPageOutgoing(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Outgoing", hash: 0x7c8d61bb22a7999d, [p1]) }
        static var starGiftTextLink: String { Localization.translate(key: "Stars.StarGift.Text.Link", hash: 0x6ccbc49892bd688a) }
        static func starGiftTextOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Outgoing", hash: 0xc093190ff87f94b4, [p1, p2]) }
        static var subscriptionPeriodDaily: String { Localization.translate(key: "Stars.Subscription.Period.Daily", hash: 0x6a7f7a4b9e2b9700) }
        static var subscriptionPeriodMonthly: String { Localization.translate(key: "Stars.Subscription.Period.Monthly", hash: 0x9514551dd48e6acb) }
        static var subscriptionPeriodUnknown: String { Localization.translate(key: "Stars.Subscription.Period.Unknown", hash: 0x85928adb1d2464ee) }
        static var subscriptionPeriodWeekly: String { Localization.translate(key: "Stars.Subscription.Period.Weekly", hash: 0x5a0c0b2ce50effa6) }
        static func transactionCommission(_ p1: String) -> String { Localization.translate(key: "Stars.Transaction.Commission", hash: 0x7df5dd65d59c1c8c, [p1]) }
        static var transactionGift: String { Localization.translate(key: "Stars.Transaction.Gift", hash: 0xbb30bb23937e588b) }
        static var transactionGiftAuctionBid: String { Localization.translate(key: "Stars.Transaction.GiftAuctionBid", hash: 0xe6371393b9a799a1) }
        static var transactionGiftSimple: String { Localization.translate(key: "Stars.Transaction.GiftSimple", hash: 0xb715b1e915a39882) }
        static var transactionMediaPurchase: String { Localization.translate(key: "Stars.Transaction.MediaPurchase", hash: 0xb2ce22791faf159a) }
        static var transactionPaidReaction: String { Localization.translate(key: "Stars.Transaction.PaidReaction", hash: 0xe535fef2ad82183b) }
        static func transactionPremiumFor(_ p1: Int) -> String { Localization.translate(key: "Stars.Transaction.PremiumFor", hash: 0xfeb69b9468d62b3b, [p1]) }
        static var transactionReceivedGift: String { Localization.translate(key: "Stars.Transaction.ReceivedGift", hash: 0xd90eb01bef138fef) }
        static var transactionReceivedPrize: String { Localization.translate(key: "Stars.Transaction.ReceivedPrize", hash: 0xeb8f5c8c847c5382) }
        static var transactionTopUp: String { Localization.translate(key: "Stars.Transaction.TopUp", hash: 0xcabbffd3c8f075df) }
        static func transferMediaAnd(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.Transfer.MediaAnd", hash: 0x4a95c7e32658e103, [p1, p2]) }
        static func transferPhotos(_ p1: Int) -> String { Localization.translate(key: "Stars.Transfer.Photos_other", pluralHashes: .init(zeroHolder: 0x94705612aaa018ca, zero: 0xcdfceaadf4be16cb, one: 0x885be9bff887f60d, two: 0xfdec4c4442681bfa, few: 0x1156862a72c5bf0d, many: 0xe7d47fb2d583df74, other: 0xb21146421e2d6b4c), [p1]) }
        static var transferSinglePhoto: String { Localization.translate(key: "Stars.Transfer.SinglePhoto", hash: 0x1e8b15e3140a6a7c) }
        static var transferSingleVideo: String { Localization.translate(key: "Stars.Transfer.SingleVideo", hash: 0x5a2ba2de34cbcb9c) }
        static func transferVideos(_ p1: Int) -> String { Localization.translate(key: "Stars.Transfer.Videos_other", pluralHashes: .init(zeroHolder: 0x064d04df31d73f53, zero: 0x1c4d829a2168fa0e, one: 0x1e6de53ad60f22e5, two: 0x85257231e73f8ae6, few: 0xa0fe4730abfa4234, many: 0x1d302ec15166c06e, other: 0x42f87a372b36093d), [p1]) }
    }

    enum starsGift {
        static func previewLimitedText(_ p1: Int) -> String { Localization.translate(key: "StarsGift.Preview.Limited.Text", hash: 0xb701ab1acda1b243, [p1]) }
    }

    enum stickers {
        static var premium: String { Localization.translate(key: "Stickers.Premium", hash: 0xb92e736e6d399ceb) }
    }

    enum story {
        static var myInputShare: String { Localization.translate(key: "Story.MyInput.Share", hash: 0xad9bb98ad9780fac) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum tonAmountFormat {
        static func gram(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Gram", hash: 0x38f3539525e3120d, [p1]) }
        static func grams(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Grams", hash: 0xccf0134a1056b9d6, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonAdd: String { Localization.translate(key: "VoiceOver.Common.Add", hash: 0xd5d021055423d118) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonFilter: String { Localization.translate(key: "VoiceOver.Common.Filter", hash: 0xeddc373a1c42e2ed) }
        static var commonGift: String { Localization.translate(key: "VoiceOver.Common.Gift", hash: 0x24df779dbcbe762a) }
        static var commonInfo: String { Localization.translate(key: "VoiceOver.Common.Info", hash: 0xa0a7947335b909fa) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonLocked: String { Localization.translate(key: "VoiceOver.Common.Locked", hash: 0xdac4bec90ec5f1a8) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonNotSelected: String { Localization.translate(key: "VoiceOver.Common.NotSelected", hash: 0x268cc34a021ce27c) }
        static var commonOpen: String { Localization.translate(key: "VoiceOver.Common.Open", hash: 0x67ac904cc2b42615) }
        static var commonPinned: String { Localization.translate(key: "VoiceOver.Common.Pinned", hash: 0x202552adf3522fa7) }
        static var commonPremium: String { Localization.translate(key: "VoiceOver.Common.Premium", hash: 0xb11f449bea9e2d52) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
        static var commonTonAmount: String { Localization.translate(key: "VoiceOver.Common.TonAmount", hash: 0x37e296228c0cfced) }
        static func giftPriceFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Gift.PriceFrom", hash: 0x13e0bce056220986, [p1]) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
    }

    enum wallet {
        static var cardViewGramsUnit: String { Localization.translate(key: "Wallet.CardView.GramsUnit", hash: 0xf1f688436a06cd4c) }
        static var sendControllerDepositFunds: String { Localization.translate(key: "Wallet.SendController.DepositFunds", hash: 0x0f74b10f5bdc321c) }
    }

    enum walletUI {
        static var integrationAwaitOnchainConfirmation: String { Localization.translate(key: "WalletUI.Integration.AwaitOnchainConfirmation", hash: 0x1230a1647b2f9f35) }
        static var integrationOfferActionUnavailable: String { Localization.translate(key: "WalletUI.Integration.OfferActionUnavailable", hash: 0xab804f2e2b100aa0) }
        static var integrationSelfPurchase: String { Localization.translate(key: "WalletUI.Integration.SelfPurchase", hash: 0xb126f649af6d7cd9) }
        static var integrationTooManyAttempts: String { Localization.translate(key: "WalletUI.Integration.TooManyAttempts", hash: 0x311a6e020258d214) }
    }
}
