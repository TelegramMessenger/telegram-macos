import Foundation
import Localization

enum L {
    enum alert {
        static var discard: String { Localization.translate(key: "Alert.Discard", hash: 0x63936fe1ce2f8a8c) }
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
    }

    enum blockContact {
        static func optionsAction(_ p1: String) -> String { Localization.translate(key: "BlockContact.Options.Action", hash: 0xfe08721244fe78a6, [p1]) }
        static var optionsDeleteChat: String { Localization.translate(key: "BlockContact.Options.DeleteChat", hash: 0x8c8d8b337a6daf40) }
        static var optionsReport: String { Localization.translate(key: "BlockContact.Options.Report", hash: 0x300d2172d1e7e808) }
        static var optionsTitle: String { Localization.translate(key: "BlockContact.Options.Title", hash: 0xd12b3e09c8517aa2) }
        static func title(_ p1: String) -> String { Localization.translate(key: "BlockContact.Title", hash: 0x6b7eb6553075423d, [p1]) }
    }

    enum bot {
        static var transferOwnerErrorEnable2FA: String { Localization.translate(key: "Bot.TransferOwner.Error.Enable2FA", hash: 0x122e5a5697fa72e3) }
        static var transferOwnerErrorText: String { Localization.translate(key: "Bot.TransferOwner.Error.Text", hash: 0xf57b22ca49f01a75) }
        static var transferOwnerErrorTitle: String { Localization.translate(key: "Bot.TransferOwner.Error.Title", hash: 0xbda78e0b85d8b0a6) }
        static var transferOwnershipPasswordDesc: String { Localization.translate(key: "Bot.TransferOwnership.Password.Desc", hash: 0x7893f76c8edce98f) }
        static var transferOwnershipPasswordTitle: String { Localization.translate(key: "Bot.TransferOwnership.Password.Title", hash: 0x4a461ce149ca198d) }
    }

    enum broadcastGroups {
        static var limitAlertLearnMore: String { Localization.translate(key: "BroadcastGroups.LimitAlert.LearnMore", hash: 0x5fd0e8a1c6571925) }
        static var limitAlertSettingsTip: String { Localization.translate(key: "BroadcastGroups.LimitAlert.SettingsTip", hash: 0x2e8f2101b6a3f50f) }
        static func limitAlertText(_ p1: String) -> String { Localization.translate(key: "BroadcastGroups.LimitAlert.Text", hash: 0x4e46cdd572acdbea, [p1]) }
        static var limitAlertTitle: String { Localization.translate(key: "BroadcastGroups.LimitAlert.Title", hash: 0x3fc31bbd93730486) }
    }

    enum channelStats {
        static func sharesCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.SharesCount_other", pluralHashes: .init(zeroHolder: 0x01d8f54a9b7fa583, zero: 0x2c9c8627f90a2d0d, one: 0xd0b6c0bde16082f6, two: 0x578f31824ba56ad0, few: 0xf3a4910d3411bf09, many: 0xb39c038552ec553c, other: 0xc3dc43b9904ee12b), [p1]) }
        static func viewsCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x23e48bbcfedde4e8, zero: 0x326e561924315600, one: 0xd757e10e858ab9f0, two: 0x8e77ffd706aeab2b, few: 0x47900680a637fe23, many: 0xc7f7ef8505693747, other: 0x479cf2acaaa7ad62), [p1]) }
    }

    enum chat {
        static var activityRowItemHideDetails: String { Localization.translate(key: "Chat.ActivityRowItem.HideDetails", hash: 0xad549ce36aaad820) }
        static var activityRowItemInput: String { Localization.translate(key: "Chat.ActivityRowItem.Input", hash: 0xcfeab676a36ab9ff) }
        static var activityRowItemOutput: String { Localization.translate(key: "Chat.ActivityRowItem.Output", hash: 0x75c09904f7d674a0) }
        static var activityRowItemShowWhatThisStepDid: String { Localization.translate(key: "Chat.ActivityRowItem.ShowWhatThisStepDid", hash: 0xf19d6fba5ef8015c) }
        static var adWhatThis: String { Localization.translate(key: "Chat.Ad.WhatThis", hash: 0x3b819da3cce414de) }
        static var alwaysUseAIHintOffTitle: String { Localization.translate(key: "Chat.AlwaysUseAI.HintOffTitle", hash: 0x5582aa0cd0fa25b3) }
        static func bubblesForwardedFromNew(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedFrom_New", hash: 0xb8b20d6be605a996, [p1]) }
        static func bubblesForwardedFromWithPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedFrom_WithPhoto", hash: 0x861e3653baaf3d71, [p1]) }
        static func bubblesForwardedStory(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedStory", hash: 0x5787effd0a4826c6, [p1]) }
        static var channelBadge: String { Localization.translate(key: "Chat.ChannelBadge", hash: 0x2005c15c2d90dce8) }
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
        static func confirmDeleteMessages1(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteMessages1_other", pluralHashes: .init(zeroHolder: 0x011951d0daf1b122, zero: 0x6a1c448527568b4c, one: 0xc3c4787ea9e246c1, two: 0x090cad0794ea4001, few: 0x0affa1b0f0413d29, many: 0x24a6237651fa9a45, other: 0xab52720fc3cbc063), [p1]) }
        static var confirmReportSpam: String { Localization.translate(key: "Chat.Confirm.ReportSpam", hash: 0xc5136a62f4caf52d) }
        static var confirmReportSpamChannel: String { Localization.translate(key: "Chat.Confirm.ReportSpam.Channel", hash: 0xab50ee5efd5e7575) }
        static var confirmReportSpamGroup: String { Localization.translate(key: "Chat.Confirm.ReportSpam.Group", hash: 0xe2536e260c2b2da3) }
        static var confirmReportSpamHeader: String { Localization.translate(key: "Chat.Confirm.ReportSpam.Header", hash: 0x3899544aca96051d) }
        static var confirmReportSpamUser: String { Localization.translate(key: "Chat.Confirm.ReportSpamUser", hash: 0xe1c10e89fed2cb6c) }
        static var confirmUnpin: String { Localization.translate(key: "Chat.Confirm.Unpin", hash: 0xba0f7e913e4f14b6) }
        static var confirmUnpinHeader: String { Localization.translate(key: "Chat.Confirm.Unpin.Header", hash: 0xf5634bbebf2f1287) }
        static var confirmUnpinOK: String { Localization.translate(key: "Chat.Confirm.Unpin.OK", hash: 0x8bb9d81012309045) }
        static var contactSendMessage: String { Localization.translate(key: "Chat.Contact.SendMessage", hash: 0x71646e3d2c620af9) }
        static var contextClearScheduledConfirmHeader: String { Localization.translate(key: "Chat.Context.ClearScheduled.Confirm.Header", hash: 0xb5860f725f0fbfbb) }
        static var contextClearScheduledConfirmInfo: String { Localization.translate(key: "Chat.Context.ClearScheduled.Confirm.Info", hash: 0xff082571b84815ec) }
        static var contextClearScheduledConfirmOK: String { Localization.translate(key: "Chat.Context.ClearScheduled.Confirm.OK", hash: 0x3ac507eabea0c20e) }
        static var contextCopyWidgetCode: String { Localization.translate(key: "Chat.Context.CopyWidgetCode", hash: 0xf3456268bef8cefc) }
        static var contextInstallWidget: String { Localization.translate(key: "Chat.Context.InstallWidget", hash: 0xbc82c02b2c27f71f) }
        static var contextMessageEffectAdd: String { Localization.translate(key: "Chat.Context.MessageEffect.Add", hash: 0x983d30a98fb5f1b9) }
        static var contextReportFalsePositiveThanks: String { Localization.translate(key: "Chat.Context.ReportFalsePositive.Thanks", hash: 0x0ac225654bed51a5) }
        static var contextTodoCheck: String { Localization.translate(key: "Chat.Context.Todo.Check", hash: 0x4320ace83e978560) }
        static var contextTodoDeleteConfirm: String { Localization.translate(key: "Chat.Context.Todo.Delete.Confirm", hash: 0x656f3638a765b56b) }
        static var contextTodoUncheck: String { Localization.translate(key: "Chat.Context.Todo.Uncheck", hash: 0x09f7fb2dded74ad2) }
        static var controllerAIAssistant: String { Localization.translate(key: "Chat.Controller.AIAssistant", hash: 0xbab6ffdba11dcbb7) }
        static var controllerAIRewriteFailed: String { Localization.translate(key: "Chat.Controller.AIRewriteFailed", hash: 0x9733c70e77ae0e3d) }
        static var controllerAddressCopied: String { Localization.translate(key: "Chat.Controller.AddressCopied", hash: 0x7f1808a73f2cfc60) }
        static var controllerBlockBot: String { Localization.translate(key: "Chat.Controller.BlockBot", hash: 0x7ec31375e8564fd1) }
        static var controllerInvitationReported: String { Localization.translate(key: "Chat.Controller.InvitationReported", hash: 0x9ef2550339821e92) }
        static var controllerReportThePersonWhoInvitedYouToThisBot: String { Localization.translate(key: "Chat.Controller.ReportThePersonWhoInvitedYouToThisBot", hash: 0x7b7af7da5cb5a41f) }
        static var discussionMessageDeleted: String { Localization.translate(key: "Chat.Discussion.MessageDeleted", hash: 0xc222e2537a4b3614) }
        static var editCancelText: String { Localization.translate(key: "Chat.Edit.Cancel.Text", hash: 0x198a91fc0abed95f) }
        static var emojiDartResultNew: String { Localization.translate(key: "Chat.Emoji.Dart.ResultNew", hash: 0xc2a4dacda7905132) }
        static func emojiDefResultNew(_ p1: String) -> String { Localization.translate(key: "Chat.Emoji.Def.ResultNew", hash: 0xb7e2aa9596870364, [p1]) }
        static var emojiDiceResultNew: String { Localization.translate(key: "Chat.Emoji.Dice.ResultNew", hash: 0x5c5d05e6fd477689) }
        static var emojiSend: String { Localization.translate(key: "Chat.Emoji.Send", hash: 0xa7f7cdeb8a006d35) }
        static var inlineRequestLoading: String { Localization.translate(key: "Chat.InlineRequest.Loading", hash: 0xc5f91826959b9508) }
        static var mediaDragAgainToExport: String { Localization.translate(key: "Chat.Media.DragAgainToExport", hash: 0x4dd0e0585c4b02bd) }
        static var messageAdUrl: String { Localization.translate(key: "Chat.Message.Ad.Url", hash: 0xdeff1b24d277dd37) }
        static var messageContextQuoteLimitExceed: String { Localization.translate(key: "Chat.Message.Context.Quote.LimitExceed", hash: 0x7e54377773f3fe45) }
        static var messageGiveawayLearnMore: String { Localization.translate(key: "Chat.Message.Giveaway.LearnMore", hash: 0xc1ab4a6aaae5be5d) }
        static func messageGuestChatForUser(_ p1: String) -> String { Localization.translate(key: "Chat.Message.GuestChatForUser", hash: 0x47c198f8bd836523, [p1]) }
        static var messageMenuItemsSponsoredInfo: String { Localization.translate(key: "Chat.MessageMenuItems.SponsoredInfo", hash: 0x08e4be4f7e7a4c97) }
        static var messageSponsoredWhat: String { Localization.translate(key: "Chat.Message.Sponsored.What", hash: 0x2fd9a6764019a60d) }
        static var messageTodoCompletePremium: String { Localization.translate(key: "Chat.Message.Todo.CompletePremium", hash: 0x2b1db2cc9b3b878e) }
        static var messageTodoEditForwardedError: String { Localization.translate(key: "Chat.Message.Todo.EditForwardedError", hash: 0xae5d6e7e3524ac80) }
        static func messageTodoEditRestrictedError(_ p1: String) -> String { Localization.translate(key: "Chat.Message.Todo.EditRestrictedError", hash: 0x11b5967cb2ae3e97, [p1]) }
        static var messageTodoTitleGroup: String { Localization.translate(key: "Chat.Message.Todo.Title.Group", hash: 0xe329d3c7cdafc218) }
        static var messageTodoTitleSingle: String { Localization.translate(key: "Chat.Message.Todo.Title.Single", hash: 0x7cd78fea8173740b) }
        static func messageTodoTotal(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Message.Todo.Total", hash: 0xfe11f44b99b7031b, [p1, p2]) }
        static var messageVia: String { Localization.translate(key: "Chat.Message.Via", hash: 0x58b8b8b6f2c3fd5c) }
        static var openMessageNotExist: String { Localization.translate(key: "Chat.Open.MessageNotExist", hash: 0x7255546afa46b759) }
        static var pollSubmitVote: String { Localization.translate(key: "Chat.Poll.SubmitVote", hash: 0x948ac4781053948a) }
        static func pollTotalVotes1(_ p1: Int) -> String { Localization.translate(key: "Chat.Poll.TotalVotes1_other", pluralHashes: .init(zeroHolder: 0x83d06bd2d391b3ac, zero: 0x548c6899c5f6f8ff, one: 0xb8fdf71fe1f1735b, two: 0xa686a9826bbd5a16, few: 0x3da41b8df0c47972, many: 0x56e2df188c2f9de3, other: 0xe12fc76fa7187cf9), [p1]) }
        static var pollTotalVotesEmpty: String { Localization.translate(key: "Chat.Poll.TotalVotesEmpty", hash: 0xebb953e4eb652efe) }
        static var pollTotalVotesResultEmpty: String { Localization.translate(key: "Chat.Poll.TotalVotesResultEmpty", hash: 0xf643064dcb31b7a3) }
        static var quizTextType: String { Localization.translate(key: "Chat.Quiz.TextType", hash: 0xc053d8a4dd9f2e82) }
        static func quizTotalVotes(_ p1: Int) -> String { Localization.translate(key: "Chat.Quiz.TotalVotes_other", pluralHashes: .init(zeroHolder: 0x1da4a956bea0b5b7, zero: 0xf0121ae1c7cc257f, one: 0xaf03905d00a4d4e4, two: 0xe9ebf536d69d5533, few: 0xb6744416c800b485, many: 0xf04d533cf95523a9, other: 0xa2f4bb49eb31c138), [p1]) }
        static var quizTotalVotesEmpty: String { Localization.translate(key: "Chat.Quiz.TotalVotesEmpty", hash: 0x9942989c01db2368) }
        static var quizTotalVotesResultEmpty: String { Localization.translate(key: "Chat.Quiz.TotalVotesResultEmpty", hash: 0x1f7453c65848df33) }
        static var recordingCancel: String { Localization.translate(key: "Chat.Recording.Cancel", hash: 0xd0287b771733e51a) }
        static var richTextShowMore: String { Localization.translate(key: "Chat.RichText.ShowMore", hash: 0x50e1a5f1a9fced6f) }
        static func rowItemSharesCount(_ p1: Int) -> String { Localization.translate(key: "Chat.RowItem.SharesCount_other", pluralHashes: .init(zeroHolder: 0x58f9e36dc20680ef, zero: 0xef4df1f7da1ae2db, one: 0xa83834906b427d90, two: 0x58068f4471060315, few: 0x16a5086976c3d780, many: 0xfc93a90e0734fb7d, other: 0xf919370ff52bd0e6), [p1]) }
        static func rowItemViewsCount(_ p1: Int) -> String { Localization.translate(key: "Chat.RowItem.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x974522ddf031be55, zero: 0xa741b01aed9b327d, one: 0x786ade5d62a501bf, two: 0x1908cc24d876af5a, few: 0x32ef93ea8c79f1ce, many: 0x528e16ada050c3a2, other: 0x4f62024389804438), [p1]) }
        static var scheduledInlineButtonError: String { Localization.translate(key: "Chat.Scheduled.InlineButton.Error", hash: 0xda60c5b3152443e8) }
        static var sendReactionRestricted: String { Localization.translate(key: "Chat.SendReactionRestricted", hash: 0x648e771b47f76083) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var sensitiveContentConfirm: String { Localization.translate(key: "Chat.SensitiveContent.Confirm", hash: 0x1164ed2be26bc52f) }
        static var sensitiveContentConfirmOk: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Ok", hash: 0x1394715fc7b34a15) }
        static var sensitiveContentConfirmThird: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Third", hash: 0xe7fbe748f5ebf373) }
        static var serviceGiftView: String { Localization.translate(key: "Chat.Service.Gift.View", hash: 0x392ae5f189c7617e) }
        static var serviceItemWalletUnavailable: String { Localization.translate(key: "Chat.ServiceItem.WalletUnavailable", hash: 0x0e974b9caa2d6ff2) }
        static var serviceTodoCompletePremium: String { Localization.translate(key: "Chat.Service.Todo.Complete.Premium", hash: 0xc2a31badacb1feb6) }
        static var starsGiftButtonUnpack: String { Localization.translate(key: "Chat.StarsGift.Button.Unpack", hash: 0x8c4f5612a0918a0c) }
        static var tooltipHiddenForwardName: String { Localization.translate(key: "Chat.Tooltip.HiddenForwardName", hash: 0xb19ef4a47466b5a0) }
        static func unpinAllMessagesConfirmation(_ p1: Int) -> String { Localization.translate(key: "Chat.UnpinAllMessagesConfirmation_other", pluralHashes: .init(zeroHolder: 0x811ff4e1b0663f79, zero: 0xaa172c4f6173b1bc, one: 0xc118c84a4f3fa86a, two: 0x335f77b8afbcc0c3, few: 0x9174c548aa04ca3f, many: 0x1f8a1e9dbc308eb5, other: 0x2f2e15210e1b2026), [p1]) }
        static var unsupportedMessageInfo: String { Localization.translate(key: "Chat.Unsupported.MessageInfo", hash: 0xf4ca99e93f0b826e) }
        static var unsupportedMessageTitle: String { Localization.translate(key: "Chat.Unsupported.MessageTitle", hash: 0x0dbaef7392f4dbea) }
        static var unsupportedUpdate: String { Localization.translate(key: "Chat.Unsupported.Update", hash: 0x12b5c985e0d3a88f) }
        static func videoProccessingMessageTime(_ p1: String) -> String { Localization.translate(key: "Chat.VideoProccessing.MessageTime", hash: 0x84168f3ca7b6ca16, [p1]) }
        static var videoProccessingTooltip: String { Localization.translate(key: "Chat.VideoProccessing.Tooltip", hash: 0x692b69d6f67f4fe6) }
        static var viewContact: String { Localization.translate(key: "Chat.ViewContact", hash: 0x2635fdb26b513b55) }
        static var voiceTransribeError: String { Localization.translate(key: "Chat.Voice.Transribe.Error", hash: 0x8e9676d5a2f58301) }
        static func webpageMediaCount1(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.Webpage.MediaCount1", hash: 0x9376edfb9abe5dc5, [p1, p2]) }
        static var widgetInstall: String { Localization.translate(key: "Chat.Widget.Install", hash: 0x4a4025dbdd6542e8) }
    }

    enum chatExport {
        static var menuTitle: String { Localization.translate(key: "ChatExport.MenuTitle", hash: 0x58cf351eb677733e) }
    }

    enum chatHTML {
        static var rowItemNetworkWarning: String { Localization.translate(key: "ChatHTML.RowItem.NetworkWarning", hash: 0x9a11646750f4843a) }
    }

    enum chatList {
        static func contextPinErrorTopics(_ p1: Int) -> String { Localization.translate(key: "ChatList.Context.PinError.Topics_other", pluralHashes: .init(zeroHolder: 0x9ce3e3c9624fe9e7, zero: 0x3b6b6c697ecbf578, one: 0x056e8437cc46edb3, two: 0x645e9acd58453eb2, few: 0x8339854eac376077, many: 0x5c44b848fb87a799, other: 0xd90dec4b3448d6cc), [p1]) }
    }

    enum chatMessage {
        static var recommendedTitle: String { Localization.translate(key: "ChatMessage.Recommended.Title", hash: 0x2fd16253e9852d11) }
        static var sponsoredTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Title", hash: 0xbd9ba36a8e791013) }
    }

    enum chatPoll {
        static var addOption: String { Localization.translate(key: "ChatPoll.AddOption", hash: 0x2293215c61dd1a4c) }
        static var explanation: String { Localization.translate(key: "ChatPoll.Explanation", hash: 0x3b7ef8e861f09fda) }
        static var resultsAfterEnd: String { Localization.translate(key: "ChatPoll.ResultsAfterEnd", hash: 0x5d55092eb10dca59) }
        static func viewVotes(_ p1: Int) -> String { Localization.translate(key: "ChatPoll.ViewVotes_other", pluralHashes: .init(zeroHolder: 0xdf3d9a98936b50d6, zero: 0x40960dec6ea1136b, one: 0x4f2e3e93321d535a, two: 0xc0f4ee7cbec11866, few: 0xeea6500ef2d8eb0b, many: 0xc5c3e06820d99849, other: 0x33d539f5ceb8d4d9), [p1]) }
    }

    enum chatService {
        static var giftUsedForCrafting: String { Localization.translate(key: "ChatService.GiftUsedForCrafting", hash: 0x6ba4c91ca25ba72b) }
        static func uploadingWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.UploadingWallpaper", hash: 0x1ed2572b34f05eb2, [p1]) }
    }

    enum checkout {
        static var receiptTitle: String { Localization.translate(key: "Checkout.Receipt.Title", hash: 0xa43d665e1ce925b5) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
        static var alertCopyPrivate: String { Localization.translate(key: "Context.Alert.CopyPrivate", hash: 0x83cd8864bca44298) }
    }

    enum diceRoll {
        static func yourStake(_ p1: String) -> String { Localization.translate(key: "DiceRoll.YourStake", hash: 0x07857a3f3445941c, [p1]) }
    }

    enum emojiPack {
        static var moreEmoji: String { Localization.translate(key: "EmojiPack.MoreEmoji", hash: 0x46b3b4fe3099310e) }
    }

    enum factCheck {
        static func infoSecond(_ p1: String) -> String { Localization.translate(key: "FactCheck.Info.Second", hash: 0x88896d2f8799fb4a, [p1]) }
        static var title: String { Localization.translate(key: "FactCheck.Title", hash: 0xb7785bfbc2756ac1) }
        static var whatThis: String { Localization.translate(key: "FactCheck.WhatThis", hash: 0x451a381ba85aceec) }
    }

    enum groupCall {
        static var inviteNotAvailable: String { Localization.translate(key: "GroupCall.Invite.NotAvailable", hash: 0x780e0c295e6cd093) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var fileActionsOpenFile: String { Localization.translate(key: "Lockdown.FileActions.OpenFile", hash: 0x0cdfac6ddf8e882c) }
        static var fileActionsOpenRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.OpenRiskyFileTitle", hash: 0xa997dcf2fe7033b5) }
        static var fileActionsOpenRiskyMediaInfo: String { Localization.translate(key: "Lockdown.FileActions.OpenRiskyMediaInfo", hash: 0x5c128dcb1fcf2b2e) }
        static var stickerPlaceholderViewBlocked: String { Localization.translate(key: "Lockdown.StickerPlaceholderView.Blocked", hash: 0xf88d3bf489533cee) }
        static func stickerPlaceholderViewBlockedAccessibility(_ p1: String) -> String { Localization.translate(key: "Lockdown.StickerPlaceholderView.BlockedAccessibility", hash: 0xcf2abe8671b9e69c, [p1]) }
        static func stickerPlaceholderViewHiddenAccessibility(_ p1: String) -> String { Localization.translate(key: "Lockdown.StickerPlaceholderView.HiddenAccessibility", hash: 0xaaae5538dedb868d, [p1]) }
        static var stickerPlaceholderViewTapToShow: String { Localization.translate(key: "Lockdown.StickerPlaceholderView.TapToShow", hash: 0xb30af2707bab54f9) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum message {
        static var contextReport: String { Localization.translate(key: "Message.Context.Report", hash: 0xaefad28e49f6f37c) }
        static var invoiceLabel: String { Localization.translate(key: "Message.InvoiceLabel", hash: 0x82a9c062c5e0f598) }
        static var replyActionButtonShowReceipt: String { Localization.translate(key: "Message.ReplyActionButtonShowReceipt", hash: 0xe2d841914eec0240) }
    }

    enum messages {
        static var forwardHeader: String { Localization.translate(key: "Messages.ForwardHeader", hash: 0x667d4dfb24e21f10) }
        static var replyLoadingLoading: String { Localization.translate(key: "Messages.ReplyLoading.Loading", hash: 0xcb8b9f3ff575c5b4) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peer {
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum peerInfo {
        static var channelReported: String { Localization.translate(key: "PeerInfo.ChannelReported", hash: 0xc20cb85143e7eed1) }
    }

    enum plugins {
        static var pressEscToExit: String { Localization.translate(key: "Plugins.PressEscToExit", hash: 0xd6f643527424ddf5) }
    }

    enum privateChannel {
        static var peekCancel: String { Localization.translate(key: "PrivateChannel.Peek.Cancel", hash: 0x7555fd6efbeef30e) }
        static var peekHeader: String { Localization.translate(key: "PrivateChannel.Peek.Header", hash: 0x5ba7cb80ee1686c2) }
        static var peekOK: String { Localization.translate(key: "PrivateChannel.Peek.OK", hash: 0x9dafa85c54168be8) }
        static var peekText: String { Localization.translate(key: "PrivateChannel.Peek.Text", hash: 0x829324bc43d193ca) }
    }

    enum report {
        static var complicatedMessageTitle: String { Localization.translate(key: "Report.Complicated.Message.Title", hash: 0x409496f49eaf1882) }
        static func complicatedPeerTitle(_ p1: String) -> String { Localization.translate(key: "Report.Complicated.Peer.Title", hash: 0xb4e0882c79e7ea53, [p1]) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum stats {
        static func groupTopPosterMessages(_ p1: Int) -> String { Localization.translate(key: "Stats.GroupTopPosterMessages_other", pluralHashes: .init(zeroHolder: 0x7fa6430830a395a7, zero: 0xb0544bab195b4075, one: 0x7d6155119cb4adf4, two: 0x8994701bb66670a4, few: 0x2140708941a5a0db, many: 0x706f8e6631681a61, other: 0x8d5050d19ea15f60), [p1]) }
    }

    enum sticker {
        static var premiumClickInfo: String { Localization.translate(key: "Sticker.Premium.Click.Info", hash: 0xec0a6ef7bde26931) }
    }

    enum story {
        static var errorNotExist: String { Localization.translate(key: "Story.Error.NotExist", hash: 0x7db027312392f5b6) }
    }

    enum textView {
        static var transformSpoiler: String { Localization.translate(key: "TextView.Transform.Spoiler", hash: 0xab4fe9d5d8f6e3b5) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var chatContact: String { Localization.translate(key: "VoiceOver.Chat.Contact", hash: 0x38c6554f6bdf96a0) }
        static var chatMessage: String { Localization.translate(key: "VoiceOver.Chat.Message", hash: 0xd8f3d522fdb1224f) }
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonSelect: String { Localization.translate(key: "VoiceOver.Common.Select", hash: 0xcbf0d0cb93fe14de) }
        static var commonStories: String { Localization.translate(key: "VoiceOver.Common.Stories", hash: 0xa65a1dc21dbeab92) }
        static var messageContextOpenMessageMenu: String { Localization.translate(key: "VoiceOver.MessageContextOpenMessageMenu", hash: 0xc62bd8c0e57dba35) }
        static var messageContextReply: String { Localization.translate(key: "VoiceOver.MessageContextReply", hash: 0xf5ade79e63ec4084) }
    }
}
