import Foundation
import Localization

enum L {
    enum affilateProgram {
        static var earn: String { Localization.translate(key: "AffilateProgram.Earn", hash: 0xb5f5669c576e1bab) }
        static var earnInfo: String { Localization.translate(key: "AffilateProgram.Earn.Info", hash: 0xebba41f3764c70e5) }
    }

    enum boost {
        static func badgeLevel(_ p1: Int) -> String { Localization.translate(key: "Boost.Badge.Level", hash: 0x687525b6bba71a83, [p1]) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum collectibleItemInfo {
        static var buttonOpenInfo: String { Localization.translate(key: "CollectibleItemInfo.ButtonOpenInfo", hash: 0x763a2ae660149ed4) }
        static func phoneText(_ p1: String, _ p2: String, _ p3: String, _ p4: String, _ p5: String) -> String { Localization.translate(key: "CollectibleItemInfo.PhoneText", hash: 0x6f403d0d866093ad, [p1, p2, p3, p4, p5]) }
        static func phoneTitle(_ p1: String) -> String { Localization.translate(key: "CollectibleItemInfo.PhoneTitle", hash: 0x237ea64e9730bd87, [p1]) }
        static func usernameText(_ p1: String, _ p2: String, _ p3: String, _ p4: String, _ p5: String) -> String { Localization.translate(key: "CollectibleItemInfo.UsernameText", hash: 0xd5977ce372077e0f, [p1, p2, p3, p4, p5]) }
        static func usernameTitle(_ p1: String) -> String { Localization.translate(key: "CollectibleItemInfo.UsernameTitle", hash: 0x63e72689b17088be, [p1]) }
    }

    enum fragment {
        static var adsInfoBlockText: String { Localization.translate(key: "Fragment.AdsInfo.Block.Text", hash: 0xa9d12e3883a72a9f) }
        static var adsInfoBlockTitle: String { Localization.translate(key: "Fragment.AdsInfo.Block.Title", hash: 0xc64d61dc84dd40f4) }
        static var adsInfoOK: String { Localization.translate(key: "Fragment.AdsInfo.OK", hash: 0x6d819e0ae30f9e76) }
        static var adsInfoOption1Info: String { Localization.translate(key: "Fragment.AdsInfo.Option1.Info", hash: 0xfdc217e2a5886812) }
        static var adsInfoOption1Title: String { Localization.translate(key: "Fragment.AdsInfo.Option1.Title", hash: 0x0f4ed82150aa76eb) }
        static func adsInfoOption2Info(_ p1: String) -> String { Localization.translate(key: "Fragment.AdsInfo.Option2.Info", hash: 0xbbb97f264772e660, [p1]) }
        static var adsInfoOption2Title: String { Localization.translate(key: "Fragment.AdsInfo.Option2.Title", hash: 0xc2bde28b9373928d) }
        static var adsInfoOption3Info: String { Localization.translate(key: "Fragment.AdsInfo.Option3.Info", hash: 0x4c3c7b46f827f13a) }
        static var adsInfoOption3Title: String { Localization.translate(key: "Fragment.AdsInfo.Option3.Title", hash: 0x06283790bc665c79) }
        static var adsInfoText: String { Localization.translate(key: "Fragment.AdsInfo.Text", hash: 0x5ba3760418f74df3) }
        static var adsInfoTitle: String { Localization.translate(key: "Fragment.AdsInfo.Title", hash: 0x3f361229fbe8bba3) }
        static var starAmountPlaceholder: String { Localization.translate(key: "Fragment.Star.AmountPlaceholder", hash: 0x3953440ffee06148) }
        static var starWithdraw: String { Localization.translate(key: "Fragment.Star.Withdraw", hash: 0x2d73808f3b4005a5) }
        static func starWithdrawInput(_ p1: String) -> String { Localization.translate(key: "Fragment.Star.WithdrawInput", hash: 0xc04b6db459ccbb5c, [p1]) }
        static var starWithdrawPlaceholder: String { Localization.translate(key: "Fragment.Star.WithdrawPlaceholder", hash: 0xa62913c4a033c702) }
        static var starsAvailableBalance: String { Localization.translate(key: "Fragment.Stars.AvailableBalance", hash: 0x6f1ad417025ff07c) }
        static var starsBalanceTitle: String { Localization.translate(key: "Fragment.Stars.BalanceTitle", hash: 0xa4f61f3f6a4c5b31) }
        static func starsMaxWithdraw(_ p1: Int) -> String { Localization.translate(key: "Fragment.Stars.MaxWithdraw", hash: 0xce17c4cfe41b0b45, [p1]) }
        static func starsMinWithdraw(_ p1: Int) -> String { Localization.translate(key: "Fragment.Stars.MinWithdraw", hash: 0x8d6c771c22028b12, [p1]) }
        static var starsOvervew: String { Localization.translate(key: "Fragment.Stars.Overvew", hash: 0x859c2de5264a739d) }
        static var starsRevenueTitle: String { Localization.translate(key: "Fragment.Stars.RevenueTitle", hash: 0x63d1acfe32c66ac5) }
        static var starsShowMore: String { Localization.translate(key: "Fragment.Stars.ShowMore", hash: 0x2e4c6e5dada13e54) }
        static var starsTitle: String { Localization.translate(key: "Fragment.Stars.Title", hash: 0x4608a215aa72df77) }
        static var starsTotalCurrent: String { Localization.translate(key: "Fragment.Stars.TotalCurrent", hash: 0x6486615cc3ad5e50) }
        static var starsWithdrawInfo: String { Localization.translate(key: "Fragment.Stars.WithdrawInfo", hash: 0x196b93dba5d35220) }
    }

    enum fragmentMonetization {
        static var controllerWithdrawMinimum: String { Localization.translate(key: "FragmentMonetization.Controller.WithdrawMinimum", hash: 0x3040949eb1ab7747) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum monetization {
        static var adRevenueTitle: String { Localization.translate(key: "Monetization.AdRevenueTitle", hash: 0x36200cd5ca5db58a) }
        static var balanceComingLaterInfo: String { Localization.translate(key: "Monetization.Balance.ComingLaterInfo", hash: 0xfe66ea8b68db089e) }
        static var balanceInfo: String { Localization.translate(key: "Monetization.BalanceInfo", hash: 0xf6562770babdb5a6) }
        static var balanceTitle: String { Localization.translate(key: "Monetization.BalanceTitle", hash: 0xa9a4e72f1840c589) }
        static var balanceWithdrawStars: String { Localization.translate(key: "Monetization.BalanceWithdraw.Stars", hash: 0x55f6069fea044e14) }
        static var balanceWithdrawTon: String { Localization.translate(key: "Monetization.BalanceWithdraw.Ton", hash: 0x877d942b233df738) }
        static func header(_ p1: String) -> String { Localization.translate(key: "Monetization.Header", hash: 0xb80f7fe49820c07c, [p1]) }
        static func headerBot(_ p1: String) -> String { Localization.translate(key: "Monetization.Header.Bot", hash: 0x17120e39b144cb3c, [p1]) }
        static var impressionsTitle: String { Localization.translate(key: "Monetization.ImpressionsTitle", hash: 0xde61cbee144ba5c4) }
        static var introAdsText: String { Localization.translate(key: "Monetization.Intro.Ads.Text", hash: 0x7e1264e6b642f3f0) }
        static var introAdsTitle: String { Localization.translate(key: "Monetization.Intro.Ads.Title", hash: 0x5db0cbabb8e4d887) }
        static var introBotAdsText: String { Localization.translate(key: "Monetization.IntroBot.Ads.Text", hash: 0x13cb0ed0ef979b27) }
        static var introBotTitle: String { Localization.translate(key: "Monetization.IntroBot.Title", hash: 0x51450f2689a1bd07) }
        static var introInfoText: String { Localization.translate(key: "Monetization.Intro.Info.Text", hash: 0xa2243276ee9bb8dc) }
        static func introInfoTitle(_ p1: String) -> String { Localization.translate(key: "Monetization.Intro.Info.Title", hash: 0x89e4c14f0a11baf9, [p1]) }
        static func introSplitText(_ p1: String) -> String { Localization.translate(key: "Monetization.Intro.Split.Text", hash: 0x88f0507a6ce9ed8d, [p1]) }
        static var introSplitTitle: String { Localization.translate(key: "Monetization.Intro.Split.Title", hash: 0x799aaeaefc4dc27e) }
        static var introTitle: String { Localization.translate(key: "Monetization.Intro.Title", hash: 0x1571c1ef913f7404) }
        static var introUnderstood: String { Localization.translate(key: "Monetization.Intro.Understood", hash: 0x36d9154435c6247c) }
        static var introWithdrawalText: String { Localization.translate(key: "Monetization.Intro.Withdrawal.Text", hash: 0x1545f4b2d159c76e) }
        static var introWithdrawalTitle: String { Localization.translate(key: "Monetization.Intro.Withdrawal.Title", hash: 0x4fc36f63c57cb7dd) }
        static var overviewAvailable: String { Localization.translate(key: "Monetization.Overview.Available", hash: 0x3660c9c0570d6440) }
        static var overviewTitle: String { Localization.translate(key: "Monetization.OverviewTitle", hash: 0xed8f0181da804b53) }
        static var overviewTotal: String { Localization.translate(key: "Monetization.Overview.Total", hash: 0xe4c0cad30db53929) }
        static var switchOffAds: String { Localization.translate(key: "Monetization.SwitchOffAds", hash: 0x4eaa0d888ae602ca) }
        static var switchOffAdsInfo: String { Localization.translate(key: "Monetization.SwitchOffAdsInfo", hash: 0x32d9f6fa0d031a30) }
        static var transactionFailed: String { Localization.translate(key: "Monetization.Transaction.Failed", hash: 0x511229f0c2ba6ad2) }
        static var transactionPending: String { Localization.translate(key: "Monetization.Transaction.Pending", hash: 0xa1096e8b67940f33) }
        static var transactionsStars: String { Localization.translate(key: "Monetization.Transactions.Stars", hash: 0x9827ebf1cd2526be) }
        static var transactionsTON: String { Localization.translate(key: "Monetization.Transactions.TON", hash: 0xf3ec175227ee0527) }
        static var transactionsTitle: String { Localization.translate(key: "Monetization.TransactionsTitle", hash: 0x442cacdeb9d344d3) }
        static var withdrawEnterPasswordText: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Text", hash: 0x04eb5ae53eeca11c) }
        static var withdrawEnterPasswordTitle: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Title", hash: 0xc50164f619dee3cc) }
        static var withdrawErrorText: String { Localization.translate(key: "Monetization.Withdraw.Error.Text", hash: 0x9d41ebd7395a37d9) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum search {
        static var adAboutRemove: String { Localization.translate(key: "Search.Ad.About.Remove", hash: 0xcb18ccf80c5d3e16) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum star {
        static var listRefund: String { Localization.translate(key: "Star.List.Refund", hash: 0x9ed4bc352e5d62a6) }
        static var listTransactionAds: String { Localization.translate(key: "Star.List.Transaction.Ads", hash: 0x4ea4d5bf3bf48383) }
        static var listTransactionAppStore: String { Localization.translate(key: "Star.List.Transaction.AppStore", hash: 0x641142c6bcc0187d) }
        static var listTransactionFragment: String { Localization.translate(key: "Star.List.Transaction.Fragment", hash: 0xe388f70c53af38cb) }
        static var listTransactionPlayMarket: String { Localization.translate(key: "Star.List.Transaction.PlayMarket", hash: 0x7bb7adf95434a264) }
        static var listTransactionPremiumBot: String { Localization.translate(key: "Star.List.Transaction.PremiumBot", hash: 0x2265c119dd625b01) }
        static var listTransactionUnknown: String { Localization.translate(key: "Star.List.Transaction.Unknown", hash: 0xacdc7588c0383c98) }
        static var listTransactionsAll: String { Localization.translate(key: "Star.List.Transactions.All", hash: 0x795743efd1a064a8) }
        static var listTransactionsIncoming: String { Localization.translate(key: "Star.List.Transactions.Incoming", hash: 0xf6b40f5cfbcb5692) }
        static var listTransactionsOutgoing: String { Localization.translate(key: "Star.List.Transactions.Outgoing", hash: 0xae7059b2732a8dca) }
        static var listTransactionsShowMore: String { Localization.translate(key: "Star.List.Transactions.ShowMore", hash: 0x94d6c3274806e586) }
        static func purchaseBalance(_ p1: String) -> String { Localization.translate(key: "Star.Purchase.Balance", hash: 0x5b6f3c6f1415720c, [p1]) }
        static func transactionBroadcastMessages(_ p1: Int) -> String { Localization.translate(key: "Star.Transaction.BroadcastMessages_other", pluralHashes: .init(zeroHolder: 0x097696a2117489dc, zero: 0x2776474f901c25b8, one: 0x2c7a4fb1826f8851, two: 0xcf444be49565e21b, few: 0xb953c37c38033835, many: 0xaf3f56e1d3a9381a, other: 0xb424f5a7a91a9c79), [p1]) }
        static var transactionGiftPurchase: String { Localization.translate(key: "Star.Transaction.GiftPurchase", hash: 0x626f434386b7f603) }
        static var transactionGiftSale: String { Localization.translate(key: "Star.Transaction.GiftSale", hash: 0xebeb614fc1d93e4c) }
        static func transactionMessageFee(_ p1: Int) -> String { Localization.translate(key: "Star.Transaction.MessageFee_other", pluralHashes: .init(zeroHolder: 0x3f36af43390d12fc, zero: 0xf241c70be716d322, one: 0x25bc163e740d45db, two: 0x643399209245c39b, few: 0xfd90901ea984fe61, many: 0xcfb08434ecd988a7, other: 0xa2afe4c24602d2d9), [p1]) }
    }

    enum stars {
        static var balanceBuyAds: String { Localization.translate(key: "Stars.Balance.BuyAds", hash: 0x875814f1a39b4803) }
        static var introTransactionTelegramBotApiTitle: String { Localization.translate(key: "Stars.Intro.Transaction.TelegramBotApi.Title", hash: 0x15ab7b02b6db6f8d) }
        static var subscriptionPeriodDaily: String { Localization.translate(key: "Stars.Subscription.Period.Daily", hash: 0x6a7f7a4b9e2b9700) }
        static var subscriptionPeriodMonthly: String { Localization.translate(key: "Stars.Subscription.Period.Monthly", hash: 0x9514551dd48e6acb) }
        static var subscriptionPeriodUnknown: String { Localization.translate(key: "Stars.Subscription.Period.Unknown", hash: 0x85928adb1d2464ee) }
        static var subscriptionPeriodWeekly: String { Localization.translate(key: "Stars.Subscription.Period.Weekly", hash: 0x5a0c0b2ce50effa6) }
        static func transactionCommission(_ p1: String) -> String { Localization.translate(key: "Stars.Transaction.Commission", hash: 0x7df5dd65d59c1c8c, [p1]) }
        static var transactionGift: String { Localization.translate(key: "Stars.Transaction.Gift", hash: 0xbb30bb23937e588b) }
        static var transactionGiftAuctionBid: String { Localization.translate(key: "Stars.Transaction.GiftAuctionBid", hash: 0xe6371393b9a799a1) }
        static var transactionMediaPurchase: String { Localization.translate(key: "Stars.Transaction.MediaPurchase", hash: 0xb2ce22791faf159a) }
        static var transactionPaidReaction: String { Localization.translate(key: "Stars.Transaction.PaidReaction", hash: 0xe535fef2ad82183b) }
        static func transactionPremiumFor(_ p1: Int) -> String { Localization.translate(key: "Stars.Transaction.PremiumFor", hash: 0xfeb69b9468d62b3b, [p1]) }
        static var transactionReceivedGift: String { Localization.translate(key: "Stars.Transaction.ReceivedGift", hash: 0xd90eb01bef138fef) }
        static var transactionReceivedPrize: String { Localization.translate(key: "Stars.Transaction.ReceivedPrize", hash: 0xeb8f5c8c847c5382) }
        static var transactionTopUp: String { Localization.translate(key: "Stars.Transaction.TopUp", hash: 0xcabbffd3c8f075df) }
    }

    enum stats {
        static var monetization: String { Localization.translate(key: "Stats.Monetization", hash: 0x83d8e915a0c6b3ef) }
        static var ton: String { Localization.translate(key: "Stats.Ton", hash: 0x2b0aa0c9b4561817) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
    }
}
