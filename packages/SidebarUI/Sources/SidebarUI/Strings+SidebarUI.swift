import Foundation
import Localization

enum L {
    enum alert {
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
    }

    enum chatList {
        static var filterAddChats: String { Localization.translate(key: "ChatList.Filter.AddChats", hash: 0x8c2ef61d7edfa1a9) }
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
        static var filterArchive: String { Localization.translate(key: "ChatList.Filter.Archive", hash: 0x3dcf490d5a09d52b) }
        static var filterBots: String { Localization.translate(key: "ChatList.Filter.Bots", hash: 0x985d2b060c18757b) }
        static var filterChannels: String { Localization.translate(key: "ChatList.Filter.Channels", hash: 0xedf1ec31eeccbe72) }
        static var filterConfirmRemoveHeader: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Header", hash: 0xfb833e698058c013) }
        static var filterConfirmRemoveOK: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.OK", hash: 0x7ffecbcc320bcf06) }
        static var filterConfirmRemoveText: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Text", hash: 0x55760f8e6e7bdf21) }
        static var filterContacts: String { Localization.translate(key: "ChatList.Filter.Contacts", hash: 0xf19539a2071e3415) }
        static var filterDelete: String { Localization.translate(key: "ChatList.Filter.Delete", hash: 0x01e5b64871eab99a) }
        static var filterDiscardHeader: String { Localization.translate(key: "ChatList.Filter.Discard.Header", hash: 0x9a3260d202bb0ed2) }
        static var filterDiscardOK: String { Localization.translate(key: "ChatList.Filter.Discard.OK", hash: 0x1cce9ac8273e79bc) }
        static var filterDiscardText: String { Localization.translate(key: "ChatList.Filter.Discard.Text", hash: 0x1f15ba447e037f80) }
        static var filterEdit: String { Localization.translate(key: "ChatList.Filter.Edit", hash: 0xf8b8de62f529792f) }
        static var filterEditFilters: String { Localization.translate(key: "ChatList.Filter.EditFilters", hash: 0x3e037255d6769bf8) }
        static var filterErrorEmpty: String { Localization.translate(key: "ChatList.Filter.Error.Empty", hash: 0x83d689ff68a857cf) }
        static var filterErrorLikeChats: String { Localization.translate(key: "ChatList.Filter.Error.LikeChats", hash: 0x9ff1588afb2d3abb) }
        static var filterExcludeAddChat: String { Localization.translate(key: "ChatList.Filter.Exclude.AddChat", hash: 0x6b0fec22862e9629) }
        static var filterExcludeDesc: String { Localization.translate(key: "ChatList.Filter.Exclude.Desc", hash: 0x2091c8457dad1a22) }
        static var filterExcludeHeader: String { Localization.translate(key: "ChatList.Filter.Exclude.Header", hash: 0x3f31c52dd82cd8d2) }
        static func filterExcludeLimitReachedNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Exclude.LimitReached.New", hash: 0x95297bcfa8735a05, [p1]) }
        static var filterExcludeRemoveChat: String { Localization.translate(key: "ChatList.Filter.Exclude.RemoveChat", hash: 0x0f70192a61655be9) }
        static var filterGroups: String { Localization.translate(key: "ChatList.Filter.Groups", hash: 0x2e6880b42a5391f3) }
        static var filterHeader: String { Localization.translate(key: "ChatList.Filter.Header", hash: 0xba02ca4d6ca68496) }
        static func filterHide(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Hide_other", pluralHashes: .init(zeroHolder: 0x2ff097741c7b0c2d, zero: 0x3e94ea658866468d, one: 0x7d13fa79323ea5a1, two: 0x290974263ac81dfb, few: 0x23c29813afcf3259, many: 0x7b994a6ba5667d8e, other: 0x97d119894fccbb4f), [p1]) }
        static var filterIncludeAddChat: String { Localization.translate(key: "ChatList.Filter.Include.AddChat", hash: 0xf053250b73b702d4) }
        static var filterIncludeDesc: String { Localization.translate(key: "ChatList.Filter.Include.Desc", hash: 0x9cba72cac8d09e1f) }
        static var filterIncludeHeader: String { Localization.translate(key: "ChatList.Filter.Include.Header", hash: 0xebbd814854fb1ca3) }
        static var filterIncludeLimitReached: String { Localization.translate(key: "ChatList.Filter.Include.LimitReached", hash: 0xc22d787aa6d3222d) }
        static func filterIncludeLimitReachedNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Include.LimitReached.New", hash: 0x4c91138b2f4f077a, [p1]) }
        static var filterIncludeRemoveChat: String { Localization.translate(key: "ChatList.Filter.Include.RemoveChat", hash: 0x3030a533e4bf01ec) }
        static var filterInviteLink: String { Localization.translate(key: "ChatList.Filter.InviteLink", hash: 0xe59640cf38bdfeb6) }
        static var filterInviteLinkDelete: String { Localization.translate(key: "ChatList.Filter.InviteLink.Delete", hash: 0x9bee5dbd56ceb51a) }
        static var filterInviteLinkDeleteConfirm: String { Localization.translate(key: "ChatList.Filter.InviteLink.Delete.Confirm", hash: 0x5d787bcef66425f0) }
        static func filterInviteLinkDesc(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.InviteLink.Desc_other", pluralHashes: .init(zeroHolder: 0x44b496fb8d642566, zero: 0xa977a1d8b41102ad, one: 0xfc5d1ff09df34b59, two: 0x02c4e1adbf03046e, few: 0x111196d5f10b96f1, many: 0x1f6c65659e479caf, other: 0xc8f88bf18d0a4f8a), [p1]) }
        static var filterInviteLinkHeader: String { Localization.translate(key: "ChatList.Filter.InviteLink.header", hash: 0x6d6e92d38d668814) }
        static var filterInviteLinkIncludeExcludeError: String { Localization.translate(key: "ChatList.Filter.InviteLink.IncludeExcludeError", hash: 0x46814fff7bac095f) }
        static var filterInviteLinkInfo: String { Localization.translate(key: "ChatList.Filter.InviteLink.Info", hash: 0xeb588515f4dd866d) }
        static var filterInviteLinkShare: String { Localization.translate(key: "ChatList.Filter.InviteLink.Share", hash: 0xbf9a37847efdfbd2) }
        static var filterListAddNew: String { Localization.translate(key: "ChatList.Filter.List.AddNew", hash: 0x3937c9f886f47a1c) }
        static var filterListDesc: String { Localization.translate(key: "ChatList.Filter.List.Desc", hash: 0xba162dd2da49e842) }
        static var filterListHeader: String { Localization.translate(key: "ChatList.Filter.List.Header", hash: 0x2b38cd0dd8fe0538) }
        static var filterListTitle: String { Localization.translate(key: "ChatList.Filter.List.Title", hash: 0x91a29a3d8fc998fc) }
        static var filterMuteAll: String { Localization.translate(key: "ChatList.Filter.MuteAll", hash: 0x52819f69670553b4) }
        static var filterMutedChats: String { Localization.translate(key: "ChatList.Filter.MutedChats", hash: 0xa091afd4ca35590a) }
        static var filterNameHeader: String { Localization.translate(key: "ChatList.Filter.Name.Header", hash: 0xac2b60c4bf08c849) }
        static var filterNamePlaceholder: String { Localization.translate(key: "ChatList.Filter.Name.Placeholder", hash: 0x8cfe5d85b2e3b268) }
        static var filterNewTitle: String { Localization.translate(key: "ChatList.Filter.NewTitle", hash: 0x9d93325b48ef17b3) }
        static var filterNonContacts: String { Localization.translate(key: "ChatList.Filter.NonContacts", hash: 0x6362fc2b6427f364) }
        static var filterReadAll: String { Localization.translate(key: "ChatList.Filter.ReadAll", hash: 0xa23a2b9e672430e5) }
        static var filterReadChats: String { Localization.translate(key: "ChatList.Filter.ReadChats", hash: 0xe2f7debcbc51fda1) }
        static var filterRecommendedAdd: String { Localization.translate(key: "ChatList.Filter.Recommended.Add", hash: 0x874273803d6ec991) }
        static var filterRecommendedHeader: String { Localization.translate(key: "ChatList.Filter.Recommended.Header", hash: 0x25d25bb72b90cb49) }
        static var filterShare: String { Localization.translate(key: "ChatList.Filter.Share", hash: 0xcb981c8e5a47de74) }
        static func filterShowMore(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.ShowMore_other", pluralHashes: .init(zeroHolder: 0xe1932fb3db32d1f0, zero: 0xb8d884b5c263e37f, one: 0xdbef48c9c67ed35d, two: 0x07b32463886631ef, few: 0xb3b800723c1b89fa, many: 0x708108a7bcd873bb, other: 0x5c00915f5a56d242), [p1]) }
        static var filterTabBarDesc: String { Localization.translate(key: "ChatList.Filter.TabBar.Desc", hash: 0xf4c930ef8e5a01c1) }
        static var filterTabBarHeader: String { Localization.translate(key: "ChatList.Filter.TabBar.Header", hash: 0xe6ec6314a1957a25) }
        static var filterTabBarOnTheLeft: String { Localization.translate(key: "ChatList.Filter.TabBar.OnTheLeft", hash: 0xbc25f421bd8f1578) }
        static var filterTabBarOnTheTop: String { Localization.translate(key: "ChatList.Filter.TabBar.OnTheTop", hash: 0xd8df98cbbd477326) }
        static var filterTilteDefaultBots: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.Bots", hash: 0x6a37e9189dabcb83) }
        static var filterTilteDefaultChannels: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.Channels", hash: 0x7c6b5fb3471cf1d8) }
        static var filterTilteDefaultContacts: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.Contacts", hash: 0x51296da68b46cd76) }
        static var filterTilteDefaultGroups: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.Groups", hash: 0x48865de415127316) }
        static var filterTilteDefaultNonContacts: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.NonContacts", hash: 0x90c786506575eff2) }
        static var filterTilteDefaultUnmuted: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.Unmuted", hash: 0x731b5cbdbc71bb19) }
        static var filterTilteDefaultUnread: String { Localization.translate(key: "ChatList.Filter.Tilte.Default.Unread", hash: 0x217e86a868c7ea03) }
        static var filterTitle: String { Localization.translate(key: "ChatList.Filter.Title", hash: 0x89c8ac77366f94db) }
        static var filterUnmuteAll: String { Localization.translate(key: "ChatList.Filter.UnmuteAll", hash: 0xd0638130627bf59d) }
        static var folderColorInfo: String { Localization.translate(key: "ChatList.Folder.ColorInfo", hash: 0x1b05a19e74e528e8) }
        static var folderColorReset: String { Localization.translate(key: "ChatList.Folder.ColorReset", hash: 0x93d05dfbabd7d3b9) }
        static var folderColorTitle: String { Localization.translate(key: "ChatList.Folder.ColorTitle", hash: 0x983d2e6f46ad0d0d) }
        static var folderDisableAnimations: String { Localization.translate(key: "ChatList.Folder.DisableAnimations", hash: 0x0cd002e60c5cccaf) }
        static var folderEnableAnimations: String { Localization.translate(key: "ChatList.Folder.EnableAnimations", hash: 0x93505ce5dde68a1b) }
        static var folderPremiumAlert: String { Localization.translate(key: "ChatList.Folder.PremiumAlert", hash: 0xb10b58bcc13c943a) }
        static var folderTags: String { Localization.translate(key: "ChatList.Folder.Tags", hash: 0x0d05279794ac671d) }
        static var folderTagsInfo: String { Localization.translate(key: "ChatList.Folder.Tags.Info", hash: 0x561b034a9db753b0) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum sharedFolder {
        static var errorSomeUserTooMany: String { Localization.translate(key: "SharedFolder.Error.SomeUserTooMany", hash: 0xa83dbb433aa1d407) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static func chatUnreadMessages(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.UnreadMessages_other", pluralHashes: .init(zeroHolder: 0x233fff467b67265f, zero: 0x50fd96e3f2617ee4, one: 0xd1177e06ad7973b8, two: 0x1d6523fba919eb18, few: 0x714c6c8bb71e1f50, many: 0xb7733770d3c09c0d, other: 0x1641f2e260c902c8), [p1]) }
        static var commonChooseIcon: String { Localization.translate(key: "VoiceOver.Common.ChooseIcon", hash: 0x2caf76f141d0e806) }
        static var commonColor: String { Localization.translate(key: "VoiceOver.Common.Color", hash: 0xd6d69341e4f94660) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonRemove: String { Localization.translate(key: "VoiceOver.Common.Remove", hash: 0x172e8d144f9c0052) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
    }
}
