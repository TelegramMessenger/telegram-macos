import Foundation
import Localization

enum L {
    enum chat {
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var sendJoinRequestInfo: String { Localization.translate(key: "Chat.SendJoinRequest.Info", hash: 0xbe135cb1ad6ff0c0) }
        static var sendJoinRequestTitle: String { Localization.translate(key: "Chat.SendJoinRequest.Title", hash: 0x3e8ddea15bbaa7dc) }
        static var undoManagerUndo: String { Localization.translate(key: "Chat.UndoManager.Undo", hash: 0x8ecb900a483544c3) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum message {
        static var contextForward: String { Localization.translate(key: "Message.Context.Forward", hash: 0x75663717db532b6e) }
    }

    enum modal {
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
    }

    enum news {
        static var channelsEarlierToday: String { Localization.translate(key: "News.Channels.EarlierToday", hash: 0x00d9c0bcac3de544) }
        static func channelsNew(_ p1: String) -> String { Localization.translate(key: "News.Channels.New", hash: 0x074b1e5b34f6b860, [p1]) }
        static var channelsNow: String { Localization.translate(key: "News.Channels.Now", hash: 0xf480a4b0b1a78b70) }
        static func channelsPostOf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "News.Channels.PostOf", hash: 0x04fcfd3321d8c2b3, [p1, p2]) }
        static func channelsPosts(_ p1: Int) -> String { Localization.translate(key: "News.Channels.Posts_other", pluralHashes: .init(zeroHolder: 0x9062e6019096f0df, zero: 0xd2e05351acec7e19, one: 0xf42c2db162dbc8c1, two: 0xd2aa3a676f521244, few: 0x474ac734596c0bc5, many: 0x3b98e1bcf3a096dd, other: 0x86d666b6f8ad5839), [p1]) }
        static func channelsReading(_ p1: String) -> String { Localization.translate(key: "News.Channels.Reading", hash: 0xb83dfcc007d2b56a, [p1]) }
        static var channelsYesterday: String { Localization.translate(key: "News.Channels.Yesterday", hash: 0x19a0a7f8287d742c) }
        static var controllerAdded: String { Localization.translate(key: "News.Controller.Added", hash: 0x3de288fa1639ff8e) }
        static func controllerAddedToChats(_ p1: String) -> String { Localization.translate(key: "News.Controller.AddedToChats", hash: 0x8eb440fa8b05d804, [p1]) }
        static func controllerAddedToNews(_ p1: String) -> String { Localization.translate(key: "News.Controller.AddedToNews", hash: 0xe066c2409b186315, [p1]) }
        static var controllerChannelsEmpty: String { Localization.translate(key: "News.Controller.ChannelsEmpty", hash: 0xa30f736c39ad0082) }
        static var controllerCompact: String { Localization.translate(key: "News.Controller.Compact", hash: 0x3c21bdadd657cbce) }
        static var controllerExpanded: String { Localization.translate(key: "News.Controller.Expanded", hash: 0x205e8be26de065dc) }
        static var controllerForYou: String { Localization.translate(key: "News.Controller.ForYou", hash: 0xf37ac884198cff50) }
        static var controllerLatest: String { Localization.translate(key: "News.Controller.Latest", hash: 0x1911a46d16a0ac8a) }
        static var controllerLoadFailed: String { Localization.translate(key: "News.Controller.LoadFailed", hash: 0x872d09925085d7a3) }
        static var controllerMarkAllRead: String { Localization.translate(key: "News.Controller.MarkAllRead", hash: 0xdcc6d29f102634b6) }
        static var controllerMoreSimilar: String { Localization.translate(key: "News.Controller.MoreSimilar", hash: 0x510d4e2bfce295d5) }
        static func controllerNewCount(_ p1: Int) -> String { Localization.translate(key: "News.Controller.NewCount_other", pluralHashes: .init(zeroHolder: 0x2f326952c927c6fc, zero: 0x56d0a0619f2db858, one: 0xf11deafc84b72c2a, two: 0x2f9f41acc77656ab, few: 0x0f8d1d51e91c5c04, many: 0x43790c176600a198, other: 0x9c25e5d73e839f10), [p1]) }
        static var controllerNewPosts: String { Localization.translate(key: "News.Controller.NewPosts", hash: 0xa5f16d53fb9b18db) }
        static var controllerNews: String { Localization.translate(key: "News.Controller.News", hash: 0x93a160f378424ed5) }
        static var controllerNoPosts: String { Localization.translate(key: "News.Controller.NoPosts", hash: 0x54e78d8e4bd56aac) }
        static var controllerRefresh: String { Localization.translate(key: "News.Controller.Refresh", hash: 0xc05ad250d42dbdae) }
        static var controllerReloadFeed: String { Localization.translate(key: "News.Controller.ReloadFeed", hash: 0xe919753d81291d05) }
        static func controllerRemovedFromNews(_ p1: String) -> String { Localization.translate(key: "News.Controller.RemovedFromNews", hash: 0xcb95cea16cda6822, [p1]) }
        static var controllerRetry: String { Localization.translate(key: "News.Controller.Retry", hash: 0x6626f059cd36a5f1) }
        static var expandedPostViewShowMore: String { Localization.translate(key: "News.ExpandedPostView.ShowMore", hash: 0xf962151260bbec6e) }
        static var fileDefault: String { Localization.translate(key: "News.File.Default", hash: 0xd23d32bbe7c0c1a4) }
        static var fileVoiceMessage: String { Localization.translate(key: "News.File.VoiceMessage", hash: 0x49244c0d5539d530) }
        static var interestsRowItemAcknowledged: String { Localization.translate(key: "News.InterestsRowItem.Acknowledged", hash: 0x8468d5c8007948e5) }
        static var interestsRowItemInterests: String { Localization.translate(key: "News.InterestsRowItem.Interests", hash: 0xf37ac9429b97a54b) }
        static func postFeedbackRowItemChannelHidden(_ p1: String) -> String { Localization.translate(key: "News.PostFeedbackRowItem.ChannelHidden", hash: 0xd08c5e09ed59465b, [p1]) }
        static var postFeedbackRowItemFewerSimilar: String { Localization.translate(key: "News.PostFeedbackRowItem.FewerSimilar", hash: 0x693d878eaa67a605) }
        static func postFeedbackRowItemHideChannel(_ p1: String) -> String { Localization.translate(key: "News.PostFeedbackRowItem.HideChannel", hash: 0x264ac94e1f48918d, [p1]) }
        static var postFeedbackRowItemHideSimilar: String { Localization.translate(key: "News.PostFeedbackRowItem.HideSimilar", hash: 0x891391c46ae1b50c) }
        static var postFeedbackRowItemPostHidden: String { Localization.translate(key: "News.PostFeedbackRowItem.PostHidden", hash: 0xf0287e6e377d2eac) }
        static var postRowItemAddToChats: String { Localization.translate(key: "News.PostRowItem.AddToChats", hash: 0xef4b3e00de5ce8d3) }
        static var postRowItemAddToNews: String { Localization.translate(key: "News.PostRowItem.AddToNews", hash: 0x350a9b45d8e2aa46) }
        static var postRowItemCollapse: String { Localization.translate(key: "News.PostRowItem.Collapse", hash: 0x07ce0ebbdf9e9ef7) }
        static func postRowItemDays(_ p1: Int) -> String { Localization.translate(key: "News.PostRowItem.Days_other", pluralHashes: .init(zeroHolder: 0x1262693dc6035c28, zero: 0xce5c037160c64a05, one: 0xb011e5669196636c, two: 0x749947b925c15844, few: 0x2277300ad2221d8d, many: 0x83809dd4110234c2, other: 0xa20b1fe1c1cd8301), [p1]) }
        static var postRowItemExpand: String { Localization.translate(key: "News.PostRowItem.Expand", hash: 0x342e43f939c0d09e) }
        static var postRowItemHideFromForYou: String { Localization.translate(key: "News.PostRowItem.HideFromForYou", hash: 0x0381befe0597de7c) }
        static func postRowItemHours(_ p1: Int) -> String { Localization.translate(key: "News.PostRowItem.Hours_other", pluralHashes: .init(zeroHolder: 0x0a6a5d127413abfe, zero: 0x6c782309fe05357b, one: 0x7c251e4d467be6ff, two: 0x7cb1e85bc19adf0d, few: 0x10d83843fda23fc0, many: 0x6b718ef073aab483, other: 0x90c8e1d2ff691bc0), [p1]) }
        static var postRowItemInteresting: String { Localization.translate(key: "News.PostRowItem.Interesting", hash: 0x09d8090a2ecf6fd8) }
        static func postRowItemMinutes(_ p1: Int) -> String { Localization.translate(key: "News.PostRowItem.Minutes_other", pluralHashes: .init(zeroHolder: 0xac2d91d597ee8f37, zero: 0xf596d36106ec9746, one: 0x719710dce8c79308, two: 0xbf0ee7ebb10f165f, few: 0xa6053acfd9e5cd20, many: 0x5bbce37ba1d18273, other: 0x0d0eb7715126a2a4), [p1]) }
        static var postRowItemNotInterested: String { Localization.translate(key: "News.PostRowItem.NotInterested", hash: 0x5914a4a5b1b6a6b1) }
        static var postRowItemNow: String { Localization.translate(key: "News.PostRowItem.Now", hash: 0x3191171e44de3115) }
        static var postRowItemRemoveFromNews: String { Localization.translate(key: "News.PostRowItem.RemoveFromNews", hash: 0xacaeef3d9de965fb) }
        static func postRowItemSeconds(_ p1: Int) -> String { Localization.translate(key: "News.PostRowItem.Seconds_other", pluralHashes: .init(zeroHolder: 0x8058f45712e5592b, zero: 0xe7a53f156ccb47db, one: 0x320f5f7f9cba04a0, two: 0xefc78cefef117240, few: 0xae9f0ef052243f5b, many: 0x95a50bc31c31772f, other: 0x51fc04f47da31b8d), [p1]) }
        static var postRowItemShareOutsideTelegram: String { Localization.translate(key: "News.PostRowItem.ShareOutsideTelegram", hash: 0x06b27339479b7df9) }
        static var postRowItemShowInChat: String { Localization.translate(key: "News.PostRowItem.ShowInChat", hash: 0xe2bcd36a5647cef5) }
        static var searchControllerLoadFailed: String { Localization.translate(key: "News.SearchController.LoadFailed", hash: 0xaf3c0f000cce428b) }
        static var searchControllerNoResults: String { Localization.translate(key: "News.SearchController.NoResults", hash: 0xae553240a84506b9) }
        static var settingsAddedFooter: String { Localization.translate(key: "News.Settings.AddedFooter", hash: 0xa3d70242612a965a) }
        static var settingsAddedHeader: String { Localization.translate(key: "News.Settings.AddedHeader", hash: 0x1484d5cbabc1cbca) }
        static var settingsAllChannels: String { Localization.translate(key: "News.Settings.AllChannels", hash: 0xc11cd81c7fe38409) }
        static var settingsDoNotTranslate: String { Localization.translate(key: "News.Settings.DoNotTranslate", hash: 0xb472929b7ddd86da) }
        static var settingsDone: String { Localization.translate(key: "News.Settings.Done", hash: 0xe944db2bee5be592) }
        static var settingsEditInterests: String { Localization.translate(key: "News.Settings.EditInterests", hash: 0x124da761e042865c) }
        static var settingsFolders: String { Localization.translate(key: "News.Settings.Folders", hash: 0x231b69478dea4d7e) }
        static func settingsFoldersCount(_ p1: String) -> String { Localization.translate(key: "News.Settings.FoldersCount", hash: 0xff69bce938c56290, [p1]) }
        static var settingsHiddenChannels: String { Localization.translate(key: "News.Settings.HiddenChannels", hash: 0xd2898d3e2ca8bb2e) }
        static var settingsHiddenEmpty: String { Localization.translate(key: "News.Settings.HiddenEmpty", hash: 0xd44a5a6cf929b4b8) }
        static var settingsHiddenFooter: String { Localization.translate(key: "News.Settings.HiddenFooter", hash: 0x0eeec3c9eb068969) }
        static var settingsHideLimit: String { Localization.translate(key: "News.Settings.HideLimit", hash: 0x160f4a6532b0aff1) }
        static var settingsIncludeArchived: String { Localization.translate(key: "News.Settings.IncludeArchived", hash: 0x794b0a8c76b6e013) }
        static var settingsInterestsFailed: String { Localization.translate(key: "News.Settings.InterestsFailed", hash: 0xce010697dc5ba677) }
        static var settingsInterestsFooter: String { Localization.translate(key: "News.Settings.InterestsFooter", hash: 0x3cdba1e85db0d43b) }
        static var settingsInterestsHeader: String { Localization.translate(key: "News.Settings.InterestsHeader", hash: 0x942370fd1caa04af) }
        static var settingsNoExceptions: String { Localization.translate(key: "News.Settings.NoExceptions", hash: 0x2cdbd230808b3639) }
        static var settingsNoInterests: String { Localization.translate(key: "News.Settings.NoInterests", hash: 0x75c8a75819e68d5f) }
        static var settingsTitle: String { Localization.translate(key: "News.Settings.Title", hash: 0xb81437d8e7022876) }
        static var settingsTranslate: String { Localization.translate(key: "News.Settings.Translate", hash: 0xccb59298fbecbb72) }
        static var settingsTranslateTo: String { Localization.translate(key: "News.Settings.TranslateTo", hash: 0xad957155fc6a6aaf) }
        static var settingsTranslationFooter: String { Localization.translate(key: "News.Settings.TranslationFooter", hash: 0xebe51e63629c1fc6) }
        static var settingsTranslationHeader: String { Localization.translate(key: "News.Settings.TranslationHeader", hash: 0xdc80eda26c34da7f) }
        static var settingsUnhide: String { Localization.translate(key: "News.Settings.Unhide", hash: 0xfe77a137c1fd8721) }
        static var settingsViewHeader: String { Localization.translate(key: "News.Settings.ViewHeader", hash: 0xdddce145cfa92422) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum storyList {
        static var contextOpenChannel: String { Localization.translate(key: "StoryList.Context.OpenChannel", hash: 0x8d0b82c6503b0587) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
    }
}
