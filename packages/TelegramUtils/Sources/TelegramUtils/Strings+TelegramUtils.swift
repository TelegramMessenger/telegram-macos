import Foundation
import Localization

enum L {
    enum appUpdate {
        static func updatedTo(_ p1: String) -> String { Localization.translate(key: "AppUpdate.UpdatedTo", hash: 0xbb5607c6b63f9ed2, [p1]) }
    }

    enum call {
        static func shortMinutes(_ p1: Int) -> String { Localization.translate(key: "Call.ShortMinutes_other", pluralHashes: .init(zeroHolder: 0xba86a87ec3e378dc, zero: 0x26257755dad39c3a, one: 0x7b4d2fc7fa5a67f8, two: 0x30ad049dfdde29c2, few: 0xe653b317dc876fc8, many: 0x49aac44562e3249e, other: 0xb9b6e4ddec3bef34), [p1]) }
        static func shortSeconds(_ p1: Int) -> String { Localization.translate(key: "Call.ShortSeconds_other", pluralHashes: .init(zeroHolder: 0x500c10938185fbe9, zero: 0x547ac9158e06761b, one: 0x4dc9cffbd7ede888, two: 0xcfb16aab2abd022c, few: 0x6e4bcdeac86efd99, many: 0x73da5f64fba5fe40, other: 0x34ba9d21e511447d), [p1]) }
    }

    enum channel {
        static func slowModeToolTip(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.SlowMode.ToolTip", hash: 0xac30f68c82d5cc5d, [p1, p2]) }
    }

    enum chat {
        static var pollTypeAnonymous: String { Localization.translate(key: "Chat.Poll.Type.Anonymous", hash: 0x26f3cd6433aa54d0) }
        static var pollTypeAnonymousQuiz: String { Localization.translate(key: "Chat.Poll.Type.AnonymousQuiz", hash: 0xb30df96bbdaecdd2) }
        static var pollTypeClosed: String { Localization.translate(key: "Chat.Poll.Type.Closed", hash: 0xd8b3ed45ce26fab1) }
        static var pollTypePublic: String { Localization.translate(key: "Chat.Poll.Type.Public", hash: 0x94367df13cf59f44) }
        static var pollTypeQuiz: String { Localization.translate(key: "Chat.Poll.Type.Quiz", hash: 0xa922330e9ab2bc01) }
    }

    enum chatList {
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
        static var filterArchive: String { Localization.translate(key: "ChatList.Filter.Archive", hash: 0x3dcf490d5a09d52b) }
        static var filterBots: String { Localization.translate(key: "ChatList.Filter.Bots", hash: 0x985d2b060c18757b) }
        static var filterChannels: String { Localization.translate(key: "ChatList.Filter.Channels", hash: 0xedf1ec31eeccbe72) }
        static var filterContacts: String { Localization.translate(key: "ChatList.Filter.Contacts", hash: 0xf19539a2071e3415) }
        static var filterExistingChats: String { Localization.translate(key: "ChatList.Filter.ExistingChats", hash: 0x482a14cf8f9ddc3a) }
        static var filterGroups: String { Localization.translate(key: "ChatList.Filter.Groups", hash: 0x2e6880b42a5391f3) }
        static var filterMiniApps: String { Localization.translate(key: "ChatList.Filter.MiniApps", hash: 0xb39d43ff63889671) }
        static var filterMutedChats: String { Localization.translate(key: "ChatList.Filter.MutedChats", hash: 0xa091afd4ca35590a) }
        static var filterNewChats: String { Localization.translate(key: "ChatList.Filter.NewChats", hash: 0xd9b5e724beae1c2d) }
        static var filterNonContacts: String { Localization.translate(key: "ChatList.Filter.NonContacts", hash: 0x6362fc2b6427f364) }
        static var filterPremiumUsers: String { Localization.translate(key: "ChatList.Filter.PremiumUsers", hash: 0xdc83e385e43f9721) }
        static var filterReadChats: String { Localization.translate(key: "ChatList.Filter.ReadChats", hash: 0xe2f7debcbc51fda1) }
    }

    enum lastSeen {
        static func hoursAgo(_ p1: Int) -> String { Localization.translate(key: "LastSeen.HoursAgo_other", pluralHashes: .init(zeroHolder: 0x3d2ec8d8f4b17a8f, zero: 0xa5901344a132728f, one: 0x369bff51a232a23d, two: 0x5a587f245c2d5a00, few: 0xe4378de56e669e4b, many: 0x2e38a8a258d78b99, other: 0x86a0ff5f4ee6a005), [p1]) }
    }

    enum peer {
        static func activityChatChoosingSticker(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.ChoosingSticker", hash: 0xca158e40949d3106, [p1]) }
        static func activityChatEnjoyingAnimations(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Peer.Activity.Chat.EnjoyingAnimations", hash: 0xf924ebc0dc72623a, [p1, p2]) }
        static func activityChatMultiChoosingSticker1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.ChoosingSticker1", hash: 0xe06e9d024ae6edfb, [p1, p2]) }
        static func activityChatMultiPlayingGame1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.PlayingGame1", hash: 0xc14c8195fad4bc1d, [p1, p2]) }
        static func activityChatMultiRecordingAudio1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.RecordingAudio1", hash: 0xe0a831245cb99403, [p1, p2]) }
        static func activityChatMultiRecordingVideo1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.RecordingVideo1", hash: 0x05121fcf6e7772a0, [p1, p2]) }
        static func activityChatMultiSendingFile1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.SendingFile1", hash: 0x28dbd3cb52dc1323, [p1, p2]) }
        static func activityChatMultiSendingPhoto1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.SendingPhoto1", hash: 0x120c41c48babf4cb, [p1, p2]) }
        static func activityChatMultiSendingVideo1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.SendingVideo1", hash: 0x71a77ba037363354, [p1, p2]) }
        static func activityChatMultiTypingText1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.TypingText1", hash: 0x957ce304f8799867, [p1, p2]) }
        static func activityChatPlayingGame(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.PlayingGame", hash: 0x0e618449a93ce33d, [p1]) }
        static func activityChatRecordingAudio(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.RecordingAudio", hash: 0xcf27d2de3f6ee4b6, [p1]) }
        static func activityChatRecordingVideo(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.RecordingVideo", hash: 0xece5079452e43cd1, [p1]) }
        static func activityChatSendingFile(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.SendingFile", hash: 0x88719a291f33eab3, [p1]) }
        static func activityChatSendingPhoto(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.SendingPhoto", hash: 0x4abe199dea3b3e19, [p1]) }
        static func activityChatSendingVideo(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.SendingVideo", hash: 0x5b7dcdc890a4601a, [p1]) }
        static func activityChatTypingText(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.TypingText", hash: 0xb141478b9fa7016c, [p1]) }
        static var activityUserChoosingSticker: String { Localization.translate(key: "Peer.Activity.User.ChoosingSticker", hash: 0xa4ed8d3702a8a3db) }
        static func activityUserEnjoyingAnimations(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.User.EnjoyingAnimations", hash: 0x3ea9a6634bf06566, [p1]) }
        static var activityUserPlayingGame: String { Localization.translate(key: "Peer.Activity.User.PlayingGame", hash: 0x8b53e6f783fbbd3d) }
        static var activityUserRecordingAudio: String { Localization.translate(key: "Peer.Activity.User.RecordingAudio", hash: 0xf146038802b12a23) }
        static var activityUserRecordingVideo: String { Localization.translate(key: "Peer.Activity.User.RecordingVideo", hash: 0xe6945299bbb6dd71) }
        static var activityUserSendingFile: String { Localization.translate(key: "Peer.Activity.User.SendingFile", hash: 0x310b88e7112f7851) }
        static var activityUserSendingPhoto: String { Localization.translate(key: "Peer.Activity.User.SendingPhoto", hash: 0xed419aff3ac87090) }
        static var activityUserSendingVideo: String { Localization.translate(key: "Peer.Activity.User.SendingVideo", hash: 0x779f3189dd304009) }
        static var activityUserTypingText: String { Localization.translate(key: "Peer.Activity.User.TypingText", hash: 0x06cd63287f26756d) }
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var repliesNotifications: String { Localization.translate(key: "Peer.RepliesNotifications", hash: 0x83ecb199c9aabd90) }
        static var reportStory: String { Localization.translate(key: "Peer.ReportStory", hash: 0xee11e438f93230e7) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
        static var serviceNotifications: String { Localization.translate(key: "Peer.ServiceNotifications", hash: 0x8f3123a5458528dd) }
        static var statusChannel: String { Localization.translate(key: "Peer.Status.channel", hash: 0xadae555405160567) }
        static var statusGroup: String { Localization.translate(key: "Peer.Status.group", hash: 0x91ac907c01486bac) }
        static var statusJustNow: String { Localization.translate(key: "Peer.Status.justNow", hash: 0x6d7fcc9798a8372e) }
        static var statusLastMonth: String { Localization.translate(key: "Peer.Status.lastMonth", hash: 0xbf1e43d0aeee9265) }
        static func statusLastSeenAt(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Peer.Status.LastSeenAt", hash: 0x4a15e3fd491be7ff, [p1, p2]) }
        static var statusLastWeek: String { Localization.translate(key: "Peer.Status.lastWeek", hash: 0xfa1756a89f9ab431) }
        static var statusLongTimeAgo: String { Localization.translate(key: "Peer.Status.longTimeAgo", hash: 0x810e87b2664c3049) }
        static func statusMember(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Member_other", pluralHashes: .init(zeroHolder: 0x4e0c89800fd4169b, zero: 0x6eb098fbe0a7be4a, one: 0x7486ce378d6dc15c, two: 0x388c5d3ea2598cfc, few: 0xfca0c9f78d108f47, many: 0x58dcfb977a561624, other: 0x5f16edc4826ee504), [p1]) }
        static func statusMemberOnline(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Member.Online_other", pluralHashes: .init(zeroHolder: 0xb8f329d624630164, zero: 0xdde0dba135990f05, one: 0xe7b99d9b3c2fb115, two: 0x704b59338b5a9294, few: 0x01ffa947e18220cf, many: 0x6f064185529673a5, other: 0xe28fe3523d58ec2b), [p1]) }
        static func statusMinAgo(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.minAgo_other", pluralHashes: .init(zeroHolder: 0x882f458edd792938, zero: 0x39dc66c700f78499, one: 0x963e0bd561c9e788, two: 0x168be919ae6b83f2, few: 0x138c1a4db0489440, many: 0x210336a3643c4f55, other: 0x8a424cd381f485c2), [p1]) }
        static var statusOnline: String { Localization.translate(key: "Peer.Status.online", hash: 0x4c12952407fac4c9) }
        static var statusRecently: String { Localization.translate(key: "Peer.Status.recently", hash: 0x99e4acbdcaf99bdc) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
        static var statusToday: String { Localization.translate(key: "Peer.Status.Today", hash: 0x93cbab29c5317cd5) }
        static func statusUsers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Users_other", pluralHashes: .init(zeroHolder: 0x811a2920e1583954, zero: 0x7bb12544f5d8f83d, one: 0x6bd95f2a21246cea, two: 0x6a5d67ab61afc628, few: 0x0e01d80cbe4d6f85, many: 0x32f6f0e83d290d93, other: 0xe6d688726f9828fd), [p1]) }
        static var statusYesterday: String { Localization.translate(key: "Peer.Status.Yesterday", hash: 0x159e91235dc6a4ae) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
        static var support: String { Localization.translate(key: "Presence.Support", hash: 0x588df9cbf6e0fb62) }
    }

    enum slowMode {
        static var multipleError: String { Localization.translate(key: "SlowMode.Multiple.Error", hash: 0x35bfa58081c4ceaa) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum statusBar {
        static var activate: String { Localization.translate(key: "StatusBar.Activate", hash: 0x5b4099d2c34aecfd) }
        static var disableNotifications: String { Localization.translate(key: "StatusBar.DisableNotifications", hash: 0x20964a9fa878b23c) }
        static var enableNotifications: String { Localization.translate(key: "StatusBar.EnableNotifications", hash: 0xc629c10b63c9cdf2) }
        static var hide: String { Localization.translate(key: "StatusBar.Hide", hash: 0x50bf7ff1b91ab585) }
        static var quit: String { Localization.translate(key: "StatusBar.Quit", hash: 0x7e10ac13536db748) }
    }

    enum time {
        static var lastSeen: String { Localization.translate(key: "Time.last_seen", hash: 0xb8b0707f660ed619) }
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
        static func todayAt(_ p1: String) -> String { Localization.translate(key: "Time.TodayAt", hash: 0xb34460f358c5804f, [p1]) }
        static func tomorrowAt(_ p1: String) -> String { Localization.translate(key: "Time.TomorrowAt", hash: 0x9a63df17520addd3, [p1]) }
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
}
