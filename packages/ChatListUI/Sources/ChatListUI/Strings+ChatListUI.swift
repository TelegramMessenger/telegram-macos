import Foundation
import Localization

enum L {
    enum aiChatList {
        static var rowItemHideFromChatList: String { Localization.translate(key: "AIChatList.RowItem.HideFromChatList", hash: 0xa4b6891589389dea) }
        static var rowItemProfile: String { Localization.translate(key: "AIChatList.RowItem.Profile", hash: 0x2489ec4566f4e7c7) }
    }

    enum alert {
        static var hideNewChatsCancel: String { Localization.translate(key: "Alert.HideNewChats.Cancel", hash: 0x2c4c548187d893f4) }
        static var hideNewChatsHeader: String { Localization.translate(key: "Alert.HideNewChats.Header", hash: 0x84a4723af06dbcff) }
        static var hideNewChatsOK: String { Localization.translate(key: "Alert.HideNewChats.OK", hash: 0x042455b94bf6f902) }
        static var hideNewChatsText: String { Localization.translate(key: "Alert.HideNewChats.Text", hash: 0x003c6ce20ec7d8c2) }
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum bot {
        static var grossingDisclaimerAlertHeader: String { Localization.translate(key: "Bot.Grossing.Disclaimer.Alert.Header", hash: 0x3e0a90a8b8d343f2) }
        static var grossingDisclaimerAlertOk: String { Localization.translate(key: "Bot.Grossing.Disclaimer.Alert.ok", hash: 0x98844595dff5e281) }
        static var grossingDisclaimerAlertText: String { Localization.translate(key: "Bot.Grossing.Disclaimer.Alert.Text", hash: 0xb6a84f2e4beb73b5) }
    }

    enum chat {
        static var disableAdTooltip: String { Localization.translate(key: "Chat.DisableAd.Tooltip", hash: 0x8a1d62821e909cf4) }
        static var inputMute: String { Localization.translate(key: "Chat.Input.Mute", hash: 0x4b581a5123fc03e0) }
        static func secretChatPremiumRequired(_ p1: String) -> String { Localization.translate(key: "Chat.SecretChat.PremiumRequired", hash: 0xf4b17afc61b597fd, [p1]) }
    }

    enum chatList {
        static var contextMaskAsRead: String { Localization.translate(key: "ChatList.Context.MaskAsRead", hash: 0xfdfeeb2037aa0391) }
        static var contextPin: String { Localization.translate(key: "ChatList.Context.Pin", hash: 0xa6c9afe024ff50e6) }
        static var contextPinErrorNew2: String { Localization.translate(key: "ChatList.Context.PinErrorNew2", hash: 0xb92ed717aaea9d69) }
        static var contextPinErrorNewSetupFolders: String { Localization.translate(key: "ChatList.Context.PinErrorNew.SetupFolders", hash: 0xc36919a633109301) }
        static func contextPinErrorTopics(_ p1: Int) -> String { Localization.translate(key: "ChatList.Context.PinError.Topics_other", pluralHashes: .init(zeroHolder: 0x9ce3e3c9624fe9e7, zero: 0x3b6b6c697ecbf578, one: 0x056e8437cc46edb3, two: 0x645e9acd58453eb2, few: 0x8339854eac376077, many: 0x5c44b848fb87a799, other: 0xd90dec4b3448d6cc), [p1]) }
        static var contextUnpin: String { Localization.translate(key: "ChatList.Context.Unpin", hash: 0xc341becbcf34818c) }
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
        static var filterConfirmRemoveHeader: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Header", hash: 0xfb833e698058c013) }
        static var filterConfirmRemoveOK: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.OK", hash: 0x7ffecbcc320bcf06) }
        static var filterConfirmRemoveText: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Text", hash: 0x55760f8e6e7bdf21) }
        static var filterErrorEmpty: String { Localization.translate(key: "ChatList.Filter.Error.Empty", hash: 0x83d689ff68a857cf) }
        static func filterExcludeLimitReachedNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Exclude.LimitReached.New", hash: 0x95297bcfa8735a05, [p1]) }
        static var filterIncludeLimitReached: String { Localization.translate(key: "ChatList.Filter.Include.LimitReached", hash: 0xc22d787aa6d3222d) }
        static var monoforumHolder: String { Localization.translate(key: "ChatList.Monoforum.Holder", hash: 0x0793a1f6db56f93b) }
        static var mute1Day: String { Localization.translate(key: "ChatList.Mute.1Day", hash: 0x4d8640640478cfff) }
        static var mute1Hour: String { Localization.translate(key: "ChatList.Mute.1Hour", hash: 0x556a830e14bf4377) }
        static var mute3Days: String { Localization.translate(key: "ChatList.Mute.3Days", hash: 0x95a8812a9f43d8a8) }
        static var mute4Hours: String { Localization.translate(key: "ChatList.Mute.4Hours", hash: 0xd054e33702461998) }
        static var mute8Hours: String { Localization.translate(key: "ChatList.Mute.8Hours", hash: 0x3d3653742a51ccfa) }
        static var muteForever: String { Localization.translate(key: "ChatList.Mute.Forever", hash: 0x45816c4e8af4292a) }
        static var muteUntilOK: String { Localization.translate(key: "ChatList.Mute.Until.OK", hash: 0xbe854da8e8492a59) }
        static var muteUntilTitle: String { Localization.translate(key: "ChatList.Mute.Until.Title", hash: 0x2c88767f2bf8974d) }
        static var openMiniApp: String { Localization.translate(key: "ChatList.OpenMiniApp", hash: 0x7bc444a029b189c3) }
        static var popoverConfirm: String { Localization.translate(key: "ChatList.Popover.Confirm", hash: 0x4298295afd57db9e) }
        static var searchPlaceholder: String { Localization.translate(key: "ChatList.Search.Placeholder", hash: 0xa1a132d3dcaff0d4) }
        static var ungroup: String { Localization.translate(key: "ChatList.Ungroup", hash: 0x1c5b9d473e3d4118) }
        static var ungroupChats: String { Localization.translate(key: "ChatList.UngroupChats", hash: 0xa95d9f04db33b08c) }
        static var ungroupChatsInfo: String { Localization.translate(key: "ChatList.UngroupChatsInfo", hash: 0x48b1d2460ccd309c) }
        static var you: String { Localization.translate(key: "ChatList.You", hash: 0xde0aa4a1626b0631) }
    }

    enum chatMessage {
        static var folderExpired: String { Localization.translate(key: "ChatMessage.Folder.Expired", hash: 0xe9be5d96b7fbf6f2) }
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredReportAready: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Aready", hash: 0xecaecf9c619f0b85) }
        static var sponsoredReportLearnMore: String { Localization.translate(key: "ChatMessage.Sponsored.Report.LearnMore", hash: 0xb38d3cbc8efea94e) }
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
    }

    enum compose {
        static func confirmStartSecretChat(_ p1: String) -> String { Localization.translate(key: "Compose.Confirm.StartSecretChat", hash: 0x17e02e65378b7792, [p1]) }
        static var next: String { Localization.translate(key: "Compose.Next", hash: 0xf59e4197b21ff16e) }
        static var selectSecretChat: String { Localization.translate(key: "Compose.Select.SecretChat", hash: 0x8543dc72c32abf59) }
        static var selectUsers: String { Localization.translate(key: "Compose.SelectUsers", hash: 0x448d52f332bec159) }
    }

    enum globalSearch {
        static func emptyTitleFreeUnlocksIn(_ p1: String) -> String { Localization.translate(key: "GlobalSearch.Empty.Title.FreeUnlocksIn", hash: 0x4aaa6f4695da754e, [p1]) }
        static func payAlertStarsSpent(_ p1: String) -> String { Localization.translate(key: "GlobalSearch.Pay.Alert.StarsSpent", hash: 0x61a4ce38f244ad8a, [p1]) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum peer {
        static var myNotes: String { Localization.translate(key: "Peer.MyNotes", hash: 0xb2ad71012cc17782) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum peerInfo {
        static var notifications: String { Localization.translate(key: "PeerInfo.Notifications", hash: 0x3e39035d37c3e285) }
    }

    enum search {
        static var confirmClearHistory: String { Localization.translate(key: "Search.Confirm.ClearHistory", hash: 0x057f2ad6fb5b8bfd) }
    }

    enum sharedFolder {
        static var confirmDelete: String { Localization.translate(key: "SharedFolder.Confirm.Delete", hash: 0x287ba7da8ea626cd) }
        static var confirmDeleteText: String { Localization.translate(key: "SharedFolder.Confirm.Delete.Text", hash: 0x22d4d47232f32df2) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum story {
        static func tooltipStealthModeActive(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.StealthMode.Active", hash: 0x2034fa9ffdfab07b, [p1]) }
    }

    enum storyList {
        static var myStory: String { Localization.translate(key: "StoryList.MyStory", hash: 0x04fab6ac93b8a764) }
        static func tooltipArchive(_ p1: String) -> String { Localization.translate(key: "StoryList.TooltipArchive", hash: 0x722844ba422d4d04, [p1]) }
        static func tooltipUnarchive(_ p1: String) -> String { Localization.translate(key: "StoryList.TooltipUnarchive", hash: 0xba19cac8caf30a80, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
        static var you: String { Localization.translate(key: "You", hash: 0x108b5930b6deaf12) }
    }
}
