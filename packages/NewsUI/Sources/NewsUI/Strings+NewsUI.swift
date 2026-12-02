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
        static var controllerAdded: String { Localization.translate(key: "News.Controller.Added", hash: 0x3de288fa1639ff8e) }
        static func controllerAddedToChats(_ p1: String) -> String { Localization.translate(key: "News.Controller.AddedToChats", hash: 0x8eb440fa8b05d804, [p1]) }
        static func controllerAddedToNews(_ p1: String) -> String { Localization.translate(key: "News.Controller.AddedToNews", hash: 0xe066c2409b186315, [p1]) }
        static var controllerChannelsEmpty: String { Localization.translate(key: "News.Controller.ChannelsEmpty", hash: 0xa30f736c39ad0082) }
        static var controllerCompact: String { Localization.translate(key: "News.Controller.Compact", hash: 0x3c21bdadd657cbce) }
        static var controllerExpanded: String { Localization.translate(key: "News.Controller.Expanded", hash: 0x205e8be26de065dc) }
        static var controllerForYou: String { Localization.translate(key: "News.Controller.ForYou", hash: 0xf37ac884198cff50) }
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
