import Foundation
import Localization

enum L {
    enum business {
        static var awayMessageTitle: String { Localization.translate(key: "Business.AwayMessage.Title", hash: 0x4c5320236a7c0947) }
        static var awayOnlyOffline: String { Localization.translate(key: "Business.Away.OnlyOffline", hash: 0x2f37854d8361d709) }
        static var awayOnlyOfflineInfo: String { Localization.translate(key: "Business.Away.OnlyOffline.Info", hash: 0x11dfd2ad98e26da6) }
        static var chatBotManageGifts: String { Localization.translate(key: "Business.ChatBot.ManageGifts", hash: 0x34f53de971abd63c) }
        static var chatBotManageGiftsSell: String { Localization.translate(key: "Business.ChatBot.ManageGifts.Sell", hash: 0xfdd5caa6e4dd2cd6) }
        static var chatBotManageGiftsSettings: String { Localization.translate(key: "Business.ChatBot.ManageGifts.Settings", hash: 0xf60f3306aac72a78) }
        static var chatBotManageGiftsTransfer: String { Localization.translate(key: "Business.ChatBot.ManageGifts.Transfer", hash: 0x16202636b85a4f1e) }
        static var chatBotManageGiftsTransferStars: String { Localization.translate(key: "Business.ChatBot.ManageGifts.TransferStars", hash: 0xc9eb167f3ccc01cb) }
        static var chatBotManageGiftsView: String { Localization.translate(key: "Business.ChatBot.ManageGifts.View", hash: 0x0b92a45c6f026de6) }
        static var chatBotManageMessages: String { Localization.translate(key: "Business.ChatBot.ManageMessages", hash: 0x9fe191e116ed14d6) }
        static var chatBotManageMessagesDeleteReceived: String { Localization.translate(key: "Business.ChatBot.ManageMessages.DeleteReceived", hash: 0xcbf7732d830feb40) }
        static var chatBotManageMessagesDeleteSent: String { Localization.translate(key: "Business.ChatBot.ManageMessages.DeleteSent", hash: 0xae8319c884908702) }
        static var chatBotManageMessagesMark: String { Localization.translate(key: "Business.ChatBot.ManageMessages.Mark", hash: 0x521bf561abdba404) }
        static var chatBotManageMessagesReply: String { Localization.translate(key: "Business.ChatBot.ManageMessages.Reply", hash: 0x9e31a25ba7a683e9) }
        static var chatBotManageProfile: String { Localization.translate(key: "Business.ChatBot.ManageProfile", hash: 0x0f9792e8a2f8b531) }
        static var chatBotManageProfileAvatar: String { Localization.translate(key: "Business.ChatBot.ManageProfile.Avatar", hash: 0x87a945b030935cc5) }
        static var chatBotManageProfileBio: String { Localization.translate(key: "Business.ChatBot.ManageProfile.Bio", hash: 0x9bff50068cba5202) }
        static var chatBotManageProfileName: String { Localization.translate(key: "Business.ChatBot.ManageProfile.Name", hash: 0x37f6a397eab97c83) }
        static var chatBotManageProfileUsername: String { Localization.translate(key: "Business.ChatBot.ManageProfile.Username", hash: 0xf008bcb51b6ba921) }
        static var chatBotManageStories: String { Localization.translate(key: "Business.ChatBot.ManageStories", hash: 0x6c1e3a8a2d165310) }
        static var chatBotsBotNotSupported: String { Localization.translate(key: "Business.ChatBots.BotNotSupported", hash: 0x8a72c6797e636757) }
        static var chatBotsFooter: String { Localization.translate(key: "Business.ChatBots.Footer", hash: 0x51e7251ffe34a53b) }
        static var chatbotsAdd: String { Localization.translate(key: "Business.Chatbots.Add", hash: 0x223f720925af69f1) }
        static var chatbotsChatTypes: String { Localization.translate(key: "Business.Chatbots.ChatTypes", hash: 0x495a2a2cd6871ff3) }
        static var chatbotsHeader: String { Localization.translate(key: "Business.Chatbots.Header", hash: 0x3d04da36a9d8496b) }
        static var chatbotsNotFound: String { Localization.translate(key: "Business.Chatbots.NotFound", hash: 0xba6e340729dec0b5) }
        static var chatbotsPermissionHeader: String { Localization.translate(key: "Business.Chatbots.Permission.Header", hash: 0xc00b460607d0dcc5) }
        static var chatbotsPlaceholder: String { Localization.translate(key: "Business.Chatbots.Placeholder", hash: 0xf0200ce66a29f122) }
        static var chatbotsTitle: String { Localization.translate(key: "Business.Chatbots.Title", hash: 0x423759b2c93961bd) }
        static func greetingMessageNoActivityDays(_ p1: Int) -> String { Localization.translate(key: "Business.GreetingMessage.NoActivity.Days_other", pluralHashes: .init(zeroHolder: 0xe88627517bec6873, zero: 0x66eba90b349f42e4, one: 0xf2749e752a61e848, two: 0x8e160b00df07eb3a, few: 0xf8dbd6a8c5fa95f7, many: 0x7634ba4c46d59d2e, other: 0x60c31da117933d18), [p1]) }
        static var greetingMessageNoActivityInfo: String { Localization.translate(key: "Business.GreetingMessage.NoActivity.Info", hash: 0xb7d87b0ae8b018aa) }
        static var greetingMessageNoActivityTitle: String { Localization.translate(key: "Business.GreetingMessage.NoActivity.Title", hash: 0xfa5c8d7fe63c3215) }
        static var greetingMessageTitle: String { Localization.translate(key: "Business.GreetingMessage.Title", hash: 0xe9ad43f9be04b422) }
        static var hours24Hours: String { Localization.translate(key: "Business.Hours.24Hours", hash: 0x9a751311f6c237e0) }
        static var hoursAddSet: String { Localization.translate(key: "Business.Hours.AddSet", hash: 0xbf576c9e342ef6bf) }
        static var hoursAddSetInfo: String { Localization.translate(key: "Business.Hours.AddSet.Info", hash: 0x5b1921449974b33f) }
        static var hoursBusinessHours: String { Localization.translate(key: "Business.Hours.BusinessHours", hash: 0x17987736cd7ebefc) }
        static var hoursClosed: String { Localization.translate(key: "Business.Hours.Closed", hash: 0x24bd7c19934585f5) }
        static var hoursHeader: String { Localization.translate(key: "Business.Hours.Header", hash: 0xc360bb351345ecdb) }
        static var hoursIntersectionError: String { Localization.translate(key: "Business.Hours.IntersectionError", hash: 0x1a86e18a1899b8c5) }
        static var hoursSetClosingTime: String { Localization.translate(key: "Business.Hours.Set.ClosingTime", hash: 0x0e6398da58c921e2) }
        static var hoursSetOpeningTime: String { Localization.translate(key: "Business.Hours.Set.OpeningTime", hash: 0xcf9d64ccf50abd56) }
        static var hoursSetRemove: String { Localization.translate(key: "Business.Hours.Set.Remove", hash: 0x4cff4027c5166c41) }
        static var hoursSetTitle: String { Localization.translate(key: "Business.Hours.Set.Title", hash: 0x63561c16bfa2d783) }
        static var hoursShowHours: String { Localization.translate(key: "Business.Hours.ShowHours", hash: 0x87d77e95ca7e15a3) }
        static var hoursTimezone: String { Localization.translate(key: "Business.Hours.Timezone", hash: 0x1102eaa5f7ba1343) }
        static var hoursTitle: String { Localization.translate(key: "Business.Hours.Title", hash: 0x6b19c91fefbd179c) }
        static var hoursUTC: String { Localization.translate(key: "Business.Hours.UTC", hash: 0xa08f1979a3024825) }
        static var introEmptyText: String { Localization.translate(key: "Business.Intro.Empty.Text", hash: 0x245632076369fd15) }
        static var introEmptyTitle: String { Localization.translate(key: "Business.Intro.Empty.Title", hash: 0xdc49227ffa65ad93) }
        static var introInfo: String { Localization.translate(key: "Business.Intro.Info", hash: 0x337852b675cfc2ae) }
        static var introPlaceholderText: String { Localization.translate(key: "Business.Intro.Placeholder.Text", hash: 0xb02a5ce6f025516e) }
        static var introPlaceholderTitle: String { Localization.translate(key: "Business.Intro.Placeholder.Title", hash: 0xf45ae7075dae6f57) }
        static var introReset: String { Localization.translate(key: "Business.Intro.Reset", hash: 0x026c92c7bbf6477a) }
        static var introStickerInfo: String { Localization.translate(key: "Business.Intro.Sticker.Info", hash: 0xa3ac0f1d663f1cb0) }
        static var introStickerRandom: String { Localization.translate(key: "Business.Intro.Sticker.Random", hash: 0x72f675418e358e9e) }
        static var introStickerText: String { Localization.translate(key: "Business.Intro.Sticker.Text", hash: 0x77a6027ceb5cf06f) }
        static var introTitle: String { Localization.translate(key: "Business.Intro.Title", hash: 0x1d66c4ed152936b0) }
        static var linksBlock: String { Localization.translate(key: "Business.Links.Block", hash: 0xd11fc356039d3a20) }
        static var linksConfirmRemove: String { Localization.translate(key: "Business.Links.ConfirmRemove", hash: 0xa2c9c405d8e84306) }
        static var linksCreate: String { Localization.translate(key: "Business.Links.Create", hash: 0xa1b1b1b959d5ff8a) }
        static func linksCreateInfoFull(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Business.Links.CreateInfo.Full", hash: 0x055b6335d60ac6d6, [p1, p2]) }
        static func linksCreateInfoPhone(_ p1: String) -> String { Localization.translate(key: "Business.Links.CreateInfo.Phone", hash: 0x2c048e0fb1cfc007, [p1]) }
        static var linksInfo: String { Localization.translate(key: "Business.Links.Info", hash: 0x03e124509b810ea8) }
        static func linksItemClicks(_ p1: Int) -> String { Localization.translate(key: "Business.Links.Item.Clicks_other", pluralHashes: .init(zeroHolder: 0xc8f7c7a306777875, zero: 0xe6ed6c1ba1afcc53, one: 0xafe587d90875175e, two: 0xe3d871d760a43c0f, few: 0x354bd23938977bbd, many: 0x9cad3a8a4e73d873, other: 0xbe221381fcff3c51), [p1]) }
        static var linksItemCopy: String { Localization.translate(key: "Business.Links.Item.Copy", hash: 0xa6bb852771d18dfc) }
        static var linksItemDelete: String { Localization.translate(key: "Business.Links.Item.Delete", hash: 0xfd5befa57715954d) }
        static var linksItemEditName: String { Localization.translate(key: "Business.Links.Item.EditName", hash: 0xc2d092e09f358684) }
        static var linksItemNoText: String { Localization.translate(key: "Business.Links.Item.NoText", hash: 0x3c26fecd7f3346a6) }
        static var linksItemShare: String { Localization.translate(key: "Business.Links.Item.Share", hash: 0xe13a23cfc40921b4) }
        static var linksNameInfo: String { Localization.translate(key: "Business.Links.Name.Info", hash: 0xf6ee637035d5cf6d) }
        static var linksNamePlaceholder: String { Localization.translate(key: "Business.Links.Name.Placeholder", hash: 0x9c12c9dbd39cdccb) }
        static var linksNameTitle: String { Localization.translate(key: "Business.Links.Name.Title", hash: 0xf8f0c6a491d5819f) }
        static var linksTitle: String { Localization.translate(key: "Business.Links.Title", hash: 0x27ef05e9f2f50299) }
        static var linksTooltipSaved: String { Localization.translate(key: "Business.Links.Tooltip.Saved", hash: 0xcedc3d8801f505c1) }
        static var locationEnterAddress: String { Localization.translate(key: "Business.Location.EnterAddress", hash: 0xf5008f45207e846a) }
        static var locationHeader: String { Localization.translate(key: "Business.Location.Header", hash: 0x89ec6898a53b30d9) }
        static var locationRemove: String { Localization.translate(key: "Business.Location.Remove", hash: 0x60bad7ef8f6cadc8) }
        static var locationSetOnMap: String { Localization.translate(key: "Business.Location.SetOnMap", hash: 0x869007d4f7cc1200) }
        static var locationTitle: String { Localization.translate(key: "Business.Location.Title", hash: 0xa801db922ba4a80c) }
        static var messageContact: String { Localization.translate(key: "Business.Message.Contact", hash: 0x65d1e59f342a6463) }
        static var messageNonContact: String { Localization.translate(key: "Business.Message.NonContact", hash: 0xa032beaf90de3a56) }
        static var messageRecepientsAll: String { Localization.translate(key: "Business.Message.Recepients.All", hash: 0xa386a54bf266b20f) }
        static var messageRecepientsExclude: String { Localization.translate(key: "Business.Message.Recepients.Exclude", hash: 0x1c8bb6eaa3709897) }
        static var messageRecepientsExcludeInfo: String { Localization.translate(key: "Business.Message.Recepients.Exclude.Info", hash: 0xbdbdbd7d2c3e6a04) }
        static var messageRecepientsExcludeTitle: String { Localization.translate(key: "Business.Message.Recepients.Exclude.Title", hash: 0xd9746bf583b62760) }
        static var messageRecepientsInclude: String { Localization.translate(key: "Business.Message.Recepients.Include", hash: 0x34ac4b8f41d10ff7) }
        static var messageRecepientsIncludeInfo: String { Localization.translate(key: "Business.Message.Recepients.Include.Info", hash: 0x25082c5cbaa696b1) }
        static var messageRecepientsIncludeTitle: String { Localization.translate(key: "Business.Message.Recepients.Include.Title", hash: 0x1df244c92e607c78) }
        static var messageRecepientsSelected: String { Localization.translate(key: "Business.Message.Recepients.Selected", hash: 0x77fd0b2bd56e5e87) }
        static var messageRecepientsTitle: String { Localization.translate(key: "Business.Message.Recepients.Title", hash: 0x19b3d5b4fed58526) }
        static var messageScheduleAlwaysSend: String { Localization.translate(key: "Business.Message.Schedule.AlwaysSend", hash: 0x42d36586aaf7251e) }
        static var messageScheduleCustom: String { Localization.translate(key: "Business.Message.Schedule.Custom", hash: 0xcc102d9980eed707) }
        static var messageScheduleCustomEndTime: String { Localization.translate(key: "Business.Message.Schedule.Custom.EndTime", hash: 0x0f282cfb70e0cd3f) }
        static var messageScheduleCustomStartTime: String { Localization.translate(key: "Business.Message.Schedule.Custom.StartTime", hash: 0xdc34dbbe3e61706a) }
        static var messageScheduleOutsideHours: String { Localization.translate(key: "Business.Message.Schedule.OutsideHours", hash: 0xd1eabba2d30bdf9b) }
        static var messageScheduleTitle: String { Localization.translate(key: "Business.Message.Schedule.Title", hash: 0x9ac7a2105db7afa5) }
        static var messageSelectPeersChatTypes: String { Localization.translate(key: "Business.Message.SelectPeers.ChatTypes", hash: 0x87f8d10a3feb5125) }
        static var messageSelectPeersChats: String { Localization.translate(key: "Business.Message.SelectPeers.Chats", hash: 0xc5d311c701042b44) }
        static var quickReplyAdd: String { Localization.translate(key: "Business.QuickReply.Add", hash: 0xcce0742ab9108c3b) }
        static var quickReplyAddError: String { Localization.translate(key: "Business.QuickReply.Add.Error", hash: 0xddb04b6f99728cc7) }
        static var quickReplyAddInfo: String { Localization.translate(key: "Business.QuickReply.Add.Info", hash: 0x7610819e77b8f91e) }
        static var quickReplyAddPlaceholder: String { Localization.translate(key: "Business.QuickReply.Add.Placeholder", hash: 0x74b1d4ec6585342c) }
        static var quickReplyConfirmDelete: String { Localization.translate(key: "Business.QuickReply.ConfirmDelete", hash: 0x0405322e65044292) }
        static var quickReplyEditInfo: String { Localization.translate(key: "Business.QuickReply.Edit.Info", hash: 0xa877f261ee2ca1e7) }
        static var quickReplyEditName: String { Localization.translate(key: "Business.QuickReply.EditName", hash: 0xca257dbe5887f932) }
        static var quickReplyHeader: String { Localization.translate(key: "Business.QuickReply.Header", hash: 0x171a71b9e6cb7474) }
        static func quickReplyMore1(_ p1: Int) -> String { Localization.translate(key: "Business.QuickReply.More1_other", pluralHashes: .init(zeroHolder: 0xe55f3fa576c55240, zero: 0xe4c8e179055b60dd, one: 0xa4479acba31a821a, two: 0x9e9f6af839b3e0db, few: 0xd17571134f758405, many: 0xcd6c53c3d5f3cccb, other: 0x2914b7f2b0fe62c7), [p1]) }
        static var quickReplyTitle: String { Localization.translate(key: "Business.QuickReply.Title", hash: 0xf961ba74689fa2cd) }
        static var scheduleEnd: String { Localization.translate(key: "Business.ScheduleEnd", hash: 0x3a4ce2732a320d31) }
        static var scheduleStart: String { Localization.translate(key: "Business.ScheduleStart", hash: 0x39bb172afe9fc81d) }
        static var selectPeersLimit: String { Localization.translate(key: "Business.SelectPeers.Limit", hash: 0xb56cf5784ecc4bb2) }
        static var updated: String { Localization.translate(key: "Business.Updated", hash: 0xa38af0171569483c) }
    }

    enum chatList {
        static var filterAddDone: String { Localization.translate(key: "ChatList.Filter.Add.Done", hash: 0x9c422b0e9ca9e767) }
    }

    enum chatbotSetup {
        static func giftWarningCombinedText(_ p1: String) -> String { Localization.translate(key: "ChatbotSetup.Gift.Warning.CombinedText", hash: 0xae9797478095ba44, [p1]) }
        static func giftWarningGiftsText(_ p1: String) -> String { Localization.translate(key: "ChatbotSetup.Gift.Warning.GiftsText", hash: 0xb916e10aae41b9da, [p1]) }
        static var giftWarningProceed: String { Localization.translate(key: "ChatbotSetup.Gift.Warning.Proceed", hash: 0x3142553798ab25f3) }
        static func giftWarningStarsText(_ p1: String) -> String { Localization.translate(key: "ChatbotSetup.Gift.Warning.StarsText", hash: 0xf5ff44bcb973f648, [p1]) }
        static var giftWarningTitle: String { Localization.translate(key: "ChatbotSetup.Gift.Warning.Title", hash: 0x03aa0d5cdd6ae99d) }
        static func giftWarningUsernameText(_ p1: String) -> String { Localization.translate(key: "ChatbotSetup.Gift.Warning.UsernameText", hash: 0x3d47231f960a28af, [p1]) }
    }

    enum context {
        static var remove: String { Localization.translate(key: "Context.Remove", hash: 0xe402cd838d4d7b96) }
    }

    enum modal {
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var save: String { Localization.translate(key: "Modal.Save", hash: 0xa32c29c95383babb) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
    }

    enum premium {
        static var limitReached: String { Localization.translate(key: "Premium.Limit.Reached", hash: 0x01ef9bda2749fbaf) }
    }

    enum requestJoin {
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum voiceOver {
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonLocation: String { Localization.translate(key: "VoiceOver.Common.Location", hash: 0xac6aef8d5fba7039) }
        static var commonRemove: String { Localization.translate(key: "VoiceOver.Common.Remove", hash: 0x172e8d144f9c0052) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
    }

    enum weekday {
        static var friday: String { Localization.translate(key: "Weekday.Friday", hash: 0xa69762fadcb869b5) }
        static var monday: String { Localization.translate(key: "Weekday.Monday", hash: 0x0d01fcc9801f6790) }
        static var saturday: String { Localization.translate(key: "Weekday.Saturday", hash: 0x0fef8229ce352c3f) }
        static var sunday: String { Localization.translate(key: "Weekday.Sunday", hash: 0x441a13ec71fc1f5b) }
        static var thursday: String { Localization.translate(key: "Weekday.Thursday", hash: 0x162da1c4191b806d) }
        static var tuesday: String { Localization.translate(key: "Weekday.Tuesday", hash: 0x69c69d49de469804) }
        static var wednesday: String { Localization.translate(key: "Weekday.Wednesday", hash: 0xe4765550ee2c0d9c) }
    }
}
