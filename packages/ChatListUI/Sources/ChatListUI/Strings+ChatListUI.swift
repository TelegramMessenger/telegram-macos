import Foundation
import Localization

enum L {
    enum account {
        static var openInWindow: String { Localization.translate(key: "Account.OpenInWindow", hash: 0x9f65ee27cc8b10dd) }
    }

    enum accountSettings {
        static var changeStatus: String { Localization.translate(key: "AccountSettings.ChangeStatus", hash: 0xc583bd1122727ebd) }
    }

    enum addContact {
        static var addNotesPlaceholder: String { Localization.translate(key: "AddContact.AddNotesPlaceholder", hash: 0x061cd8a836016af8) }
    }

    enum aiChatList {
        static var rowItemHideFromChatList: String { Localization.translate(key: "AIChatList.RowItem.HideFromChatList", hash: 0xa4b6891589389dea) }
        static var rowItemProfile: String { Localization.translate(key: "AIChatList.RowItem.Profile", hash: 0x2489ec4566f4e7c7) }
    }

    enum alert {
        static var hideNewChatsCancel: String { Localization.translate(key: "Alert.HideNewChats.Cancel", hash: 0x2c4c548187d893f4) }
        static var hideNewChatsHeader: String { Localization.translate(key: "Alert.HideNewChats.Header", hash: 0x84a4723af06dbcff) }
        static var hideNewChatsOK: String { Localization.translate(key: "Alert.HideNewChats.OK", hash: 0x042455b94bf6f902) }
        static var hideNewChatsText: String { Localization.translate(key: "Alert.HideNewChats.Text", hash: 0x003c6ce20ec7d8c2) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum auction {
        static var errorNotExists: String { Localization.translate(key: "Auction.Error.NotExists", hash: 0x3f0731a705f1d354) }
    }

    enum bot {
        static var grossingDisclaimer: String { Localization.translate(key: "Bot.Grossing.Disclaimer", hash: 0xc65e385f8855e8f0) }
        static var grossingDisclaimerAlertHeader: String { Localization.translate(key: "Bot.Grossing.Disclaimer.Alert.Header", hash: 0x3e0a90a8b8d343f2) }
        static var grossingDisclaimerAlertOk: String { Localization.translate(key: "Bot.Grossing.Disclaimer.Alert.ok", hash: 0x98844595dff5e281) }
        static var grossingDisclaimerAlertText: String { Localization.translate(key: "Bot.Grossing.Disclaimer.Alert.Text", hash: 0xb6a84f2e4beb73b5) }
    }

    enum chat {
        static var contextDeleteSaved: String { Localization.translate(key: "Chat.Context.DeleteSaved", hash: 0xda5d534cda36ae9e) }
        static var contextPeerOpenInfo: String { Localization.translate(key: "Chat.Context.Peer.OpenInfo", hash: 0x79ed272cbd95c5c0) }
        static var disableAdTooltip: String { Localization.translate(key: "Chat.DisableAd.Tooltip", hash: 0x8a1d62821e909cf4) }
        static var forwardActionHeader: String { Localization.translate(key: "Chat.ForwardActionHeader", hash: 0x1bd648c75f6fb8a0) }
        static var hashtagMyMessages: String { Localization.translate(key: "Chat.Hashtag.MyMessages", hash: 0x017e73c8697a76b6) }
        static var hashtagPublicPosts: String { Localization.translate(key: "Chat.Hashtag.PublicPosts", hash: 0x974091da23f74771) }
        static var hashtagThisChat: String { Localization.translate(key: "Chat.Hashtag.ThisChat", hash: 0x5857c53a21587bf3) }
        static var inputMute: String { Localization.translate(key: "Chat.Input.Mute", hash: 0x4b581a5123fc03e0) }
        static var shareInlineResultActionHeader: String { Localization.translate(key: "Chat.ShareInlineResultActionHeader", hash: 0x1a3394773ee9d614) }
        static var undoManagerUndo: String { Localization.translate(key: "Chat.UndoManager.Undo", hash: 0x8ecb900a483544c3) }
    }

    enum chatList {
        static func activeAuctionTitle(_ p1: Int) -> String { Localization.translate(key: "ChatList.ActiveAuction.Title_other", pluralHashes: .init(zeroHolder: 0xeabb9fd878646827, zero: 0x33998d33e948bcd3, one: 0xdb7db77b1c8fba6d, two: 0x3e1268ddcf028fe1, few: 0x91fd373a92017358, many: 0x57abf1e7efb91d29, other: 0xb46fbafa98686ca5), [p1]) }
        static var activeAuctionTitleZeroValueHolder: String { Localization.translate(key: "ChatList.ActiveAuction.Title_ZeroValueHolder", hash: 0xeabb9fd878646827) }
        static var agentsFolderAgents: String { Localization.translate(key: "ChatList.AgentsFolder.Agents", hash: 0x30d3af2f355c2d4f) }
        static var appsSearchEmptyInfo: String { Localization.translate(key: "ChatList.AppsSearch.Empty.Info", hash: 0xa319d4bb7f70b8c9) }
        static var appsSearchEmptyTitle: String { Localization.translate(key: "ChatList.AppsSearch.Empty.Title", hash: 0x8082f544f2a62566) }
        static var appsTag: String { Localization.translate(key: "ChatList.AppsTag", hash: 0xa67af701f4980e4e) }
        static func archiveStoryCount(_ p1: Int) -> String { Localization.translate(key: "ChatList.ArchiveStory.Count_other", pluralHashes: .init(zeroHolder: 0xe46d64d65e554156, zero: 0x408a009cdc397ed4, one: 0xf775a54575a3e18f, two: 0x9a5f9216690b150c, few: 0x88a8b87f4e47d442, many: 0x021dbfbb9347b460, other: 0xeaaa08f0c3324ab8), [p1]) }
        static var archivedChats: String { Localization.translate(key: "ChatList.ArchivedChats", hash: 0x8eb9ccbe297a69d5) }
        static var auctionInfoView: String { Localization.translate(key: "ChatList.AuctionInfo.View", hash: 0x8b5a9773219407bf) }
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
        static var birthdayAddInfo: String { Localization.translate(key: "ChatList.Birthday.Add.Info", hash: 0xdd2fc4a3da4569c7) }
        static var birthdayAddTitle: String { Localization.translate(key: "ChatList.Birthday.Add.Title", hash: 0x693523472873fe16) }
        static func birthdayInfoNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.BirthdayInfoNew_other", pluralHashes: .init(zeroHolder: 0x63d6b91e2960962c, zero: 0xcf5a7ae1c89612e4, one: 0x85cce6cfade2d023, two: 0xab44f3ed1a529080, few: 0x32c9d18e3b7d45a8, many: 0x56ef0ef705c9cea6, other: 0x936964a593668b8a), [p1]) }
        static func birthdayMultipleTitle(_ p1: Int) -> String { Localization.translate(key: "ChatList.BirthdayMultipleTitle_other", pluralHashes: .init(zeroHolder: 0xbefe60b0fcc1ebaf, zero: 0x001fe91262d61bd2, one: 0xb7b854b6f341b29f, two: 0x36df65cc2f264baa, few: 0x208361f7eeafe2aa, many: 0xc30cdcc7cbaffe09, other: 0x50e02a8fcb3e9915), [p1]) }
        static func birthdaySingleTitle(_ p1: String) -> String { Localization.translate(key: "ChatList.BirthdaySingleTitle", hash: 0xe1c50fdd8d258347, [p1]) }
        static var channelSearchEmptyInfo: String { Localization.translate(key: "ChatList.ChannelSearch.Empty.Info", hash: 0xcae533b6e0301f28) }
        static var channelSearchEmptyTitle: String { Localization.translate(key: "ChatList.ChannelSearch.Empty.Title", hash: 0xfad2bd2a56932dd1) }
        static var channelsTag: String { Localization.translate(key: "ChatList.ChannelsTag", hash: 0x0384b396bdb39396) }
        static var chatsTag: String { Localization.translate(key: "ChatList.ChatsTag", hash: 0xcf3bcd0eaa516905) }
        static var contextClearHistory: String { Localization.translate(key: "ChatList.Context.ClearHistory", hash: 0xf943e17e1dbbab67) }
        static var contextDelete: String { Localization.translate(key: "ChatList.Context.Delete", hash: 0xfcb8261c09f653b4) }
        static var contextDeleteAndExit: String { Localization.translate(key: "ChatList.Context.DeleteAndExit", hash: 0x1ec5033ec8b09a25) }
        static var contextDeleteChat: String { Localization.translate(key: "ChatList.Context.DeleteChat", hash: 0x92651ac8262c806b) }
        static var contextHideGeneral: String { Localization.translate(key: "ChatList.Context.HideGeneral", hash: 0x9be5c9956f8ce118) }
        static var contextHidePromo: String { Localization.translate(key: "ChatList.Context.HidePromo", hash: 0xeaf9aca09027d8c9) }
        static var contextLeaveChannel: String { Localization.translate(key: "ChatList.Context.LeaveChannel", hash: 0xfc4d141a7d5ae552) }
        static var contextLeaveGroup: String { Localization.translate(key: "ChatList.Context.LeaveGroup", hash: 0x98ab713aa319f07e) }
        static var contextMaskAsRead: String { Localization.translate(key: "ChatList.Context.MaskAsRead", hash: 0xfdfeeb2037aa0391) }
        static var contextMaskAsUnread: String { Localization.translate(key: "ChatList.Context.MaskAsUnread", hash: 0x36e107b4eb0da184) }
        static var contextMute: String { Localization.translate(key: "ChatList.Context.Mute", hash: 0xbbe7c0116b638bd0) }
        static var contextPin: String { Localization.translate(key: "ChatList.Context.Pin", hash: 0xa6c9afe024ff50e6) }
        static var contextPinErrorNew2: String { Localization.translate(key: "ChatList.Context.PinErrorNew2", hash: 0xb92ed717aaea9d69) }
        static var contextPinErrorNewSetupFolders: String { Localization.translate(key: "ChatList.Context.PinErrorNew.SetupFolders", hash: 0xc36919a633109301) }
        static func contextPinErrorTopics(_ p1: Int) -> String { Localization.translate(key: "ChatList.Context.PinError.Topics_other", pluralHashes: .init(zeroHolder: 0x9ce3e3c9624fe9e7, zero: 0x3b6b6c697ecbf578, one: 0x056e8437cc46edb3, two: 0x645e9acd58453eb2, few: 0x8339854eac376077, many: 0x5c44b848fb87a799, other: 0xd90dec4b3448d6cc), [p1]) }
        static var contextPreview: String { Localization.translate(key: "ChatList.Context.Preview", hash: 0x4229bf1c3c71083e) }
        static var contextSound: String { Localization.translate(key: "ChatList.Context.Sound", hash: 0xbd307f249ba65a96) }
        static var contextUnhideGeneral: String { Localization.translate(key: "ChatList.Context.UnhideGeneral", hash: 0x10251f09a60c582e) }
        static var contextUnmute: String { Localization.translate(key: "ChatList.Context.Unmute", hash: 0x532aefe523b7a080) }
        static var contextUnpin: String { Localization.translate(key: "ChatList.Context.Unpin", hash: 0xc341becbcf34818c) }
        static var downloadsTag: String { Localization.translate(key: "ChatList.DownloadsTag", hash: 0x6060929414579de4) }
        static var emptyCreateTopic: String { Localization.translate(key: "ChatList.Empty.CreateTopic", hash: 0x3fb2b86cb1853621) }
        static var emptyDisableForum: String { Localization.translate(key: "ChatList.Empty.DisableForum", hash: 0xe374b2af8231e42b) }
        static var emptyForum: String { Localization.translate(key: "ChatList.EmptyForum", hash: 0x53be44731df8d12e) }
        static var emptyText: String { Localization.translate(key: "ChatList.EmptyText", hash: 0x78f434e76b0a987c) }
        static var filterAddToFolder: String { Localization.translate(key: "ChatList.Filter.AddToFolder", hash: 0xdf843eda176a8262) }
        static var filterEmpty: String { Localization.translate(key: "ChatList.Filter.Empty", hash: 0x98ccb34cf86469de) }
        static var filterEmptyFocus: String { Localization.translate(key: "ChatList.Filter.EmptyFocus", hash: 0x904555801a146c90) }
        static var filterErrorEmpty: String { Localization.translate(key: "ChatList.Filter.Error.Empty", hash: 0x83d689ff68a857cf) }
        static func filterExcludeLimitReachedNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Exclude.LimitReached.New", hash: 0x95297bcfa8735a05, [p1]) }
        static var filterIncludeLimitReached: String { Localization.translate(key: "ChatList.Filter.Include.LimitReached", hash: 0xc22d787aa6d3222d) }
        static var filterListTitle: String { Localization.translate(key: "ChatList.Filter.List.Title", hash: 0x91a29a3d8fc998fc) }
        static var filterLoading: String { Localization.translate(key: "ChatList.Filter.Loading", hash: 0xc40c8daf6439c447) }
        static var filterRemoveFromFolder: String { Localization.translate(key: "ChatList.Filter.RemoveFromFolder", hash: 0xb76ba16190cd72b4) }
        static func folderUpdatesTitle(_ p1: Int) -> String { Localization.translate(key: "ChatList.FolderUpdates.Title_other", pluralHashes: .init(zeroHolder: 0x804bbdb12cccf597, zero: 0xe9310290605310ef, one: 0x6387cdb8ec8bf118, two: 0xa6c7824eb77b73ee, few: 0xc8554eaa19df0bb8, many: 0xd9062a4cebda25dd, other: 0xebf132448920fb0d), [p1]) }
        static var freezeAccountTitle: String { Localization.translate(key: "ChatList.FreezeAccount.Title", hash: 0x3b38f318ee2ad553) }
        static var gracePeriodInfo: String { Localization.translate(key: "ChatList.GracePeriod.Info", hash: 0xa4c520776fc76645) }
        static var gracePeriodTitle: String { Localization.translate(key: "ChatList.GracePeriod.Title", hash: 0xace5e4fcdf2225ae) }
        static var messagesTag: String { Localization.translate(key: "ChatList.MessagesTag", hash: 0x56336912e30833b9) }
        static var monoforumHolder: String { Localization.translate(key: "ChatList.Monoforum.Holder", hash: 0x0793a1f6db56f93b) }
        static var mute1Day: String { Localization.translate(key: "ChatList.Mute.1Day", hash: 0x4d8640640478cfff) }
        static var mute1Hour: String { Localization.translate(key: "ChatList.Mute.1Hour", hash: 0x556a830e14bf4377) }
        static var mute3Days: String { Localization.translate(key: "ChatList.Mute.3Days", hash: 0x95a8812a9f43d8a8) }
        static var mute4Hours: String { Localization.translate(key: "ChatList.Mute.4Hours", hash: 0xd054e33702461998) }
        static var mute8Hours: String { Localization.translate(key: "ChatList.Mute.8Hours", hash: 0x3d3653742a51ccfa) }
        static var muteForever: String { Localization.translate(key: "ChatList.Mute.Forever", hash: 0x45816c4e8af4292a) }
        static var muteUntil: String { Localization.translate(key: "ChatList.Mute.Until", hash: 0x3a899cf95dcb97fc) }
        static var muteUntilOK: String { Localization.translate(key: "ChatList.Mute.Until.OK", hash: 0xbe854da8e8492a59) }
        static var muteUntilTitle: String { Localization.translate(key: "ChatList.Mute.Until.Title", hash: 0x2c88767f2bf8974d) }
        static var openMiniApp: String { Localization.translate(key: "ChatList.OpenMiniApp", hash: 0x7bc444a029b189c3) }
        static var postsTag: String { Localization.translate(key: "ChatList.Posts.Tag", hash: 0x830317745ca2be86) }
        static var removeFromCommunity: String { Localization.translate(key: "ChatList.RemoveFromCommunity", hash: 0x900b3ed449b3caff) }
        static var revealActionCollapse: String { Localization.translate(key: "ChatList.RevealAction.Collapse", hash: 0xbc91b104a8282dd3) }
        static var revealActionExpand: String { Localization.translate(key: "ChatList.RevealAction.Expand", hash: 0x5d8adfabd199f16a) }
        static var revealActionHide: String { Localization.translate(key: "ChatList.RevealAction.Hide", hash: 0xe68dcf6122ebc24c) }
        static var revealActionPin: String { Localization.translate(key: "ChatList.RevealAction.Pin", hash: 0xa10bf398edc95123) }
        static var rowItemCloseTopic: String { Localization.translate(key: "ChatList.RowItem.CloseTopic", hash: 0x0cb1cb4d0b528592) }
        static var rowItemReopenTopic: String { Localization.translate(key: "ChatList.RowItem.ReopenTopic", hash: 0x8100a7b34abf267e) }
        static var rowViewClose: String { Localization.translate(key: "ChatList.RowView.Close", hash: 0xdac25052896e55e2) }
        static var rowViewReopen: String { Localization.translate(key: "ChatList.RowView.Reopen", hash: 0x071628a7eb85710a) }
        static var searchPlaceholder: String { Localization.translate(key: "ChatList.Search.Placeholder", hash: 0xa1a132d3dcaff0d4) }
        static var sponsoredChannel: String { Localization.translate(key: "ChatList.SponsoredChannel", hash: 0x0190f550a4f73e9c) }
        static func subscriptionsLowBalance(_ p1: Int) -> String { Localization.translate(key: "ChatList.SubscriptionsLowBalance_other", pluralHashes: .init(zeroHolder: 0xa676159a7229fbe7, zero: 0x2f93ad19efc1016c, one: 0xffdbbdbc07cdd9a2, two: 0x3f6b62afee322954, few: 0x1a7970694889cadb, many: 0x4723f311169f0723, other: 0x6181d7ee67ecddff), [p1]) }
        static var subscriptionsLowBalanceMultipleText: String { Localization.translate(key: "ChatList.SubscriptionsLowBalance.Multiple.Text", hash: 0xc681de20d6624262) }
        static func subscriptionsLowBalanceMultipleTitle(_ p1: String) -> String { Localization.translate(key: "ChatList.SubscriptionsLowBalance.Multiple.Title", hash: 0xb382aa402739144f, [p1]) }
        static var subscriptionsLowBalanceSingleText: String { Localization.translate(key: "ChatList.SubscriptionsLowBalance.Single.Text", hash: 0x722d0338c50148fa) }
        static func subscriptionsLowBalanceSingleTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatList.SubscriptionsLowBalance.Single.Title", hash: 0x9eb68168dc5cc1ef, [p1, p2]) }
        static var swipingArchive: String { Localization.translate(key: "ChatList.Swiping.Archive", hash: 0x6b893f615a17ed36) }
        static var swipingDelete: String { Localization.translate(key: "ChatList.Swiping.Delete", hash: 0x15bc31cb87552d31) }
        static var swipingMute: String { Localization.translate(key: "ChatList.Swiping.Mute", hash: 0xf5835832064a4e2a) }
        static var swipingPin: String { Localization.translate(key: "ChatList.Swiping.Pin", hash: 0x276710ec5017e195) }
        static var swipingRead: String { Localization.translate(key: "ChatList.Swiping.Read", hash: 0xe4a8c10df005892b) }
        static var swipingUnarchive: String { Localization.translate(key: "ChatList.Swiping.Unarchive", hash: 0x916bcfe1e316b28b) }
        static var swipingUnmute: String { Localization.translate(key: "ChatList.Swiping.Unmute", hash: 0x9e55ee80b02521b6) }
        static var swipingUnpin: String { Localization.translate(key: "ChatList.Swiping.Unpin", hash: 0xe22d39b4f6cb2558) }
        static var swipingUnread: String { Localization.translate(key: "ChatList.Swiping.Unread", hash: 0x1f1081429e137363) }
        static var topicsTag: String { Localization.translate(key: "ChatList.TopicsTag", hash: 0x961341f369db75b3) }
        static var ungroup: String { Localization.translate(key: "ChatList.Ungroup", hash: 0x1c5b9d473e3d4118) }
        static var ungroupChats: String { Localization.translate(key: "ChatList.UngroupChats", hash: 0xa95d9f04db33b08c) }
        static var ungroupChatsInfo: String { Localization.translate(key: "ChatList.UngroupChatsInfo", hash: 0x48b1d2460ccd309c) }
        static var upcomingAuction: String { Localization.translate(key: "ChatList.UpcomingAuction", hash: 0x4a422a2e1a13d86e) }
        static var you: String { Localization.translate(key: "ChatList.You", hash: 0xde0aa4a1626b0631) }
    }

    enum chatMessage {
        static var sponsoredAbout: String { Localization.translate(key: "ChatMessage.Sponsored.About", hash: 0x216c4f0fbdf5db84) }
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredReportAready: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Aready", hash: 0xecaecf9c619f0b85) }
        static var sponsoredReportLearnMore: String { Localization.translate(key: "ChatMessage.Sponsored.Report.LearnMore", hash: 0xb38d3cbc8efea94e) }
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
    }

    enum community {
        static var inviteOnlyInfo: String { Localization.translate(key: "Community.InviteOnlyInfo", hash: 0x22d76d3544685d4d) }
    }

    enum communityList {
        static var addChat: String { Localization.translate(key: "CommunityList.AddChat", hash: 0x174c8f7623befa71) }
        static var addChatToCommunity: String { Localization.translate(key: "CommunityList.AddChatToCommunity", hash: 0x16534d5f1ab9d9a1) }
        static var defaultTitle: String { Localization.translate(key: "CommunityList.DefaultTitle", hash: 0xddacfd8f35db6b7d) }
        static var editCommunity: String { Localization.translate(key: "CommunityList.EditCommunity", hash: 0x4a4ceb5fab96d76f) }
        static var errorGeneric: String { Localization.translate(key: "CommunityList.ErrorGeneric", hash: 0x0b98a75511139f12) }
        static func members(_ p1: Int) -> String { Localization.translate(key: "CommunityList.Members_other", pluralHashes: .init(zeroHolder: 0x757a5627453c79df, zero: 0x6ca0790fb777cb69, one: 0x6ee8535ec51092eb, two: 0xc50858bbb6aa666a, few: 0xe614fff301e61863, many: 0x96b08fec1310bca5, other: 0x21d1eec7c55abeea), [p1]) }
        static var pendingRequests: String { Localization.translate(key: "CommunityList.PendingRequests", hash: 0xbe94a7ab3ffe4251) }
        static var remove: String { Localization.translate(key: "CommunityList.Remove", hash: 0xcfa7a8cb62c33473) }
        static var removeChatConfirm: String { Localization.translate(key: "CommunityList.RemoveChatConfirm", hash: 0x7cf28d958f36381e) }
        static var sectionJoined: String { Localization.translate(key: "CommunityList.SectionJoined", hash: 0x1db869a91e7d985b) }
        static var sectionRequestable: String { Localization.translate(key: "CommunityList.SectionRequestable", hash: 0x998358c93ff2aa47) }
        static var sectionVisible: String { Localization.translate(key: "CommunityList.SectionVisible", hash: 0x7513d5b752400511) }
        static var showAsOneChat: String { Localization.translate(key: "CommunityList.ShowAsOneChat", hash: 0x086f192a1e22f9f7) }
    }

    enum communityView {
        static var title: String { Localization.translate(key: "CommunityView.Title", hash: 0x461c3c38385af13f) }
    }

    enum compose {
        static var popoverNewChannel: String { Localization.translate(key: "Compose.Popover.NewChannel", hash: 0x5c379474b7294cfb) }
        static var popoverNewGroup: String { Localization.translate(key: "Compose.Popover.NewGroup", hash: 0xf20f35b7183a4976) }
        static var popoverNewSecretChat: String { Localization.translate(key: "Compose.Popover.NewSecretChat", hash: 0x9b20fabc77dd9c9e) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum contacts {
        static var addContact: String { Localization.translate(key: "Contacts.AddContact", hash: 0xe7b5b7f0d8ab5f67) }
        static var firstNamePlaceholder: String { Localization.translate(key: "Contacts.FirstName.Placeholder", hash: 0x0d362937999afea4) }
        static var lastNamePlaceholder: String { Localization.translate(key: "Contacts.LastName.Placeholder", hash: 0x6d7ef8aceda7e2bb) }
        static var phoneNumberPlaceholder: String { Localization.translate(key: "Contacts.PhoneNumber.Placeholder", hash: 0xfa85e2673dc924f7) }
    }

    enum context {
        static var saveMedia: String { Localization.translate(key: "Context.SaveMedia", hash: 0x3e434fa51199b719) }
        static var showInFinder: String { Localization.translate(key: "Context.ShowInFinder", hash: 0xf8f2476b0ac9f9f4) }
    }

    enum deprecated {
        static var alertText: String { Localization.translate(key: "Deprecated.Alert.Text", hash: 0xf7f2d8c29ca90ae0) }
        static var alertThird: String { Localization.translate(key: "Deprecated.Alert.Third", hash: 0x5415e0ec32234ac4) }
        static var alertTitle: String { Localization.translate(key: "Deprecated.Alert.Title", hash: 0xd4aa40d19ef55b2d) }
        static var text: String { Localization.translate(key: "Deprecated.Text", hash: 0xf22620b65362d9fb) }
        static var title: String { Localization.translate(key: "Deprecated.Title", hash: 0x22c6f62274dcb0c6) }
    }

    enum downloadsManager {
        static func controlTitle(_ p1: Int) -> String { Localization.translate(key: "DownloadsManager.Control.Title_other", pluralHashes: .init(zeroHolder: 0xbb36c31139e071a8, zero: 0x28a38b7e1b5ec1a4, one: 0xd63e79694d0f5e02, two: 0xdd5f640a9c900e67, few: 0x7187ea7ed3d130be, many: 0x62d5630cbe3ca5a1, other: 0x54373421d48d7669), [p1]) }
        static var recently: String { Localization.translate(key: "DownloadsManager.Recently", hash: 0x7214579983a7ed64) }
        static var recentlyClear: String { Localization.translate(key: "DownloadsManager.Recently.Clear", hash: 0x99d24d6ebcb8c051) }
    }

    enum exportedInvitation {
        static var contextOpenProfile: String { Localization.translate(key: "ExportedInvitation.Context.OpenProfile", hash: 0x52b5bab25cbc280d) }
    }

    enum forumTopic {
        static var contextInfo: String { Localization.translate(key: "ForumTopic.Context.Info", hash: 0xcf2aba16fa00a714) }
        static var contextNew: String { Localization.translate(key: "ForumTopic.Context.New", hash: 0x1ef8b135e0001a29) }
        static var contextShowAsMessages: String { Localization.translate(key: "ForumTopic.Context.ShowAsMessages", hash: 0xc4616302a2345756) }
    }

    enum globalSearch {
        static var emptyDescPremiumRequired: String { Localization.translate(key: "GlobalSearch.Empty.Desc.PremiumRequired", hash: 0x3c06c3c2186ef6cd) }
        static func emptyDescRemaining(_ p1: Int) -> String { Localization.translate(key: "GlobalSearch.Empty.Desc.Remaining_other", pluralHashes: .init(zeroHolder: 0x0b343029a998341f, zero: 0x0ce67a9a692ca434, one: 0x6083887282b62629, two: 0xe8cbb386a1f3abd2, few: 0x014794012660feeb, many: 0x302ba0a811191a93, other: 0x1e48873583d9de25), [p1]) }
        static func emptyInfoLimitReached(_ p1: Int) -> String { Localization.translate(key: "GlobalSearch.Empty.Info.LimitReached_other", pluralHashes: .init(zeroHolder: 0xa85ec9a05096098f, zero: 0x09c6ab4d0288b115, one: 0xe5c92f3c6677d40b, two: 0x009efad7f0a76fc6, few: 0x5cf2cea2bb528168, many: 0xc786e828a7780a49, other: 0x977c9796debe60b4), [p1]) }
        static var emptyInfoPremium: String { Localization.translate(key: "GlobalSearch.Empty.Info.Premium", hash: 0xab943db5ea193331) }
        static func emptyTitleFreeUnlocksIn(_ p1: String) -> String { Localization.translate(key: "GlobalSearch.Empty.Title.FreeUnlocksIn", hash: 0x4aaa6f4695da754e, [p1]) }
        static var emptyTitleLimitReached: String { Localization.translate(key: "GlobalSearch.Empty.Title.LimitReached", hash: 0xd18f60e3bdd86c4e) }
        static var emptyTitlePremium: String { Localization.translate(key: "GlobalSearch.Empty.Title.Premium", hash: 0x6bfde1ee27161aa9) }
        static var emptyTitlePremiumRequired: String { Localization.translate(key: "GlobalSearch.Empty.Title.PremiumRequired", hash: 0x06ee7077508edfc9) }
        static var emptyTitleSearchPrefix: String { Localization.translate(key: "GlobalSearch.Empty.Title.SearchPrefix", hash: 0xaaed7f3aa4f16159) }
        static func emptyTitleSearchWithPrice(_ p1: String, _ p2: String) -> String { Localization.translate(key: "GlobalSearch.Empty.Title.SearchWithPrice", hash: 0x1983262be507af7b, [p1, p2]) }
        static func payAlertStarsSpent(_ p1: String) -> String { Localization.translate(key: "GlobalSearch.Pay.Alert.StarsSpent", hash: 0x61a4ce38f244ad8a, [p1]) }
    }

    enum hashtagSearch {
        static func storiesFound(_ p1: Int) -> String { Localization.translate(key: "HashtagSearch.StoriesFound_other", pluralHashes: .init(zeroHolder: 0xd8ecffacf480ccb9, zero: 0x5485aac1c5f6bc8f, one: 0x8a23ed090bfc0cde, two: 0x0c4efb734799eb6d, few: 0x08f7e4f99396a2b6, many: 0x26a415e972bda7f8, other: 0x8f69005a5f41ddbd), [p1]) }
        static func storiesFoundInfo(_ p1: String) -> String { Localization.translate(key: "HashtagSearch.StoriesFoundInfo", hash: 0x21acb8bfb910a050, [p1]) }
    }

    enum hiddenChats {
        static var addChatsInfo: String { Localization.translate(key: "HiddenChats.AddChats.Info", hash: 0xf2be2df02735a01c) }
        static var showInMainList: String { Localization.translate(key: "HiddenChats.ShowInMainList", hash: 0x4dda82f9ab241e25) }
        static var widgetAddChats: String { Localization.translate(key: "HiddenChats.Widget.AddChats", hash: 0xfce84c76a17f6b8d) }
    }

    enum lastSeen {
        static func hoursAgo(_ p1: Int) -> String { Localization.translate(key: "LastSeen.HoursAgo_other", pluralHashes: .init(zeroHolder: 0x3d2ec8d8f4b17a8f, zero: 0xa5901344a132728f, one: 0x369bff51a232a23d, two: 0x5a587f245c2d5a00, few: 0xe4378de56e669e4b, many: 0x2e38a8a258d78b99, other: 0x86a0ff5f4ee6a005), [p1]) }
    }

    enum media {
        static var unknownFileName: String { Localization.translate(key: "Media.UnknownFileName", hash: 0x05ce1c3d1774042e) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
        static var contextForward: String { Localization.translate(key: "Message.Context.Forward", hash: 0x75663717db532b6e) }
        static var contextGoto: String { Localization.translate(key: "Message.Context.Goto", hash: 0xd4b5e288c6ced27d) }
    }

    enum messageTimer {
        static func shortDays(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortDays", hash: 0x8c8385d554cd39ed, [p1]) }
        static func shortHours(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortHours", hash: 0x019d49fd5206fd47, [p1]) }
        static func shortMinutes(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortMinutes", hash: 0x56f6462499c2917c, [p1]) }
        static func shortMonths(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortMonths", hash: 0x0e7a062f8dd5cc39, [p1]) }
        static func shortSeconds(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortSeconds", hash: 0xee92e36e4ec21595, [p1]) }
        static func shortWeeks(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortWeeks", hash: 0x87d50cd0af1bbe74, [p1]) }
    }

    enum modal {
        static var create: String { Localization.translate(key: "Modal.Create", hash: 0xf0a97aab2654def5) }
    }

    enum newContact {
        static var title: String { Localization.translate(key: "NewContact.Title", hash: 0xd65d9f46d417f541) }
    }

    enum newSession {
        static var isntMe: String { Localization.translate(key: "NewSession.IsntMe", hash: 0x52a181221ac0c2d1) }
        static var itsMe: String { Localization.translate(key: "NewSession.ItsMe", hash: 0x319491d4b61b9950) }
    }

    enum newSessionReview {
        static var acceptText: String { Localization.translate(key: "NewSessionReview.Accept.Text", hash: 0x98f4e95909b3281b) }
        static var acceptTitle: String { Localization.translate(key: "NewSessionReview.Accept.Title", hash: 0xb00ece84b7de74c5) }
        static func itemText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "NewSessionReview.Item.Text", hash: 0x63bfbdd999c3064d, [p1, p2]) }
        static var itemTitle: String { Localization.translate(key: "NewSessionReview.Item.Title", hash: 0x205a6f1e0321d035) }
    }

    enum notificationSound {
        static var toneVoice: String { Localization.translate(key: "NotificationSound.Tone.Voice", hash: 0xab8e2a726d104f55) }
    }

    enum notificationsSound {
        static var alert: String { Localization.translate(key: "NotificationsSound.Alert", hash: 0x0264792507aaaeaf) }
        static var aurora: String { Localization.translate(key: "NotificationsSound.Aurora", hash: 0xd3b3304bf3459d9f) }
        static var bamboo: String { Localization.translate(key: "NotificationsSound.Bamboo", hash: 0x4c344349d93ff308) }
        static var bell: String { Localization.translate(key: "NotificationsSound.Bell", hash: 0x4f8f639bbacd6a71) }
        static var calypso: String { Localization.translate(key: "NotificationsSound.Calypso", hash: 0x8c7d79626a60a151) }
        static var chime: String { Localization.translate(key: "NotificationsSound.Chime", hash: 0x23fbdddc79bb3486) }
        static var chord: String { Localization.translate(key: "NotificationsSound.Chord", hash: 0x67de559537e02b34) }
        static var circles: String { Localization.translate(key: "NotificationsSound.Circles", hash: 0x9286ac0b222b4d58) }
        static var complete: String { Localization.translate(key: "NotificationsSound.Complete", hash: 0xfd7ceb74b9f1dead) }
        static var glass: String { Localization.translate(key: "NotificationsSound.Glass", hash: 0x3e6d29c481d10406) }
        static var hello: String { Localization.translate(key: "NotificationsSound.Hello", hash: 0xb615acfcfb7baf1d) }
        static var input: String { Localization.translate(key: "NotificationsSound.Input", hash: 0xdc2572d0621bce61) }
        static var keys: String { Localization.translate(key: "NotificationsSound.Keys", hash: 0x182fa31922366eda) }
        static var none: String { Localization.translate(key: "NotificationsSound.None", hash: 0x5187248eb4ff4962) }
        static var note: String { Localization.translate(key: "NotificationsSound.Note", hash: 0xe5ddb19bf4908d3e) }
        static var popcorn: String { Localization.translate(key: "NotificationsSound.Popcorn", hash: 0xf03483dde3f2dbc9) }
        static var pulse: String { Localization.translate(key: "NotificationsSound.Pulse", hash: 0x9be7839ec925caf0) }
        static var synth: String { Localization.translate(key: "NotificationsSound.Synth", hash: 0x70cf06e7fafdd314) }
        static var telegraph: String { Localization.translate(key: "NotificationsSound.Telegraph", hash: 0xec69a096e9e941f1) }
        static var tremolo: String { Localization.translate(key: "NotificationsSound.Tremolo", hash: 0x06e0f8c5f5973a89) }
        static var tritone: String { Localization.translate(key: "NotificationsSound.Tritone", hash: 0x15c57128d2964f85) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var myNotes: String { Localization.translate(key: "Peer.MyNotes", hash: 0xb2ad71012cc17782) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
        static var statusChannel: String { Localization.translate(key: "Peer.Status.channel", hash: 0xadae555405160567) }
        static var statusJustNow: String { Localization.translate(key: "Peer.Status.justNow", hash: 0x6d7fcc9798a8372e) }
        static var statusLastMonth: String { Localization.translate(key: "Peer.Status.lastMonth", hash: 0xbf1e43d0aeee9265) }
        static var statusLastWeek: String { Localization.translate(key: "Peer.Status.lastWeek", hash: 0xfa1756a89f9ab431) }
        static var statusLongTimeAgo: String { Localization.translate(key: "Peer.Status.longTimeAgo", hash: 0x810e87b2664c3049) }
        static func statusMinAgo(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.minAgo_other", pluralHashes: .init(zeroHolder: 0x882f458edd792938, zero: 0x39dc66c700f78499, one: 0x963e0bd561c9e788, two: 0x168be919ae6b83f2, few: 0x138c1a4db0489440, many: 0x210336a3643c4f55, other: 0x8a424cd381f485c2), [p1]) }
        static var statusOnline: String { Localization.translate(key: "Peer.Status.online", hash: 0x4c12952407fac4c9) }
        static var statusRecently: String { Localization.translate(key: "Peer.Status.recently", hash: 0x99e4acbdcaf99bdc) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
        static func statusUsers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Users_other", pluralHashes: .init(zeroHolder: 0x811a2920e1583954, zero: 0x7bb12544f5d8f83d, one: 0x6bd95f2a21246cea, two: 0x6a5d67ab61afc628, few: 0x0e01d80cbe4d6f85, many: 0x32f6f0e83d290d93, other: 0xe6d688726f9828fd), [p1]) }
    }

    enum peerInfo {
        static var notifications: String { Localization.translate(key: "PeerInfo.Notifications", hash: 0x3e39035d37c3e285) }
        static var notificationsDefault: String { Localization.translate(key: "PeerInfo.NotificationsDefault", hash: 0xb51ca7470a9f89e6) }
        static func notificationsDefaultSound(_ p1: String) -> String { Localization.translate(key: "PeerInfo.NotificationsDefaultSound", hash: 0x1d8d27b049f62efa, [p1]) }
    }

    enum peerList {
        static var archiveSettings: String { Localization.translate(key: "PeerList.Archive.Settings", hash: 0x0bd34b24c97a06aa) }
        static var titleArchive: String { Localization.translate(key: "PeerList.Title.Archive", hash: 0xc2dd94663c1ce126) }
        static var titleChats: String { Localization.translate(key: "PeerList.Title.Chats", hash: 0x909c65c8841f7bd3) }
        static var titleContacts: String { Localization.translate(key: "PeerList.Title.Contacts", hash: 0xda908caaf4153486) }
        static var titleForum: String { Localization.translate(key: "PeerList.Title.Forum", hash: 0x84ba1f20e502a731) }
        static var titleSavedMessages: String { Localization.translate(key: "PeerList.Title.SavedMessages", hash: 0x2423611d85ebac2d) }
    }

    enum peersList {
        static var controllerNewStory: String { Localization.translate(key: "PeersList.Controller.NewStory", hash: 0x1dc33b559a672828) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum psa {
        static var chatlist: String { Localization.translate(key: "psa.chatlist", hash: 0x7b7b71aafda3eac7) }
    }

    enum requestJoin {
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
    }

    enum search {
        static var ad: String { Localization.translate(key: "Search.Ad", hash: 0x5cce29588a5b56fa) }
        static var adRemoveAd: String { Localization.translate(key: "Search.Ad.RemoveAd", hash: 0xcd839b1ca17e1bab) }
        static var confirmClearHistory: String { Localization.translate(key: "Search.Confirm.ClearHistory", hash: 0x057f2ad6fb5b8bfd) }
        static var filterAllChats: String { Localization.translate(key: "Search.Filter.AllChats", hash: 0x25477bfb239ce97f) }
        static var filterChannels: String { Localization.translate(key: "Search.Filter.Channels", hash: 0xc574f0cfc030f8b2) }
        static var filterFiles: String { Localization.translate(key: "Search.Filter.Files", hash: 0x397e4c0d99bc8413) }
        static func filterFrom(_ p1: String) -> String { Localization.translate(key: "Search.Filter.From", hash: 0x9981121f23d785ee, [p1]) }
        static var filterGIFs: String { Localization.translate(key: "Search.Filter.GIFs", hash: 0x72681d4c862d56bc) }
        static var filterGroupChats: String { Localization.translate(key: "Search.Filter.GroupChats", hash: 0xb3ebd5acfee562fa) }
        static var filterLinks: String { Localization.translate(key: "Search.Filter.Links", hash: 0x7b02e526d5546e01) }
        static var filterMusic: String { Localization.translate(key: "Search.Filter.Music", hash: 0xdd4196a381dbc143) }
        static var filterPhotos: String { Localization.translate(key: "Search.Filter.Photos", hash: 0x88ffceacb456ce76) }
        static var filterPrivateChats: String { Localization.translate(key: "Search.Filter.PrivateChats", hash: 0x9455cc55cda1b9c5) }
        static var filterVideos: String { Localization.translate(key: "Search.Filter.Videos", hash: 0xe7a35eb1f5fb1be3) }
        static var filterVoice: String { Localization.translate(key: "Search.Filter.Voice", hash: 0xf3b00792cd8c5b49) }
        static func globalChannel1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Search.Global.Channel1_other", pluralHashes: .init(zeroHolder: 0x3f5ddc18814bc02e, zero: 0x7f1eeac9c0c6f5db, one: 0x45bcbee7ff9845fa, two: 0x0938055aed6df27f, few: 0xdc2730dda53bec7d, many: 0xb97d234c8f77e451, other: 0x4659bb1f17f2d272), [p1, p2]) }
        static func globalGroup1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Search.Global.Group1_other", pluralHashes: .init(zeroHolder: 0x68e372ba3bd7a379, zero: 0xd77afc37ab58a3e5, one: 0x3042e6408691f9c0, two: 0x7fae3cc7448c3f61, few: 0x717e6066197a4794, many: 0xb47fcdff2342820c, other: 0xdf5a94effcc68840), [p1, p2]) }
        static var popularDelete: String { Localization.translate(key: "Search.Popular.Delete", hash: 0x68ca0e7ee0498186) }
        static var popularSavedMessages: String { Localization.translate(key: "Search.Popular.SavedMessages", hash: 0x206eaa461351b9c6) }
        static var removeFromRecent: String { Localization.translate(key: "Search.RemoveFromRecent", hash: 0x7c8f66fc6e0372d1) }
        static var separatorAppsPopular: String { Localization.translate(key: "Search.Separator.Apps.Popular", hash: 0x65cad50878f35693) }
        static var separatorAppsYouUse: String { Localization.translate(key: "Search.Separator.Apps.YouUse", hash: 0x722ca63076ae6cd2) }
        static var separatorChannelsJoined: String { Localization.translate(key: "Search.Separator.ChannelsJoined", hash: 0x0e3013ec4da8ca4d) }
        static var separatorChatsAndContacts: String { Localization.translate(key: "Search.Separator.ChatsAndContacts", hash: 0x4348bf645d68feb2) }
        static var separatorGlobalPeers: String { Localization.translate(key: "Search.Separator.GlobalPeers", hash: 0x9ff99575b7511bc4) }
        static var separatorMessages: String { Localization.translate(key: "Search.Separator.Messages", hash: 0xa406506cb66525f1) }
        static var separatorRecent: String { Localization.translate(key: "Search.Separator.Recent", hash: 0x838383040b871d23) }
        static var separatorRecommended: String { Localization.translate(key: "Search.Separator.Recommended", hash: 0xaf8ccb143400ae0e) }
        static var separatorShowAsMessages: String { Localization.translate(key: "Search.Separator.ShowAsMessages", hash: 0x3d264c8368b51138) }
        static var separatorTopics: String { Localization.translate(key: "Search.Separator.Topics", hash: 0x4a1455eb657be58f) }
    }

    enum separator {
        static var clear: String { Localization.translate(key: "Separator.Clear", hash: 0x5b78ca95440c38f7) }
        static var showLess: String { Localization.translate(key: "Separator.ShowLess", hash: 0x22d943eb4c7306fc) }
        static var showMore: String { Localization.translate(key: "Separator.ShowMore", hash: 0x758f0d009b348dad) }
    }

    enum star {
        static func auctionListActiveAuctions(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.List.ActiveAuctions_other", pluralHashes: .init(zeroHolder: 0xec0602011b455524, zero: 0xe8707e295b212626, one: 0x90a82805b835cab9, two: 0x1f48827267ccddb6, few: 0x4bf1772c4addb82e, many: 0x36ea5fd737bcfdcf, other: 0x6d0714e531360b62), [p1]) }
        static var auctionOptionInfoOutbid: String { Localization.translate(key: "Star.Auction.Option.Info.Outbid", hash: 0xfc4c73a4734447c5) }
        static func auctionOptionInfoOutbidCountable(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Option.Info.OutbidCountable_other", pluralHashes: .init(zeroHolder: 0x394cb6211de7714a, zero: 0xe1e7d50b612b3da3, one: 0x62bb5c42c6811669, two: 0x16af88e7a5e3a2d4, few: 0xd0b861c6edb19cb1, many: 0x4b39924340ef4b4e, other: 0x079945217ab00c4f), [p1]) }
        static func auctionOptionInfoYouAreWinning(_ p1: Int) -> String { Localization.translate(key: "Star.Auction.Option.Info.YouAreWinning_other", pluralHashes: .init(zeroHolder: 0xb0c797a820dd89bf, zero: 0xf03d1e3fc52793c2, one: 0xe77ac14400e77263, two: 0xa0d436fd4e2a1627, few: 0xaaa94cc9275e7843, many: 0x2b71bcb4e1e785a6, other: 0xe77d88388d8069a2), [p1]) }
        static var auctionOptionInfoYouAreWinningInAll: String { Localization.translate(key: "Star.Auction.Option.Info.YouAreWinningInAll", hash: 0xa8ed9d830852e900) }
        static var auctionOptionInfoYouHaveBeenOutbidInAll: String { Localization.translate(key: "Star.Auction.Option.Info.YouHaveBeenOutbidInAll", hash: 0xf79c2552a852d9b5) }
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum story {
        static var controlsMenuStealtMode: String { Localization.translate(key: "Story.Controls.Menu.StealtMode", hash: 0xe588a517c1636826) }
        static func tooltipStealthModeActive(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.StealthMode.Active", hash: 0x2034fa9ffdfab07b, [p1]) }
    }

    enum storyChatListView {
        static var addStory: String { Localization.translate(key: "StoryChatListView.AddStory", hash: 0xb28c89232089f295) }
        static var addStoryAccessibilitySuffix: String { Localization.translate(key: "StoryChatListView.AddStoryAccessibilitySuffix", hash: 0x9e3705db3e747951) }
        static var newStory: String { Localization.translate(key: "StoryChatListView.NewStory", hash: 0x612ac8574e37766e) }
        static var uploading: String { Localization.translate(key: "StoryChatListView.Uploading", hash: 0x9317a5382cec5cf4) }
    }

    enum storyList {
        static var contextArchive: String { Localization.translate(key: "StoryList.Context.Archive", hash: 0x872a20e07f1e5635) }
        static var contextArchivedStories: String { Localization.translate(key: "StoryList.Context.ArchivedStories", hash: 0x17e62e15dd241ccd) }
        static var contextOpenChannel: String { Localization.translate(key: "StoryList.Context.OpenChannel", hash: 0x8d0b82c6503b0587) }
        static var contextSavedStories: String { Localization.translate(key: "StoryList.Context.SavedStories", hash: 0x9f601da63f544a2a) }
        static var contextSendMessage: String { Localization.translate(key: "StoryList.Context.SendMessage", hash: 0xb767ec81502ae8a4) }
        static var contextUnarchive: String { Localization.translate(key: "StoryList.Context.Unarchive", hash: 0x4bde9d6d524a3ec3) }
        static var contextViewProfile: String { Localization.translate(key: "StoryList.Context.ViewProfile", hash: 0xab09facbff4e151c) }
        static var myStory: String { Localization.translate(key: "StoryList.MyStory", hash: 0x04fab6ac93b8a764) }
        static func tooltipArchive(_ p1: String) -> String { Localization.translate(key: "StoryList.TooltipArchive", hash: 0x722844ba422d4d04, [p1]) }
        static func tooltipUnarchive(_ p1: String) -> String { Localization.translate(key: "StoryList.TooltipUnarchive", hash: 0xba19cac8caf30a80, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
        static var you: String { Localization.translate(key: "You", hash: 0x108b5930b6deaf12) }
    }

    enum update {
        static var updateTelegram: String { Localization.translate(key: "Update.UpdateTelegram", hash: 0x8e351ca0a67120f6) }
    }

    enum voiceOver {
        static var chatListArchiveOptions: String { Localization.translate(key: "VoiceOver.ChatList.ArchiveOptions", hash: 0x8ebdf4a3fc9b322f) }
        static var chatListCommunityOptions: String { Localization.translate(key: "VoiceOver.ChatList.CommunityOptions", hash: 0x149d421a459b80c7) }
        static var chatListMessage: String { Localization.translate(key: "VoiceOver.ChatList.Message", hash: 0xfa5022b2fa145384) }
        static var chatListMessageEmpty: String { Localization.translate(key: "VoiceOver.ChatList.MessageEmpty", hash: 0x95d1693877ad884b) }
        static func chatListMessageFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.ChatList.MessageFrom", hash: 0x4d0b987567bc61ba, [p1]) }
        static var chatListMessageRead: String { Localization.translate(key: "VoiceOver.ChatList.MessageRead", hash: 0xb42782c246aa4084) }
        static var chatListOpenCommunity: String { Localization.translate(key: "VoiceOver.ChatList.OpenCommunity", hash: 0xcf33f45a314e93ba) }
        static var chatListOutgoingMessage: String { Localization.translate(key: "VoiceOver.ChatList.OutgoingMessage", hash: 0xfa27ed8aeb74e3e3) }
        static var chatListSavedMessagesOptions: String { Localization.translate(key: "VoiceOver.ChatList.SavedMessagesOptions", hash: 0xf649eed62e054e51) }
        static func chatUnreadMessages(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.UnreadMessages_other", pluralHashes: .init(zeroHolder: 0x233fff467b67265f, zero: 0x50fd96e3f2617ee4, one: 0xd1177e06ad7973b8, two: 0x1d6523fba919eb18, few: 0x714c6c8bb71e1f50, many: 0xb7733770d3c09c0d, other: 0x1641f2e260c902c8), [p1]) }
        static var commonAdd: String { Localization.translate(key: "VoiceOver.Common.Add", hash: 0xd5d021055423d118) }
        static func commonBackTo(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.BackTo", hash: 0xabb9d78eb924217d, [p1]) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonStories: String { Localization.translate(key: "VoiceOver.Common.Stories", hash: 0xa65a1dc21dbeab92) }
        static var commonStory: String { Localization.translate(key: "VoiceOver.Common.Story", hash: 0xb0338633ada8cbbc) }
        static var commonTabs: String { Localization.translate(key: "VoiceOver.Common.Tabs", hash: 0xb2cca6fa8ce8dad4) }
        static var commonUnread: String { Localization.translate(key: "VoiceOver.Common.Unread", hash: 0x1a7f5ae7e0a4d7c3) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
        static var contactsAddContact: String { Localization.translate(key: "VoiceOver.Contacts.AddContact", hash: 0xcb97490b159c8460) }
        static var navigationCompose: String { Localization.translate(key: "VoiceOver.Navigation.Compose", hash: 0x0cce30ff513ec49b) }
        static var navigationProxySettings: String { Localization.translate(key: "VoiceOver.Navigation.ProxySettings", hash: 0x8a6c5ee186bfffdf) }
        static var searchFilters: String { Localization.translate(key: "VoiceOver.Search.Filters", hash: 0xb7a29b4a94d3e7e6) }
    }
}
