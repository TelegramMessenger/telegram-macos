import Foundation
import Localization

enum L {
    enum boost {
        static func badgeLevel(_ p1: Int) -> String { Localization.translate(key: "Boost.Badge.Level", hash: 0x687525b6bba71a83, [p1]) }
    }

    enum channel {
        static var boostsStatsGetBoostsViaGifts: String { Localization.translate(key: "Channel.BoostsStats.GetBoostsViaGifts", hash: 0x22ca1ca95914c561) }
        static var boostsStatsGetBoostsViaGiftsInfo: String { Localization.translate(key: "Channel.BoostsStats.GetBoostsViaGifts.Info", hash: 0xaac5ced03562d8f6) }
        static var boostsStatsGetBoostsViaGiftsInfoGroup: String { Localization.translate(key: "Channel.BoostsStats.GetBoostsViaGifts.Info.Group", hash: 0xba4eff01f420a9be) }
        static var boostsStatsPrepaidInfo: String { Localization.translate(key: "Channel.BoostsStats.Prepaid.Info", hash: 0x6b0bdfa2ec1a492c) }
        static var boostsStatsPrepaidTitle: String { Localization.translate(key: "Channel.BoostsStats.Prepaid.Title", hash: 0xbc888358d8f7501e) }
        static var statsOverviewStoryPrivateShares: String { Localization.translate(key: "Channel.Stats.Overview.Story.PrivateShares", hash: 0x8c5ed84b2ae59a7a) }
        static var statsOverviewViews: String { Localization.translate(key: "Channel.Stats.Overview.Views", hash: 0x01b2748634714979) }
    }

    enum channelBoost {
        static func boosterDuration(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Booster.Duration", hash: 0xe150cb2a0fc5ef29, [p1]) }
        static func boosterStars(_ p1: Int) -> String { Localization.translate(key: "ChannelBoost.Booster.Stars_other", pluralHashes: .init(zeroHolder: 0x1f76ad3c27f4d3c7, zero: 0x5bacacdcea31e908, one: 0x156161de77eeca02, two: 0x171c2acccf3d9fce, few: 0x22455ba8ea91c63e, many: 0x1943f1f77ad87daf, other: 0x739ada7dbaed526b), [p1]) }
        static var boosterToBeDistributed: String { Localization.translate(key: "ChannelBoost.Booster.ToBeDistributed", hash: 0x9d631e7e8c681564) }
        static var boosterUnclaimed: String { Localization.translate(key: "ChannelBoost.Booster.Unclaimed", hash: 0x3ba703c58dd60b67) }
    }

    enum channelStats {
        static var overview: String { Localization.translate(key: "ChannelStats.Overview", hash: 0x8404fd7e9c216382) }
        static var overviewEnabledNotifications: String { Localization.translate(key: "ChannelStats.Overview.EnabledNotifications", hash: 0x4959c5e0fc757f89) }
        static var overviewFollowers: String { Localization.translate(key: "ChannelStats.Overview.Followers", hash: 0x6ad1a5ae4ae259d1) }
        static var overviewReactionsPerPost: String { Localization.translate(key: "ChannelStats.Overview.ReactionsPerPost", hash: 0x0f71de824e6d1281) }
        static var overviewReactionsPerStory: String { Localization.translate(key: "ChannelStats.Overview.ReactionsPerStory", hash: 0x66a60bec0e3f3743) }
        static var overviewSharesPerPost: String { Localization.translate(key: "ChannelStats.Overview.SharesPerPost", hash: 0x5aa370870dc969ae) }
        static var overviewSharesPerStory: String { Localization.translate(key: "ChannelStats.Overview.SharesPerStory", hash: 0x7e96f1839c30c961) }
        static var overviewViewsPerPost: String { Localization.translate(key: "ChannelStats.Overview.ViewsPerPost", hash: 0x4c931352cdf0f0ff) }
        static var overviewViewsPerStory: String { Localization.translate(key: "ChannelStats.Overview.ViewsPerStory", hash: 0x3f446c2aaeac4103) }
        static var recentHeader: String { Localization.translate(key: "ChannelStats.Recent.Header", hash: 0x62c85b0c4ec7f549) }
        static var title: String { Localization.translate(key: "ChannelStats.Title", hash: 0x88e12a629ed3a8fa) }
        static func viewsCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x23e48bbcfedde4e8, zero: 0x326e561924315600, one: 0xd757e10e858ab9f0, two: 0x8e77ffd706aeab2b, few: 0x47900680a637fe23, many: 0xc7f7ef8505693747, other: 0x479cf2acaaa7ad62), [p1]) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum giveaway {
        static var boosterReasonGift: String { Localization.translate(key: "Giveaway.Booster.Reason.Gift", hash: 0x84f2b22a9246220f) }
        static var boosterReasonGiveaway: String { Localization.translate(key: "Giveaway.Booster.Reason.Giveaway", hash: 0xcaffdb1108f523cf) }
        static func starsPrepaidDesc(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Stars.Prepaid.Desc_other", pluralHashes: .init(zeroHolder: 0x7f048e419dd7bc83, zero: 0xf6c4bccb57beae46, one: 0x36a0597308769dad, two: 0x82ebba0a0f0db227, few: 0xce3308cb4aecfa57, many: 0x6ca67baf190476ad, other: 0x452c5df1c3ef0b63), [p1]) }
        static func starsPrepaidTitle(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Stars.Prepaid.Title", hash: 0xafc089a38cbe435d, [p1]) }
        static func typePrepaidDesc(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Type.Prepaid.Desc", hash: 0xbae07481f8604212, [p1]) }
        static func typePrepaidTitle(_ p1: Int) -> String { Localization.translate(key: "Giveaway.Type.Prepaid.Title", hash: 0xecb14eb36537b5ed, [p1]) }
    }

    enum groupStats {
        static var title: String { Localization.translate(key: "GroupStats.Title", hash: 0x3e0d88a123c810d8) }
    }

    enum peerInfo {
        static var actionMore: String { Localization.translate(key: "PeerInfo.Action.More", hash: 0x872e189131166062) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum stats {
        static var boosts: String { Localization.translate(key: "Stats.Boosts", hash: 0xa7db572daaff6a17) }
        static var boostsActionBoost: String { Localization.translate(key: "Stats.Boosts.Action.Boost", hash: 0x5f3da74365c2c28f) }
        static var boostsActionGiveaway: String { Localization.translate(key: "Stats.Boosts.Action.Giveaway", hash: 0x8e7e6b2453c9289a) }
        static var boostsActionInfo: String { Localization.translate(key: "Stats.Boosts.Action.Info", hash: 0x85b624f95ed27e60) }
        static func boostsBoosters(_ p1: Int) -> String { Localization.translate(key: "Stats.Boosts.Boosters_other", pluralHashes: .init(zeroHolder: 0xe90e35ea3e6cb30a, zero: 0xf78a0e8e875f406b, one: 0x67b4b07cdf3d8862, two: 0xb62f378973026863, few: 0x074f4a40da4e9ec9, many: 0xfe15bfb2da669f95, other: 0x533d09bf0df0b722), [p1]) }
        static var boostsBoostersInfo: String { Localization.translate(key: "Stats.Boosts.BoostersInfo", hash: 0x8cef0343c313a802) }
        static var boostsBoostersInfoGroup: String { Localization.translate(key: "Stats.Boosts.BoostersInfo.Group", hash: 0x1084f4a75254943b) }
        static var boostsBoostsToLevelUp: String { Localization.translate(key: "Stats.Boosts.BoostsToLevelUp", hash: 0x831d60e3f6e53911) }
        static var boostsExistingBoosts: String { Localization.translate(key: "Stats.Boosts.ExistingBoosts", hash: 0x620c029f51580ce5) }
        static func boostsExpiresOn(_ p1: String) -> String { Localization.translate(key: "Stats.Boosts.ExpiresOn", hash: 0x872221262bd181e5, [p1]) }
        static var boostsGroupInfo: String { Localization.translate(key: "Stats.Boosts.GroupInfo", hash: 0x6144ffdabfec5c88) }
        static var boostsLevel: String { Localization.translate(key: "Stats.Boosts.Level", hash: 0x7422083e7b0f7d99) }
        static var boostsLinkHeader: String { Localization.translate(key: "Stats.Boosts.LinkHeader", hash: 0x90fa00723f19c4ef) }
        static var boostsLinkInfo: String { Localization.translate(key: "Stats.Boosts.LinkInfo", hash: 0xf331dbc00d856375) }
        static var boostsLinkInfoGroup: String { Localization.translate(key: "Stats.Boosts.LinkInfo.Group", hash: 0xb89bd560723d8ae3) }
        static var boostsNoBoostersYet: String { Localization.translate(key: "Stats.Boosts.NoBoostersYet", hash: 0x99736d4da442b795) }
        static var boostsNoBoostersYetGroup: String { Localization.translate(key: "Stats.Boosts.NoBoostersYet.Group", hash: 0x02d5fda22f28e398) }
        static var boostsPremiumSubscribers: String { Localization.translate(key: "Stats.Boosts.PremiumSubscribers", hash: 0x2e83269062780cac) }
        static var boostsShowMore: String { Localization.translate(key: "Stats.Boosts.ShowMore", hash: 0x76740249b6913c3b) }
        static var groupMembers: String { Localization.translate(key: "Stats.GroupMembers", hash: 0xbe3ae77fc2c931f3) }
        static var groupMessages: String { Localization.translate(key: "Stats.GroupMessages", hash: 0xe829cdbbf6aebe35) }
        static var groupOverview: String { Localization.translate(key: "Stats.GroupOverview", hash: 0x4b4ba44747d36d9b) }
        static var groupPosters: String { Localization.translate(key: "Stats.GroupPosters", hash: 0xd2b972ec8d478ba8) }
        static var groupTopAdminsTitle: String { Localization.translate(key: "Stats.GroupTopAdminsTitle", hash: 0x6eec106350a0a21f) }
        static var groupTopInvitersTitle: String { Localization.translate(key: "Stats.GroupTopInvitersTitle", hash: 0x35344be1471048b8) }
        static var groupTopPostersTitle: String { Localization.translate(key: "Stats.GroupTopPostersTitle", hash: 0x404fe403278450b7) }
        static var groupViewers: String { Localization.translate(key: "Stats.GroupViewers", hash: 0x908bb0a0f199b194) }
        static var messagePrivateForwardsTitle: String { Localization.translate(key: "Stats.MessagePrivateForwardsTitle", hash: 0x0e83463e90aebf60) }
        static var messagePublicForwardsTitle: String { Localization.translate(key: "Stats.MessagePublicForwardsTitle", hash: 0x6ef113731a83a15f) }
        static var messagePublicForwardsTitleHeader: String { Localization.translate(key: "Stats.MessagePublicForwardsTitle.Header", hash: 0x67259333bb38adb4) }
        static var messageStatsStoryTitle: String { Localization.translate(key: "Stats.MessageStats.StoryTitle", hash: 0x811280bda540c682) }
        static var messageTitle: String { Localization.translate(key: "Stats.MessageTitle", hash: 0x0a0ab0816e26442b) }
        static func showMore(_ p1: Int) -> String { Localization.translate(key: "Stats.ShowMore_other", pluralHashes: .init(zeroHolder: 0xd7420be30009edac, zero: 0x1db5ad7ef556eaa3, one: 0x505683b3bc1de875, two: 0x12494df9691ba15c, few: 0x488ec1cf54809b0e, many: 0xcbbf1088906f660a, other: 0xafc04e20db3d6057), [p1]) }
        static var storyTitle: String { Localization.translate(key: "Stats.Story.Title", hash: 0x04fd0458f0db3a98) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static func boostProgress(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "VoiceOver.Boost.Progress", hash: 0xa3240e48b0ad62d8, [p1, p2, p3]) }
        static var chatUnknown: String { Localization.translate(key: "VoiceOver.Chat.Unknown", hash: 0x522e7d44ac850c86) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
    }
}
