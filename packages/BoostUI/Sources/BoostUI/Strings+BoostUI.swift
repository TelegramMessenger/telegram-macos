import Foundation
import Localization

enum L {
    enum boost {
        static var getBoosts: String { Localization.translate(key: "Boost.GetBoosts", hash: 0xa8a9ce9958989d27) }
        static func giftToGetMoreInfo(_ p1: String) -> String { Localization.translate(key: "Boost.GiftToGetMore.Info", hash: 0x7d50c376e1c82def, [p1]) }
        static var giftToGetMoreTitle: String { Localization.translate(key: "Boost.GiftToGetMore.Title", hash: 0x8e605ef721162dc9) }
    }

    enum boostGift {
        static var additionalPrizes: String { Localization.translate(key: "BoostGift.AdditionalPrizes", hash: 0xc283d4c7912510fd) }
        static func additionalPrizesInfoForMonths(_ p1: Int) -> String { Localization.translate(key: "BoostGift.AdditionalPrizesInfoForMonths_other", pluralHashes: .init(zeroHolder: 0x45f5944dc258d2b6, zero: 0xf666b5b07f607b24, one: 0x5ef816188e402382, two: 0x92fa944d243dab1d, few: 0x7072b96284eff27a, many: 0x9afb640845520c62, other: 0xdb1c951836c3796d), [p1]) }
        static var additionalPrizesInfoOff: String { Localization.translate(key: "BoostGift.AdditionalPrizesInfoOff", hash: 0x7f220d7ac0771b64) }
        static func additionalPrizesInfoOn(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "BoostGift.AdditionalPrizesInfoOn", hash: 0xdf61361108ab2d67, [p1, p2, p3]) }
        static func additionalPrizesInfoSubscriptions(_ p1: Int) -> String { Localization.translate(key: "BoostGift.AdditionalPrizesInfoSubscriptions_other", pluralHashes: .init(zeroHolder: 0x937b8d87ff4e2b17, zero: 0x29265a1377d7ab07, one: 0x30e1e3c06105e3c3, two: 0xa8c4d5c390f2b905, few: 0xc266a08d3afac680, many: 0x51a443e352ad5b3c, other: 0x80caf8e9c87d0052), [p1]) }
        static func additionalPrizesInfoWithSubscriptions(_ p1: Int) -> String { Localization.translate(key: "BoostGift.AdditionalPrizesInfoWithSubscriptions_other", pluralHashes: .init(zeroHolder: 0x1ae02f7d5cbc2f2d, zero: 0x0d2ac3c7d933a39c, one: 0x4415ce6d2dedd1b4, two: 0x91ffd6959848c937, few: 0xd67e26ab7eb6fb8b, many: 0x0738da5ee6df02f8, other: 0x49f699df1d79414a), [p1]) }
        static var additionalPrizesPlaceholder: String { Localization.translate(key: "BoostGift.AdditionalPrizesPlaceholder", hash: 0xbaff97fd5929ced1) }
        static var startConfirmationStart: String { Localization.translate(key: "BoostGift.StartConfirmation.Start", hash: 0xe9da3ce5d37ec3b4) }
        static var startConfirmationText: String { Localization.translate(key: "BoostGift.StartConfirmation.Text", hash: 0x23ca502b61f20558) }
        static var startConfirmationTitle: String { Localization.translate(key: "BoostGift.StartConfirmation.Title", hash: 0x701931bf257760ac) }
        static var winners: String { Localization.translate(key: "BoostGift.Winners", hash: 0xa7b003959b247b41) }
        static var winnersInfo: String { Localization.translate(key: "BoostGift.WinnersInfo", hash: 0x5ee43bc24b3348fe) }
    }

    enum boostReassign {
        static func info(_ p1: String, _ p2: String) -> String { Localization.translate(key: "BoostReassign.Info", hash: 0x389468c6b8ea7612, [p1, p2]) }
        static var ok: String { Localization.translate(key: "BoostReassign.OK", hash: 0x7b0fb0758093887a) }
        static func statusAvailableIn(_ p1: String) -> String { Localization.translate(key: "BoostReassign.Status.AvailableIn", hash: 0xdeb5b0ff7bab40a9, [p1]) }
        static func statusExpiresOn(_ p1: String) -> String { Localization.translate(key: "BoostReassign.Status.ExpiresOn", hash: 0x0e47d480bb93d50f, [p1]) }
        static func success(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "BoostReassign.Success_other", pluralHashes: .init(zeroHolder: 0x240c34b92c659263, zero: 0xdd1a403cbcfd04b4, one: 0x243be6c906045b05, two: 0x876e15a2ba5574ff, few: 0xd6e912256df308b6, many: 0x9535ef314a92dcbe, other: 0x4db5ccfa6e229db4), [p1, p2]) }
        static var title: String { Localization.translate(key: "BoostReassign.Title", hash: 0xb1387b212a76cf57) }
    }

    enum channelBoost {
        static var additionalFeaturesText: String { Localization.translate(key: "ChannelBoost.AdditionalFeatures.Text", hash: 0xea0a53aef6174798) }
        static var additionalFeaturesTitle: String { Localization.translate(key: "ChannelBoost.AdditionalFeatures.Title", hash: 0x6dfd5251674a190b) }
        static var autotranslation: String { Localization.translate(key: "ChannelBoost.Autotranslation", hash: 0x8820770cc82dae5c) }
        static var boostChannel: String { Localization.translate(key: "ChannelBoost.BoostChannel", hash: 0xeab6910dbd0204d4) }
        static var boostGroup: String { Localization.translate(key: "ChannelBoost.BoostGroup", hash: 0x6f15b726148879f5) }
        static func boostedChannelMoreRequiredNew(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.BoostedChannelMoreRequired.New", hash: 0xeeb6b39cd38e1d7b, [p1]) }
        static func boostedChannelReachedLevelChannel(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.BoostedChannelReachedLevel.Channel", hash: 0x43811e17918f7258, [p1]) }
        static func boostedChannelReachedLevelGroup(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.BoostedChannelReachedLevel.Group", hash: 0x4198af0ad3c9311b, [p1]) }
        static func enableReactionsText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChannelBoost.EnableReactionsText", hash: 0x2f442172165aa936, [p1, p2]) }
        static func enableReactionsTextGroup(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChannelBoost.EnableReactionsText.Group", hash: 0x6be6cbc24ddf408f, [p1, p2]) }
        static func enableStoriesMoreRequired(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.EnableStoriesMoreRequired", hash: 0xe6a5aa20a0411f86, [p1]) }
        static var enabledStoriesForChannelText: String { Localization.translate(key: "ChannelBoost.EnabledStoriesForChannelText", hash: 0x3a6d8ace22aba18f) }
        static var helpUpgradeChannel: String { Localization.translate(key: "ChannelBoost.HelpUpgradeChannel", hash: 0x6d1ae69ea733b3d7) }
        static var helpUpgradeGroup: String { Localization.translate(key: "ChannelBoost.HelpUpgradeGroup", hash: 0x8b0369a59001570a) }
        static func increaseLimitTextChannel(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.IncreaseLimitText.Channel", hash: 0xd8ea6ecfa1d48e22, [p1]) }
        static func increaseLimitTextGroup(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.IncreaseLimitText.Group", hash: 0x461038cacd46de32, [p1]) }
        static func level(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.Level", hash: 0x06e1e84bca01b3bc, [p1]) }
        static var maxLevelReached: String { Localization.translate(key: "ChannelBoost.MaxLevelReached", hash: 0x0c1d3e9f82d310fe) }
        static func maxLevelReachedTextChannel(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.MaxLevelReachedText.Channel", hash: 0x20a643e6e1318a2b, [p1]) }
        static func maxLevelReachedTextGroup(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.MaxLevelReachedText.Group", hash: 0x3aa79fd5c145a39f, [p1]) }
        static func moreBoosts(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.MoreBoosts_other", pluralHashes: .init(zeroHolder: 0xa6bec2ab8796a135, zero: 0x67d496a0388d3309, one: 0x08c7f1fe2fa51ea2, two: 0x8799ffb865830c6e, few: 0x933d5d0f913adfda, many: 0xdb71d8c10e67a885, other: 0x90ebc82937134cdb), [p1]) }
        static var tableAudioTranscription: String { Localization.translate(key: "ChannelBoost.Table.AudioTranscription", hash: 0xe46fda2475cc2520) }
        static func tableCustomReactions(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.CustomReactions_other", pluralHashes: .init(zeroHolder: 0x25326fec21442466, zero: 0xe87c1e887ee10f36, one: 0x14298b6861084511, two: 0xa5c918e1c46833af, few: 0x0c6c6abd77dee618, many: 0xe431e82bd1d97e0a, other: 0x61930f8d766d7e4e), [p1]) }
        static var tableCustomWallpaper: String { Localization.translate(key: "ChannelBoost.Table.CustomWallpaper", hash: 0x74886e2cca04a66d) }
        static var tableCustomWallpaperGroup: String { Localization.translate(key: "ChannelBoost.Table.CustomWallpaper.Group", hash: 0xb234680878747113) }
        static var tableEmojiPack: String { Localization.translate(key: "ChannelBoost.Table.EmojiPack", hash: 0xb2de0476a4f8691e) }
        static var tableEmojiStatus: String { Localization.translate(key: "ChannelBoost.Table.EmojiStatus", hash: 0x241fccf8df19f23c) }
        static var tableHeadersLogo: String { Localization.translate(key: "ChannelBoost.Table.HeadersLogo", hash: 0x2458959c56918cef) }
        static func tableLevelUnlocks(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.LevelUnlocks_other", pluralHashes: .init(zeroHolder: 0xada9ef3d50d6b3a3, zero: 0x7f8956a521ca9aa8, one: 0xa47f1c154594b16c, two: 0x2b01e4b8a539021c, few: 0x3dc5f7dc8ffc961c, many: 0x81c53b8df4a31409, other: 0xcefa321863a4bce8), [p1]) }
        static func tableNameColor(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.NameColor_other", pluralHashes: .init(zeroHolder: 0xe0afecd503764466, zero: 0x184d958854163eb0, one: 0x066a17b7f2149fdf, two: 0xc430956b3d014506, few: 0x6517e843506e9062, many: 0x3bfb103996bb6ab1, other: 0x2021cd6d1d31c12a), [p1]) }
        static var tableNoAds: String { Localization.translate(key: "ChannelBoost.Table.NoAds", hash: 0xc46890c5fef393f8) }
        static func tableProfileColor(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.ProfileColor_other", pluralHashes: .init(zeroHolder: 0xd6c92952377003cd, zero: 0x5181b0614a6006bb, one: 0xbd67cb5e8716d3ce, two: 0xdc33635ae5f56fc4, few: 0xde445182388861e4, many: 0x19d58cb6680d8c87, other: 0x0f2d1001d011dc92), [p1]) }
        static func tableProfileColorGroup(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.ProfileColor.Group_other", pluralHashes: .init(zeroHolder: 0xaba6880bb5f67389, zero: 0x7d4c9bd6ca169217, one: 0xbd6e1d44df30e2de, two: 0xe057c9040274f331, few: 0x87deacdb5004d351, many: 0x8c5d64973196a6b6, other: 0xc22e86fee78e6db3), [p1]) }
        static var tableProfileLogo: String { Localization.translate(key: "ChannelBoost.Table.ProfileLogo", hash: 0x331b0e579f70a4d2) }
        static var tableProfileLogoGroup: String { Localization.translate(key: "ChannelBoost.Table.ProfileLogo.Group", hash: 0x7739eafcf7dbdc32) }
        static func tableStoriesPerDay(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.StoriesPerDay_other", pluralHashes: .init(zeroHolder: 0x77c43a0003e10399, zero: 0x68e533e4a85aa0af, one: 0x39670ba8a885bed3, two: 0xb697b201dd1bce9c, few: 0x668e6a162eefa7b2, many: 0x06f7f82312faa860, other: 0xa18f56358619cd64), [p1]) }
        static func tableStyleForHeaders(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.StyleForHeaders_other", pluralHashes: .init(zeroHolder: 0xf97f93213af4a526, zero: 0x777fad0527a9cbd1, one: 0x8c3378d7687985a2, two: 0x983ecc6b250b1f68, few: 0xf529e5fc3f5d6976, many: 0xe07f69ed182f05a8, other: 0xae4f75ec3bffc17a), [p1]) }
        static func tableWallpaper(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.Wallpaper_other", pluralHashes: .init(zeroHolder: 0x165cc14601c164e8, zero: 0xbab2a836427c6922, one: 0x8653166f7adc23f1, two: 0xe752dcc05cc71c2a, few: 0x83366782143f0ad5, many: 0xc9212b961c698ad7, other: 0xedd1c15e6a896155), [p1]) }
        static func tableWallpaperGroup(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Table.Wallpaper.Group_other", pluralHashes: .init(zeroHolder: 0x4a83c2ea9a3af401, zero: 0x861953035f00a94f, one: 0x28fb479baf26fc80, two: 0x570b6f1438faf311, few: 0x27e3c8d1300e7145, many: 0x30307374d0597863, other: 0xc64d5e785a4fe765), [p1]) }
        static func unblockSlowmodeGroupFull(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ChannelBoost.UnblockSlowmode.Group.Full_other", pluralHashes: .init(zeroHolder: 0x71f06912f1633e05, zero: 0xa4974b4483a6f8e4, one: 0xd8f23539af618864, two: 0x44d82543b8da5e37, few: 0x46438916d7d619f8, many: 0x754bd8a23eee5404, other: 0x8c302e225a7650cf), [p1, p2]) }
        static func unblockTextGroupFull(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ChannelBoost.UnblockText.Group.Full_other", pluralHashes: .init(zeroHolder: 0x94e3526a45b6028e, zero: 0xac6315c0751484c3, one: 0xd95227efb644e586, two: 0x37d770048a0cf842, few: 0x1a512b072db2273c, many: 0x56ffee6c76be0f79, other: 0x090291f3ff2cc668), [p1, p2]) }
        static func youBoostedChannel(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.YouBoostedChannel", hash: 0xe75ea9584f12ee66, [p1]) }
        static var youBoostedOtherChannel: String { Localization.translate(key: "ChannelBoost.YouBoostedOtherChannel", hash: 0xb3064c487559a785) }
        static func zeroLevelTextChannel(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.ZeroLevelText.Channel", hash: 0x4635691e3aecad0b, [p1]) }
        static func zeroLevelTextGroup(_ p1: String) -> String { Localization.translate(key: "ChannelBoost.ZeroLevelText.Group", hash: 0x7c1c943b78d3976f, [p1]) }
    }

    enum fragment {
        static var starsShowMore: String { Localization.translate(key: "Fragment.Stars.ShowMore", hash: 0x2e4c6e5dada13e54) }
    }

    enum giftLink {
        static var infoNotUsed: String { Localization.translate(key: "GiftLink.Info.NotUsed", hash: 0x90d9973ad99b85c4) }
        static var infoNotUsedInfo: String { Localization.translate(key: "GiftLink.Info.NotUsed.Info", hash: 0x1b8966187751610e) }
        static var infoUsed: String { Localization.translate(key: "GiftLink.Info.Used", hash: 0x6b42e0ef675cf90a) }
        static func infoUsedInfo(_ p1: String) -> String { Localization.translate(key: "GiftLink.Info.Used.Info", hash: 0x86989bb11853176f, [p1]) }
        static var noRecipient: String { Localization.translate(key: "GiftLink.NoRecipient", hash: 0x2e327c84ae55d3bd) }
        static func premiumDurationMonths(_ p1: Int) -> String { Localization.translate(key: "GiftLink.PremiumDuration.Months", hash: 0x6e3dc98d5fb08687, [p1]) }
        static var premiumDurationYear: String { Localization.translate(key: "GiftLink.PremiumDuration.Year", hash: 0xb526fc8b664d8087) }
        static var rowDate: String { Localization.translate(key: "GiftLink.Row.Date", hash: 0x484020e4842b6504) }
        static var rowFrom: String { Localization.translate(key: "GiftLink.Row.From", hash: 0x3230f52c8f06bb78) }
        static var rowGift: String { Localization.translate(key: "GiftLink.Row.Gift", hash: 0xb70b35118ebed98e) }
        static var rowReason: String { Localization.translate(key: "GiftLink.Row.Reason", hash: 0x40bc883ca166670e) }
        static var rowReasonGift: String { Localization.translate(key: "GiftLink.Row.Reason.Gift", hash: 0x5bc397ef728139e2) }
        static var rowReasonGiftJustGift: String { Localization.translate(key: "GiftLink.Row.Reason.Gift.JustGift", hash: 0x6cdda47ea58f5a51) }
        static var rowReasonGiveaway: String { Localization.translate(key: "GiftLink.Row.Reason.Giveaway", hash: 0xe11cae668d6cdb8d) }
        static var rowReasonGiveawayIncomplete: String { Localization.translate(key: "GiftLink.Row.Reason.Giveaway.Incomplete", hash: 0x863b204d15f29690) }
        static var rowTo: String { Localization.translate(key: "GiftLink.Row.To", hash: 0xbb27bd6c8dfa64af) }
        static var title: String { Localization.translate(key: "GiftLink.Title", hash: 0x2361ecf7fdaf89c6) }
        static var useLink: String { Localization.translate(key: "GiftLink.UseLink", hash: 0x392c93e438373546) }
        static var useSuccess: String { Localization.translate(key: "GiftLink.UseSuccess", hash: 0xa1ca36bb55c94e09) }
    }

    enum giveaway {
        static var alertCreated: String { Localization.translate(key: "Giveaway.Alert.Created", hash: 0x17f65563b876fa16) }
        static var channelsAdd: String { Localization.translate(key: "Giveaway.Channels.Add", hash: 0x9761f674a2d10d57) }
        static var channelsAddGroup: String { Localization.translate(key: "Giveaway.Channels.Add.Group", hash: 0xdb52b3509bcd8359) }
        static var channelsAddPrivateHeader: String { Localization.translate(key: "Giveaway.Channels.Add.Private.Header", hash: 0x20236959279246f0) }
        static var channelsAddPrivateHeaderGroup: String { Localization.translate(key: "Giveaway.Channels.Add.Private.Header.Group", hash: 0x71a21e2a359fa8e9) }
        static var channelsAddPrivateOk: String { Localization.translate(key: "Giveaway.Channels.Add.Private.Ok", hash: 0x9c37910f2415f469) }
        static var channelsAddPrivateOkGroup: String { Localization.translate(key: "Giveaway.Channels.Add.Private.Ok.Group", hash: 0xa5c93331f3a674e3) }
        static var channelsAddPrivateText: String { Localization.translate(key: "Giveaway.Channels.Add.Private.Text", hash: 0x5937c544aef07f67) }
        static var channelsAddPrivateTextGroup: String { Localization.translate(key: "Giveaway.Channels.Add.Private.Text.Group", hash: 0xd7e33a558733c31f) }
        static var channelsAddSelectChannel: String { Localization.translate(key: "Giveaway.Channels.Add.SelectChannel", hash: 0x3867b70dfc31bed0) }
        static func channelsBoostReceive(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Channels.BoostReceive_other", pluralHashes: .init(zeroHolder: 0xb9f86f2634f8da9f, zero: 0x2bc51b5be8e209c2, one: 0xc157af699e37c54a, two: 0x66cedd5f74974b3e, few: 0xbd25f5f71654bc2e, many: 0xe13d313053ea69e3, other: 0x79b2c00cecf7c296), [p1]) }
        static func channelsBoostReceiveGroup(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Channels.BoostReceive.Group_other", pluralHashes: .init(zeroHolder: 0xccc1853a18aee852, zero: 0x04ca66ab1a5cce78, one: 0x917928172ec72991, two: 0x50c63277b2268ca5, few: 0xa495e25ee4bad647, many: 0xabd90dc27ce0804a, other: 0x6855628599a71557), [p1]) }
        static var channelsContextRemove: String { Localization.translate(key: "Giveaway.Channels.Context.Remove", hash: 0x7d81547edb5ab6d4) }
        static var channelsHeader: String { Localization.translate(key: "Giveaway.Channels.Header", hash: 0xbb55c0643d5b7403) }
        static var channelsHeaderGroup: String { Localization.translate(key: "Giveaway.Channels.Header.Group", hash: 0xefa91ce61ea48f8d) }
        static var dateEnds: String { Localization.translate(key: "Giveaway.Date.Ends", hash: 0x4c2ffe3b9536169b) }
        static var dateInfo: String { Localization.translate(key: "Giveaway.Date.Info", hash: 0x086d5a45013ca1f8) }
        static var dateInfoGroup: String { Localization.translate(key: "Giveaway.Date.Info.Group", hash: 0xfa5e2a7e8b760e5d) }
        static var dateSelectDate: String { Localization.translate(key: "Giveaway.Date.SelectDate", hash: 0xf97b2ff22c6080c5) }
        static var dateSelectDateOK: String { Localization.translate(key: "Giveaway.Date.SelectDate.OK", hash: 0x312c6f060dc871d6) }
        static var dateTitle: String { Localization.translate(key: "Giveaway.Date.Title", hash: 0x57a72b25b69322db) }
        static var headerText: String { Localization.translate(key: "Giveaway.Header.Text", hash: 0x61609986e918d851) }
        static var headerTextGroup: String { Localization.translate(key: "Giveaway.Header.Text.Group", hash: 0xe0f1239bf394de3b) }
        static var headerTitle: String { Localization.translate(key: "Giveaway.Header.Title", hash: 0x1b4d3b7e70429e4c) }
        static var paymentOptionsInfo: String { Localization.translate(key: "Giveaway.PaymentOptions.Info", hash: 0x29927225727ecc1e) }
        static func paymentOptionsMonths(_ p1: Int) -> String { Localization.translate(key: "Giveaway.PaymentOptions.Months", hash: 0x9cf1da7832639aef, [p1]) }
        static var paymentOptionsReduceOK: String { Localization.translate(key: "Giveaway.PaymentOptions.Reduce.OK", hash: 0x6cf365598abe6161) }
        static func paymentOptionsReduceText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Giveaway.PaymentOptions.Reduce.Text", hash: 0x724e44388bdb68d3, [p1, p2]) }
        static var paymentOptionsReduceTitle: String { Localization.translate(key: "Giveaway.PaymentOptions.Reduce.Title", hash: 0x76f20f1439dc1c93) }
        static var paymentOptionsTitle: String { Localization.translate(key: "Giveaway.PaymentOptions.Title", hash: 0x849beb77441ba2a6) }
        static var paymentOptionsYear: String { Localization.translate(key: "Giveaway.PaymentOptions.Year", hash: 0x590b9c406b245209) }
        static var quantityHeader: String { Localization.translate(key: "Giveaway.Quantity.Header", hash: 0x95f16599abef54c1) }
        static var quantityInfo: String { Localization.translate(key: "Giveaway.Quantity.Info", hash: 0x5bf5b25a4c979b58) }
        static func quantityRight(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Quantity.Right_other", pluralHashes: .init(zeroHolder: 0x821a742f430651d9, zero: 0x6f8963b99cacca34, one: 0x99b5970da7944fd0, two: 0x7edb2398f780b592, few: 0x0a1df5e465690417, many: 0x793d1da9ead58ca8, other: 0xc3093d7913a80c49), [p1]) }
        static var receiverTypeAll: String { Localization.translate(key: "Giveaway.ReceiverType.All", hash: 0x8c62c820125fbaf0) }
        static func receiverTypeCountries(_ p1: Int) -> String { Localization.translate(key: "Giveaway.ReceiverType.Countries_other", pluralHashes: .init(zeroHolder: 0xec1d8b9e198db637, zero: 0x7540b134b30ac6ae, one: 0xac3e9a9becc34b71, two: 0xbdf3fc44568161ce, few: 0xd2fe35c55999f28f, many: 0x7b9ae0c0205ff71a, other: 0xcca3b54d98f809b9), [p1]) }
        static var receiverTypeCountriesZeroValueHolder: String { Localization.translate(key: "Giveaway.ReceiverType.Countries_ZeroValueHolder", hash: 0xec1d8b9e198db637) }
        static var receiverTypeInfo: String { Localization.translate(key: "Giveaway.ReceiverType.Info", hash: 0xef71c565385e3ffc) }
        static var receiverTypeNew: String { Localization.translate(key: "Giveaway.ReceiverType.New", hash: 0xe4c0001511445ee5) }
        static var receiverTypeTitle: String { Localization.translate(key: "Giveaway.ReceiverType.Title", hash: 0xf25105b9080b5c23) }
        static func starAmountPer(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Star.AmountPer_other", pluralHashes: .init(zeroHolder: 0xa338f8382173c1ff, zero: 0xb80a8fe2edfdfd7e, one: 0xadd7657d2378f7be, two: 0x6b809b9224e40c65, few: 0x26e73d84d5159323, many: 0x49055109499cd937, other: 0xfdd6e33e5bbee994), [p1]) }
        static var starChooseRandomly: String { Localization.translate(key: "Giveaway.Star.ChooseRandomly", hash: 0x2255df47c892802d) }
        static var starOptionsHeader: String { Localization.translate(key: "Giveaway.Star.Options.Header", hash: 0x53d29571c6572bd8) }
        static var starOptionsInfo: String { Localization.translate(key: "Giveaway.Star.OptionsInfo", hash: 0xca2717b1e5c43fbd) }
        static var starQuantityHeader: String { Localization.translate(key: "Giveaway.Star.Quantity.Header", hash: 0x30f1a5c78ef83d6f) }
        static var starQuantityInfo: String { Localization.translate(key: "Giveaway.Star.Quantity.Info", hash: 0x4361ff15ea94924d) }
        static func starsPrepaidDesc(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Stars.Prepaid.Desc_other", pluralHashes: .init(zeroHolder: 0x7f048e419dd7bc83, zero: 0xf6c4bccb57beae46, one: 0x36a0597308769dad, two: 0x82ebba0a0f0db227, few: 0xce3308cb4aecfa57, many: 0x6ca67baf190476ad, other: 0x452c5df1c3ef0b63), [p1]) }
        static func starsPrepaidTitle(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Stars.Prepaid.Title", hash: 0xafc089a38cbe435d, [p1]) }
        static var startGiveaway: String { Localization.translate(key: "Giveaway.StartGiveaway", hash: 0x4e3e46538a7cb39c) }
        static var title: String { Localization.translate(key: "Giveaway.Title", hash: 0x38052aabbdb7ddfa) }
        static var tooLongDate: String { Localization.translate(key: "Giveaway.TooLongDate", hash: 0x13bdafd20ad44c91) }
        static var typePremiumRandomText: String { Localization.translate(key: "Giveaway.Type.Premium.Random.Text", hash: 0x6b6950471197b8ef) }
        static var typePremiumTitle: String { Localization.translate(key: "Giveaway.Type.Premium.Title", hash: 0x101406d5a85c6a7e) }
        static func typePrepaidDesc(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Type.Prepaid.Desc", hash: 0xbae07481f8604212, [p1]) }
        static func typePrepaidTitle(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Type.Prepaid.Title", hash: 0xecb14eb36537b5ed, [p1]) }
        static var typeSpecificModalSelectUsers: String { Localization.translate(key: "Giveaway.Type.Specific.Modal.SelectUsers", hash: 0x409e316f2c3bab0a) }
        static var typeStarsText: String { Localization.translate(key: "Giveaway.Type.Stars.Text", hash: 0x12c691ed0fc7c932) }
        static var typeStarsTitle: String { Localization.translate(key: "Giveaway.Type.Stars.Title", hash: 0x7901e00c8461b9be) }
    }

    enum giveway {
        static var channelsInfo: String { Localization.translate(key: "Giveway.Channels.Info", hash: 0xa8e0cc7b7f82ad5f) }
        static var channelsInfoGroup: String { Localization.translate(key: "Giveway.Channels.Info.Group", hash: 0xb212d9e6ef63c70c) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
    }
}
