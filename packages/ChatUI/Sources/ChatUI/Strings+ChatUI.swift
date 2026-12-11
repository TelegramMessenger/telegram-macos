import Foundation
import Localization

enum L {
    enum addContact {
        static var addNotesPlaceholder: String { Localization.translate(key: "AddContact.AddNotesPlaceholder", hash: 0x061cd8a836016af8) }
    }

    enum aiAssistant {
        static var chatContentsQueuedMessage: String { Localization.translate(key: "AIAssistant.ChatContents.QueuedMessage", hash: 0x04429720088c2d10) }
    }

    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var confirmStop: String { Localization.translate(key: "Alert.Confirm.Stop", hash: 0x44c867a12ec85c5a) }
        static var discard: String { Localization.translate(key: "Alert.Discard", hash: 0x63936fe1ce2f8a8c) }
        static var forwardError: String { Localization.translate(key: "Alert.Forward.Error", hash: 0xa054306bac5a8747) }
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
        static var sendErrorDelete: String { Localization.translate(key: "Alert.SendError.Delete", hash: 0xda65907b57e6db8d) }
        static var sendErrorHeader: String { Localization.translate(key: "Alert.SendError.Header", hash: 0x3b79d0ddf85c9057) }
        static var sendErrorResend: String { Localization.translate(key: "Alert.SendError.Resend", hash: 0xbd9d708761c39720) }
        static var sendErrorText: String { Localization.translate(key: "Alert.SendError.Text", hash: 0x53d100a150778a78) }
        static var view: String { Localization.translate(key: "Alert.View", hash: 0xe773290e296b5270) }
    }

    enum app {
        static var tooltipVideoRecord: String { Localization.translate(key: "App.Tooltip.VideoRecord", hash: 0xbca1908f4ae9e0ab) }
        static var tooltipVoiceRecord: String { Localization.translate(key: "App.Tooltip.VoiceRecord", hash: 0xb4182ace6f05f16f) }
    }

    enum appearance {
        static var settingsShowMore: String { Localization.translate(key: "Appearance.Settings.ShowMore", hash: 0xf7071a3531c5ab0a) }
    }

    enum audioController {
        static var videoMessage: String { Localization.translate(key: "AudioController.videoMessage", hash: 0x511a47f20202baf7) }
        static var voiceMessage: String { Localization.translate(key: "AudioController.voiceMessage", hash: 0xa84636425ab9b311) }
    }

    enum audioRecord {
        static var helpFixed: String { Localization.translate(key: "AudioRecord.Help.Fixed", hash: 0x16790d15b0327544) }
        static var helpPlain: String { Localization.translate(key: "AudioRecord.Help.Plain", hash: 0xfa8c803a2b3050da) }
    }

    enum authSessions {
        static func messageApp(_ p1: String) -> String { Localization.translate(key: "AuthSessions.MessageApp", hash: 0x51a60cb73bb060c9, [p1]) }
    }

    enum autoremoveMessages {
        static var never: String { Localization.translate(key: "AutoremoveMessages.Never", hash: 0x95f1b4265e24ed96) }
        static var titleDeleteOnly: String { Localization.translate(key: "AutoremoveMessages.Title.DeleteOnly", hash: 0xe9fd50f026cd7af7) }
    }

    enum blockContact {
        static func optionsAction(_ p1: String) -> String { Localization.translate(key: "BlockContact.Options.Action", hash: 0xfe08721244fe78a6, [p1]) }
        static var optionsDeleteChat: String { Localization.translate(key: "BlockContact.Options.DeleteChat", hash: 0x8c8d8b337a6daf40) }
        static var optionsReport: String { Localization.translate(key: "BlockContact.Options.Report", hash: 0x300d2172d1e7e808) }
        static var optionsTitle: String { Localization.translate(key: "BlockContact.Options.Title", hash: 0xd12b3e09c8517aa2) }
        static func title(_ p1: String) -> String { Localization.translate(key: "BlockContact.Title", hash: 0x6b7eb6553075423d, [p1]) }
    }

    enum boostGroup {
        static var chatInputAction: String { Localization.translate(key: "BoostGroup.ChatInput.Action", hash: 0x676b5dd6a1873d06) }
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

    enum business {
        static func quickReplyMore1(_ p1: Int) -> String { Localization.translate(key: "Business.QuickReply.More1_other", pluralHashes: .init(zeroHolder: 0xe55f3fa576c55240, zero: 0xe4c8e179055b60dd, one: 0xa4479acba31a821a, two: 0x9e9f6af839b3e0db, few: 0xd17571134f758405, many: 0xcd6c53c3d5f3cccb, other: 0x2914b7f2b0fe62c7), [p1]) }
    }

    enum channel {
        static func adminTransferOwnershipConfirmChannelText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Channel.Text", hash: 0x63e1ee15c8dab914, [p1, p2]) }
        static var adminTransferOwnershipConfirmChannelTitle: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Channel.Title", hash: 0x7b7cb3e9430fa51f) }
        static func adminTransferOwnershipConfirmGroupText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Group.Text", hash: 0x1f0ae3040e0abfd6, [p1, p2]) }
        static var adminTransferOwnershipConfirmGroupTitle: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.Group.Title", hash: 0x68ebad8bb4be1a0d) }
        static var adminTransferOwnershipConfirmOK: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Confirm.OK", hash: 0x367fa2b755421e1a) }
        static var adminTransferOwnershipPasswordDesc: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Password.Desc", hash: 0xf5226eba6bdbea37) }
        static var adminTransferOwnershipPasswordTitle: String { Localization.translate(key: "Channel.Admin.TransferOwnership.Password.Title", hash: 0x9a17dc34fcee17ca) }
        static func commentsCount(_ p1: Int) -> String { Localization.translate(key: "Channel.Comments.Count_other", pluralHashes: .init(zeroHolder: 0xabffe3e749502c99, zero: 0x6e3350f17efaa7fb, one: 0x64033932e9c4d62d, two: 0x8e51baac5a9fc837, few: 0x854567348a87c521, many: 0x03e99b33f3f05878, other: 0x20822e2db5b41dc7), [p1]) }
        static var commentsLeaveComment: String { Localization.translate(key: "Channel.Comments.LeaveComment", hash: 0x4b07e20dc3af0e3d) }
        static var eventLogOriginalMessage: String { Localization.translate(key: "Channel.EventLog.OriginalMessage", hash: 0xe6dd59525e63a7cd) }
        static var memberEditTag: String { Localization.translate(key: "Channel.Member.EditTag", hash: 0xca7ba0331d563ee4) }
        static var memberPromote: String { Localization.translate(key: "Channel.Member.Promote", hash: 0x394e37681b077b66) }
        static var memberRestrict: String { Localization.translate(key: "Channel.Member.Restrict", hash: 0x3a1dfd04d0493312) }
        static var persmissionDeniedSendMessagesDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.DefaultRestrictedText", hash: 0xd951f065210d0b8e) }
        static var persmissionMessageBlock: String { Localization.translate(key: "Channel.Persmission.MessageBlock", hash: 0x642d9d1b4c9ff27c) }
        static var transferOwnerErrorAdminsTooMuch: String { Localization.translate(key: "Channel.TransferOwner.ErrorAdminsTooMuch", hash: 0xa482b89b76b7617a) }
        static var transferOwnerErrorEnable2FA: String { Localization.translate(key: "Channel.TransferOwner.Error.Enable2FA", hash: 0xd440bde38c2116e3) }
        static var transferOwnerErrorPrivacyRestricted: String { Localization.translate(key: "Channel.TransferOwner.ErrorPrivacyRestricted", hash: 0x62025cb57fb60093) }
        static var transferOwnerErrorPublicChannelsTooMuch: String { Localization.translate(key: "Channel.TransferOwner.ErrorPublicChannelsTooMuch", hash: 0xb4d5df2798185e16) }
        static var transferOwnerErrorText: String { Localization.translate(key: "Channel.TransferOwner.Error.Text", hash: 0xf438b17042280383) }
        static var transferOwnerErrorTitle: String { Localization.translate(key: "Channel.TransferOwner.Error.Title", hash: 0x057fab3476d27c90) }
    }

    enum channelStats {
        static func sharesCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.SharesCount_other", pluralHashes: .init(zeroHolder: 0x01d8f54a9b7fa583, zero: 0x2c9c8627f90a2d0d, one: 0xd0b6c0bde16082f6, two: 0x578f31824ba56ad0, few: 0xf3a4910d3411bf09, many: 0xb39c038552ec553c, other: 0xc3dc43b9904ee12b), [p1]) }
        static func viewsCount(_ p1: Int) -> String { Localization.translate(key: "ChannelStats.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x23e48bbcfedde4e8, zero: 0x326e561924315600, one: 0xd757e10e858ab9f0, two: 0x8e77ffd706aeab2b, few: 0x47900680a637fe23, many: 0xc7f7ef8505693747, other: 0x479cf2acaaa7ad62), [p1]) }
    }

    enum chat {
        static func accessoryForward(_ p1: Int) -> String { Localization.translate(key: "Chat.Accessory.Forward_other", pluralHashes: .init(zeroHolder: 0xae72caf11bb7dce3, zero: 0xff08e5bf49ab01f5, one: 0xb154643cf712a608, two: 0xb482e42471d7b244, few: 0x9a796b2649f85a9f, many: 0xfe32f9570a9e2a22, other: 0x4d547aeb8d6d05c7), [p1]) }
        static var accessoryForwardFrom: String { Localization.translate(key: "Chat.Accessory.Forward.From", hash: 0xf42dc7ac3dd21236) }
        static var accessoryForwardYou: String { Localization.translate(key: "Chat.Accessory.Forward.You", hash: 0x44c53dd02322d03b) }
        static func accessoryHidden(_ p1: Int) -> String { Localization.translate(key: "Chat.Accessory.Hidden_other", pluralHashes: .init(zeroHolder: 0x1e29028aef5dbcaf, zero: 0x19baff56136dee01, one: 0x1c7c9e570ea788d6, two: 0xb0040092dfc5b300, few: 0xb4fa3cb7ee49425f, many: 0x50b7f362701d59ce, other: 0x912c6d49e77f4d2b), [p1]) }
        static var actionChipsViewNewShortcut: String { Localization.translate(key: "Chat.ActionChipsView.NewShortcut", hash: 0x4d7961731024edba) }
        static var actionViewTheme: String { Localization.translate(key: "Chat.Action.ViewTheme", hash: 0x5a08aba659e10ab2) }
        static func activityRowItemAfterDuration(_ p1: String) -> String { Localization.translate(key: "Chat.ActivityRowItem.AfterDuration", hash: 0xb3ae4c4a20b26ae8, [p1]) }
        static func activityRowItemAfterElapsed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ActivityRowItem.AfterElapsed", hash: 0x38945fea5fef5aeb, [p1, p2]) }
        static var activityRowItemDetails: String { Localization.translate(key: "Chat.ActivityRowItem.Details", hash: 0xc1fc2715afd4d3e3) }
        static func activityRowItemEarlierSteps(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.EarlierSteps_other", pluralHashes: .init(zeroHolder: 0x8e184999c83f39e7, zero: 0x0ae981c92d0ad784, one: 0x03ebc521cff3a717, two: 0xd5887159ef835a0f, few: 0x2af640548ab83a41, many: 0xc25aa2a5fe82a897, other: 0x796232534046e315), [p1]) }
        static var activityRowItemHideDetails: String { Localization.translate(key: "Chat.ActivityRowItem.HideDetails", hash: 0xad549ce36aaad820) }
        static var activityRowItemHideEarlierMessages: String { Localization.translate(key: "Chat.ActivityRowItem.HideEarlierMessages", hash: 0x73e12a172965a18b) }
        static var activityRowItemHideSteps: String { Localization.translate(key: "Chat.ActivityRowItem.HideSteps", hash: 0x3f8416e987c43edf) }
        static var activityRowItemHideSummary: String { Localization.translate(key: "Chat.ActivityRowItem.HideSummary", hash: 0xdd0e6c9379811b93) }
        static var activityRowItemInput: String { Localization.translate(key: "Chat.ActivityRowItem.Input", hash: 0xcfeab676a36ab9ff) }
        static func activityRowItemMessageCount(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.MessageCount_other", pluralHashes: .init(zeroHolder: 0x0395bee0ac7f246b, zero: 0x413d695055b711ba, one: 0xaae9dbf9fc135603, two: 0x0d9b8309f93c5118, few: 0x140d2294b52af010, many: 0x36f2b1fdf85f361c, other: 0xe2749e6c9876079c), [p1]) }
        static func activityRowItemMinuteCount(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.MinuteCount_other", pluralHashes: .init(zeroHolder: 0x62b1ca81c35d9516, zero: 0x226e4cccb789b66d, one: 0x869a1ed83eb84eea, two: 0xa27de13b2219da22, few: 0xa4a52df296c9463e, many: 0x1bbc7f1c99b350ff, other: 0xec147f3d8428c1a2), [p1]) }
        static var activityRowItemNothingChanged: String { Localization.translate(key: "Chat.ActivityRowItem.NothingChanged", hash: 0x4c6a0bb4fbaa69f2) }
        static var activityRowItemOutput: String { Localization.translate(key: "Chat.ActivityRowItem.Output", hash: 0x75c09904f7d674a0) }
        static var activityRowItemRetry: String { Localization.translate(key: "Chat.ActivityRowItem.Retry", hash: 0x51d671e05a569a2f) }
        static func activityRowItemSecondCount(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.SecondCount_other", pluralHashes: .init(zeroHolder: 0x90de97cdf85abb6a, zero: 0x34c0c598ee3538c5, one: 0x2bf17d1ba443f80c, two: 0x458ea23892cc4034, few: 0xc3c37a82a0cb09e8, many: 0xff45ec41621cae85, other: 0x2d2d6e3286550a7b), [p1]) }
        static func activityRowItemShowEarlierMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.ShowEarlierMessages_other", pluralHashes: .init(zeroHolder: 0xfb4255f921375809, zero: 0x33928b70602a01c8, one: 0x13fbcf23a789c751, two: 0x665241f31b1d76cd, few: 0x1c1c4e3bab1680bf, many: 0xa8780e9cbfe2c02f, other: 0x4e4dcf6dcc2b4f01), [p1]) }
        static var activityRowItemShowSteps: String { Localization.translate(key: "Chat.ActivityRowItem.ShowSteps", hash: 0xb83ad671f964b43d) }
        static var activityRowItemShowSummary: String { Localization.translate(key: "Chat.ActivityRowItem.ShowSummary", hash: 0xc022415662db3537) }
        static var activityRowItemShowWhatThisStepDid: String { Localization.translate(key: "Chat.ActivityRowItem.ShowWhatThisStepDid", hash: 0xf19d6fba5ef8015c) }
        static func activityRowItemStepCount(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.StepCount_other", pluralHashes: .init(zeroHolder: 0xd05ace89cbb7eb2e, zero: 0x4b57cdb2d3f9442e, one: 0x11b901596710eedd, two: 0x0f1224cadb28b708, few: 0xc4a4b3185ef8fc19, many: 0xd0fe8ea4011adfc1, other: 0x975166107e2b1f8d), [p1]) }
        static func activityRowItemStepSuffix(_ p1: Int) -> String { Localization.translate(key: "Chat.ActivityRowItem.StepSuffix_other", pluralHashes: .init(zeroHolder: 0x68b11f096283dc30, zero: 0x3e68f780594ca367, one: 0x4d3f26e2028fbed2, two: 0x2014f39ef4d7375c, few: 0x8add90eb1e69ad2b, many: 0x49d7902853d53bb2, other: 0x4a31839c73376aaa), [p1]) }
        static var activityRowItemStop: String { Localization.translate(key: "Chat.ActivityRowItem.Stop", hash: 0x6c10bc76dbf04261) }
        static func activityRowItemSummarized(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ActivityRowItem.Summarized", hash: 0xd6661423a9cbe36e, [p1, p2]) }
        static func activityRowItemSummarizing(_ p1: String) -> String { Localization.translate(key: "Chat.ActivityRowItem.Summarizing", hash: 0xd7dfae833051ff49, [p1]) }
        static var activityRowItemSummarizingEarlierMessages: String { Localization.translate(key: "Chat.ActivityRowItem.SummarizingEarlierMessages", hash: 0x60484b49fa3621c4) }
        static var activityRowItemTapToHideSummary: String { Localization.translate(key: "Chat.ActivityRowItem.TapToHideSummary", hash: 0x11221df0584361cc) }
        static var activityRowItemTapToReadSummary: String { Localization.translate(key: "Chat.ActivityRowItem.TapToReadSummary", hash: 0x98c2f7bd5b0ef024) }
        static func activityRowItemTookDuration(_ p1: String) -> String { Localization.translate(key: "Chat.ActivityRowItem.TookDuration", hash: 0x245fefee8d18f4a0, [p1]) }
        static func activityRowItemTookElapsed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ActivityRowItem.TookElapsed", hash: 0x4eb4d50480b1232e, [p1, p2]) }
        static var activityRowItemWorking: String { Localization.translate(key: "Chat.ActivityRowItem.Working", hash: 0x3932789a45290de1) }
        static var adWhatThis: String { Localization.translate(key: "Chat.Ad.WhatThis", hash: 0x3b819da3cce414de) }
        static var alertForwardActionAnother: String { Localization.translate(key: "Chat.Alert.Forward.Action.Another", hash: 0x8639b8fc2a1b907e) }
        static func alertForwardActionHide1(_ p1: Int) -> String { Localization.translate(key: "Chat.Alert.Forward.Action.Hide1_other", pluralHashes: .init(zeroHolder: 0x42b0b2f524639115, zero: 0xa05169cd77681dbf, one: 0xf739c9cee66ba0f0, two: 0x02f5719f867bcf73, few: 0x181b2a3e6bb415c6, many: 0xaaa4de86645fdb4e, other: 0x4454f93c76ae953e), [p1]) }
        static func alertForwardActionHideCaption(_ p1: Int) -> String { Localization.translate(key: "Chat.Alert.Forward.Action.HideCaption_other", pluralHashes: .init(zeroHolder: 0xc76c2760bd993160, zero: 0xca6e9475a31edbac, one: 0x440b4b9885e8ac7c, two: 0xd2cdbff4443c704a, few: 0x355aa2c0058e7c6b, many: 0x26097bbb9db6f95b, other: 0xec1580e05463607f), [p1]) }
        static func alertForwardActionShow1(_ p1: Int) -> String { Localization.translate(key: "Chat.Alert.Forward.Action.Show1_other", pluralHashes: .init(zeroHolder: 0x69674b27e72c1520, zero: 0x1b70e2d23a6077fb, one: 0x5640f605e0c5e0dc, two: 0xbb20e7b2e9b5e782, few: 0x6519a7dc7a5adef6, many: 0x1a786b0623a529c9, other: 0x3c6b1c30dc0faa18), [p1]) }
        static func alertForwardActionShowCaption(_ p1: Int) -> String { Localization.translate(key: "Chat.Alert.Forward.Action.ShowCaption_other", pluralHashes: .init(zeroHolder: 0x2df4ed7fe5233467, zero: 0x85b78d6fd9290340, one: 0x5c6c7652ff3562ba, two: 0x889fd554bd4798c9, few: 0x44774e28e10143a6, many: 0x150621953a60c193, other: 0xf33f079af0f89498), [p1]) }
        static var alertUnsaved: String { Localization.translate(key: "Chat.Alert.Unsaved", hash: 0xc8541f315d39b48c) }
        static var alertUnsavedReset: String { Localization.translate(key: "Chat.Alert.Unsaved.Reset", hash: 0x951f952931dd045d) }
        static var applyProxy: String { Localization.translate(key: "Chat.ApplyProxy", hash: 0xe31c9450e3826f82) }
        static func autoremoveTimerSetUserGlobal(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.AutoremoveTimerSetUserGlobal", hash: 0xfbf60ac17b0f4263, [p1, p2]) }
        static func autoremoveTimerSetUserGlobalYou(_ p1: String) -> String { Localization.translate(key: "Chat.AutoremoveTimerSetUserGlobalYou", hash: 0x791d58c1a61589d4, [p1]) }
        static var botAdAd: String { Localization.translate(key: "Chat.BotAd.Ad", hash: 0xe6c468850a9e7c34) }
        static var botManagerContextManage: String { Localization.translate(key: "Chat.BotManager.Context.Manage", hash: 0x0a05543a7d1ceffa) }
        static var botManagerContextRevoke: String { Localization.translate(key: "Chat.BotManager.Context.Revoke", hash: 0xd66e3aff92e044ab) }
        static var botManagerFullAccess: String { Localization.translate(key: "Chat.BotManager.FullAccess", hash: 0x8bc48e48f4d33178) }
        static var botManagerPaused: String { Localization.translate(key: "Chat.BotManager.Paused", hash: 0x9e230abfe7a6cd88) }
        static var botManagerReadOnly: String { Localization.translate(key: "Chat.BotManager.ReadOnly", hash: 0x42561d6f10ee42fe) }
        static var botManagerStart: String { Localization.translate(key: "Chat.BotManager.Start", hash: 0x35a804580d9a3c0c) }
        static var botManagerStop: String { Localization.translate(key: "Chat.BotManager.Stop", hash: 0xf3eec29b2ba9c433) }
        static func bubblesForwardedFromNew(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedFrom_New", hash: 0xb8b20d6be605a996, [p1]) }
        static func bubblesForwardedFromWithPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedFrom_WithPhoto", hash: 0x861e3653baaf3d71, [p1]) }
        static func bubblesForwardedStory(_ p1: String) -> String { Localization.translate(key: "Chat.Bubbles.ForwardedStory", hash: 0x5787effd0a4826c6, [p1]) }
        static var callIncoming: String { Localization.translate(key: "Chat.Call.Incoming", hash: 0xd5dfb5fafe6deb8a) }
        static var callOutgoing: String { Localization.translate(key: "Chat.Call.Outgoing", hash: 0xea8ff9e9c7fed354) }
        static var channelBadge: String { Localization.translate(key: "Chat.ChannelBadge", hash: 0x2005c15c2d90dce8) }
        static var channelUnaccessible: String { Localization.translate(key: "Chat.Channel.Unaccessible", hash: 0x6b89b4132903c70f) }
        static var chatThemeApplyTheme: String { Localization.translate(key: "Chat.ChatTheme.ApplyTheme", hash: 0xabd9e05d49be9fad) }
        static var chatThemeNoTheme: String { Localization.translate(key: "Chat.ChatTheme.NoTheme", hash: 0x86f4cd931bc023b8) }
        static var chatThemeResetToDefault: String { Localization.translate(key: "Chat.ChatTheme.ResetToDefault", hash: 0xd8627a773c0e92c5) }
        static var chatThemeSelectBackground: String { Localization.translate(key: "Chat.ChatTheme.SelectBackground", hash: 0x43b78f22ac7a2358) }
        static var commentsHeaderEmpty: String { Localization.translate(key: "Chat.CommentsHeader.Empty", hash: 0xc20025fce181a38d) }
        static var commentsHeaderFull: String { Localization.translate(key: "Chat.CommentsHeader.Full", hash: 0xd13dc0faf76f716b) }
        static var commentsKicked: String { Localization.translate(key: "Chat.Comments.Kicked", hash: 0xe852993b0307511e) }
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
        static func confirmDeleteForEveryone(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteForEveryone_other", pluralHashes: .init(zeroHolder: 0xa8e47343f27cc811, zero: 0x7d1a3e07ce4553e0, one: 0x4b698cc537827604, two: 0x75dd9a832ec2e2ae, few: 0xea3298222d5774f9, many: 0xc348b45ef6e8d381, other: 0x28846a02e84740b7), [p1]) }
        static func confirmDeleteMessages1(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteMessages1_other", pluralHashes: .init(zeroHolder: 0x011951d0daf1b122, zero: 0x6a1c448527568b4c, one: 0xc3c4787ea9e246c1, two: 0x090cad0794ea4001, few: 0x0affa1b0f0413d29, many: 0x24a6237651fa9a45, other: 0xab52720fc3cbc063), [p1]) }
        static var confirmDeleteMessagesForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteMessagesForEveryone", hash: 0x5ea76f7ad6fc0a8a) }
        static func confirmPinFor(_ p1: String) -> String { Localization.translate(key: "Chat.Confirm.PinFor", hash: 0x67c4568826ccc90f, [p1]) }
        static var confirmPinOld: String { Localization.translate(key: "Chat.Confirm.PinOld", hash: 0x8e6a68c0831f9d78) }
        static var confirmReportSpam: String { Localization.translate(key: "Chat.Confirm.ReportSpam", hash: 0xc5136a62f4caf52d) }
        static var confirmReportSpamChannel: String { Localization.translate(key: "Chat.Confirm.ReportSpam.Channel", hash: 0xab50ee5efd5e7575) }
        static var confirmReportSpamGroup: String { Localization.translate(key: "Chat.Confirm.ReportSpam.Group", hash: 0xe2536e260c2b2da3) }
        static var confirmReportSpamHeader: String { Localization.translate(key: "Chat.Confirm.ReportSpam.Header", hash: 0x3899544aca96051d) }
        static var confirmReportSpamUser: String { Localization.translate(key: "Chat.Confirm.ReportSpamUser", hash: 0xe1c10e89fed2cb6c) }
        static var confirmUnpin: String { Localization.translate(key: "Chat.Confirm.Unpin", hash: 0xba0f7e913e4f14b6) }
        static var confirmUnpinHeader: String { Localization.translate(key: "Chat.Confirm.Unpin.Header", hash: 0xf5634bbebf2f1287) }
        static var confirmUnpinOK: String { Localization.translate(key: "Chat.Confirm.Unpin.OK", hash: 0x8bb9d81012309045) }
        static var connectingStatusConnecting: String { Localization.translate(key: "Chat.ConnectingStatus.connecting", hash: 0x5824632c2cf7ad54) }
        static var connectingStatusConnectingToProxy: String { Localization.translate(key: "Chat.ConnectingStatus.connectingToProxy", hash: 0xce94c88ce731b7c0) }
        static var connectingStatusUpdating: String { Localization.translate(key: "Chat.ConnectingStatus.updating", hash: 0x6885e5c5d5bcc485) }
        static var connectingStatusWaitingNetwork: String { Localization.translate(key: "Chat.ConnectingStatus.waitingNetwork", hash: 0xd75a77e27e74619f) }
        static var contactSendMessage: String { Localization.translate(key: "Chat.Contact.SendMessage", hash: 0x71646e3d2c620af9) }
        static var contextAddFavoriteSticker: String { Localization.translate(key: "Chat.Context.AddFavoriteSticker", hash: 0x14d7e70db95d6440) }
        static var contextArchive: String { Localization.translate(key: "Chat.Context.Archive", hash: 0xd9f25863710ffc65) }
        static var contextAutoDelete: String { Localization.translate(key: "Chat.Context.AutoDelete", hash: 0xee47e2379d6e8e03) }
        static var contextBlockGroup: String { Localization.translate(key: "Chat.Context.BlockGroup", hash: 0xb77c1c2ce48366ae) }
        static var contextBlockGroupCancel: String { Localization.translate(key: "Chat.Context.BlockGroup.Cancel", hash: 0x5a4ce372f8cd6081) }
        static var contextBlockGroupHeader: String { Localization.translate(key: "Chat.Context.BlockGroup.Header", hash: 0x02a90b935a1f40d4) }
        static func contextBlockGroupInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.BlockGroup.Info", hash: 0xa89d1b4f130d17ba, [p1]) }
        static var contextBlockGroupOK: String { Localization.translate(key: "Chat.Context.BlockGroup.OK", hash: 0xf615c0b67a309335) }
        static var contextBlockGroupThird: String { Localization.translate(key: "Chat.Context.BlockGroup.Third", hash: 0xd8ca3ea4fb10ec1f) }
        static var contextBlockUser: String { Localization.translate(key: "Chat.Context.BlockUser", hash: 0x67525764950ff89a) }
        static var contextBlockUserCancel: String { Localization.translate(key: "Chat.Context.BlockUser.Cancel", hash: 0xab0f3ca02ccc351f) }
        static var contextBlockUserHeader: String { Localization.translate(key: "Chat.Context.BlockUser.Header", hash: 0xac2cc4516a6956d6) }
        static func contextBlockUserInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.BlockUser.Info", hash: 0x6c3dd26a62ae39a5, [p1]) }
        static var contextBlockUserOK: String { Localization.translate(key: "Chat.Context.BlockUser.OK", hash: 0xa2469bc66e61c726) }
        static var contextBlockUserThird: String { Localization.translate(key: "Chat.Context.BlockUser.Third", hash: 0x341f0e24b7a03bad) }
        static var contextBusinessLinkEditName: String { Localization.translate(key: "Chat.Context.BusinessLink.EditName", hash: 0x77463921eb5f05e6) }
        static var contextCancelEditing: String { Localization.translate(key: "Chat.Context.CancelEditing", hash: 0xaf93318b0ec69a5c) }
        static var contextClearHistory: String { Localization.translate(key: "Chat.Context.ClearHistory", hash: 0xf1f0f1ac3ce3a0fa) }
        static var contextClearScheduled: String { Localization.translate(key: "Chat.Context.ClearScheduled", hash: 0xf135e473449f7182) }
        static var contextClearScheduledConfirmHeader: String { Localization.translate(key: "Chat.Context.ClearScheduled.Confirm.Header", hash: 0xb5860f725f0fbfbb) }
        static var contextClearScheduledConfirmInfo: String { Localization.translate(key: "Chat.Context.ClearScheduled.Confirm.Info", hash: 0xff082571b84815ec) }
        static var contextClearScheduledConfirmOK: String { Localization.translate(key: "Chat.Context.ClearScheduled.Confirm.OK", hash: 0x3ac507eabea0c20e) }
        static var contextCopyMedia: String { Localization.translate(key: "Chat.Context.CopyMedia", hash: 0x22ed75de00e9da3b) }
        static var contextCopyText: String { Localization.translate(key: "Chat.Context.CopyText", hash: 0x22eb243ba73cda50) }
        static var contextCopyWidgetCode: String { Localization.translate(key: "Chat.Context.CopyWidgetCode", hash: 0xf3456268bef8cefc) }
        static var contextCreateGroup: String { Localization.translate(key: "Chat.Context.CreateGroup", hash: 0x3492d0994633e935) }
        static var contextDeleteSaved: String { Localization.translate(key: "Chat.Context.DeleteSaved", hash: 0xda5d534cda36ae9e) }
        static var contextDeleteTopic: String { Localization.translate(key: "Chat.Context.DeleteTopic", hash: 0xd4ce48be3c398d77) }
        static var contextDisableNotifications: String { Localization.translate(key: "Chat.Context.DisableNotifications", hash: 0xe7f21b5d914e07ae) }
        static var contextEdit1: String { Localization.translate(key: "Chat.Context.Edit1", hash: 0xc17017102527d99a) }
        static func contextEditedAt(_ p1: String) -> String { Localization.translate(key: "Chat.Context.EditedAt", hash: 0xbe68cb4bdd294374, [p1]) }
        static var contextEnableNotifications: String { Localization.translate(key: "Chat.Context.EnableNotifications", hash: 0x3581c8253bea8dc1) }
        static func contextFavoriteGifsLimitInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Info", hash: 0x038dce3abaeb7ad8, [p1]) }
        static var contextFavoriteGifsLimitTitle: String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Title", hash: 0x0a8487e6086efd15) }
        static func contextFavoriteStickersLimitInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.FavoriteStickers.Limit.Info", hash: 0xea46a87a77cfd534, [p1]) }
        static var contextFavoriteStickersLimitTitle: String { Localization.translate(key: "Chat.Context.FavoriteStickers.Limit.Title", hash: 0x9b1682a2529daadb) }
        static var contextFolders: String { Localization.translate(key: "Chat.Context.Folders", hash: 0xb6685c99a7cf5c37) }
        static var contextForwardMore: String { Localization.translate(key: "Chat.Context.Forward.More", hash: 0x64d3e3b9ad69da76) }
        static var contextGifAdded: String { Localization.translate(key: "Chat.Context.Gif.Added", hash: 0x881d7b951bd25f78) }
        static var contextGifRemoved: String { Localization.translate(key: "Chat.Context.Gif.Removed", hash: 0xcb127973470856ba) }
        static var contextHideAd: String { Localization.translate(key: "Chat.Context.HideAd", hash: 0x1a7672151dd34c36) }
        static var contextInfo: String { Localization.translate(key: "Chat.Context.Info", hash: 0x52f3a72d6060a96d) }
        static var contextInstallWidget: String { Localization.translate(key: "Chat.Context.InstallWidget", hash: 0xbc82c02b2c27f71f) }
        static var contextMenuAddTask: String { Localization.translate(key: "Chat.ContextMenu.AddTask", hash: 0xb9966ff0c0845bb2) }
        static func contextMenuAutoDelete(_ p1: String) -> String { Localization.translate(key: "Chat.ContextMenu.AutoDelete", hash: 0xe195213a396c3205, [p1]) }
        static func contextMessageContainsEmoji(_ p1: Int) -> String { Localization.translate(key: "Chat.Context.Message.ContainsEmoji_other", pluralHashes: .init(zeroHolder: 0xdda4faf36f721bc4, zero: 0x4a5f03a06df57ac7, one: 0x3ecce5c5c98ed434, two: 0x8930177bc7d99c76, few: 0xa1edd7fc9a8b7818, many: 0x7dcc0cf7ca2358e9, other: 0x0fefe974ab818656), [p1]) }
        static var contextMessageEffectAdd: String { Localization.translate(key: "Chat.Context.MessageEffect.Add", hash: 0x983d30a98fb5f1b9) }
        static var contextPeerMention: String { Localization.translate(key: "Chat.Context.Peer.Mention", hash: 0x61f1d7d72bdf5997) }
        static var contextPeerOpenInfo: String { Localization.translate(key: "Chat.Context.Peer.OpenInfo", hash: 0x79ed272cbd95c5c0) }
        static var contextPeerOpenStory: String { Localization.translate(key: "Chat.Context.Peer.OpenStory", hash: 0xe573dd2f74ea8b94) }
        static var contextPeerSendMessage: String { Localization.translate(key: "Chat.Context.Peer.SendMessage", hash: 0x44ba6cc2b798c555) }
        static var contextPhoneNotTelegram: String { Localization.translate(key: "Chat.Context.Phone.NotTelegram", hash: 0x93da1457503f35c1) }
        static var contextPinnedHide: String { Localization.translate(key: "Chat.Context.Pinned.Hide", hash: 0xc10b0f3fe5979351) }
        static func contextReacted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Context.Reacted", hash: 0x6b88d57a2ea6f868, [p1, p2]) }
        static func contextReactedFast(_ p1: Int) -> String { Localization.translate(key: "Chat.Context.ReactedFast_other", pluralHashes: .init(zeroHolder: 0x32fa9bfbf8d2bbbf, zero: 0x568996c6fe9d8f15, one: 0x7a89d01168b122ec, two: 0xf25cd37ada82e81e, few: 0x2349a01de28fc9f0, many: 0x92aedfe27344c818, other: 0x4172f5dcb83e6892), [p1]) }
        static var contextReactionQuick: String { Localization.translate(key: "Chat.Context.Reaction.Quick", hash: 0xd4bb0a8734094ba8) }
        static var contextRemoveFavoriteSticker: String { Localization.translate(key: "Chat.Context.RemoveFavoriteSticker", hash: 0x1b5554168e86fa5e) }
        static var contextReportFalsePositive: String { Localization.translate(key: "Chat.Context.ReportFalsePositive", hash: 0xfc4a02ac2500ddae) }
        static var contextReportFalsePositiveThanks: String { Localization.translate(key: "Chat.Context.ReportFalsePositive.Thanks", hash: 0x0ac225654bed51a5) }
        static var contextReturnMessageFee: String { Localization.translate(key: "Chat.Context.ReturnMessageFee", hash: 0x296cd18fe7ddda25) }
        static var contextSaveAllPhotos: String { Localization.translate(key: "Chat.Context.SaveAllPhotos", hash: 0xe58efaf835e72c61) }
        static var contextSaveMedia: String { Localization.translate(key: "Chat.Context.SaveMedia", hash: 0x24abf6b7fece6c3a) }
        static var contextSaveRingtoneAdd: String { Localization.translate(key: "Chat.Context.SaveRingtone.Add", hash: 0xca201cb2deb2c245) }
        static var contextSaveRingtoneAddSuccess: String { Localization.translate(key: "Chat.Context.SaveRingtone.AddSuccess", hash: 0xac5109e939e2c0cf) }
        static var contextSaveRingtoneRemove: String { Localization.translate(key: "Chat.Context.SaveRingtone.Remove", hash: 0xd1fff183294ebd84) }
        static var contextSaveRingtoneRemoveSuccess: String { Localization.translate(key: "Chat.Context.SaveRingtone.RemoveSuccess", hash: 0xf63c17a338779db6) }
        static var contextSaveSelectedPhotos: String { Localization.translate(key: "Chat.Context.SaveSelectedPhotos", hash: 0xf4e043d3dc5bf8b7) }
        static var contextScheduledReschedule: String { Localization.translate(key: "Chat.Context.Scheduled.Reschedule", hash: 0x8c0aa398469b2975) }
        static var contextScheduledSendNow: String { Localization.translate(key: "Chat.Context.Scheduled.SendNow", hash: 0x885fca2a71ed0215) }
        static var contextStickerAddedToFavorites: String { Localization.translate(key: "Chat.Context.Sticker.AddedToFavorites", hash: 0xa5d056aaa9d47cd3) }
        static var contextStickerRemovedFromFavorites: String { Localization.translate(key: "Chat.Context.Sticker.RemovedFromFavorites", hash: 0xb955ceddae843b91) }
        static var contextSummarize: String { Localization.translate(key: "Chat.Context.Summarize", hash: 0xb5cb23b5621d990f) }
        static var contextTodoCheck: String { Localization.translate(key: "Chat.Context.Todo.Check", hash: 0x4320ace83e978560) }
        static var contextTodoDelete: String { Localization.translate(key: "Chat.Context.Todo.Delete", hash: 0xf5624fea6b760d15) }
        static var contextTodoDeleteConfirm: String { Localization.translate(key: "Chat.Context.Todo.Delete.Confirm", hash: 0x656f3638a765b56b) }
        static var contextTodoEdit: String { Localization.translate(key: "Chat.Context.Todo.Edit", hash: 0xaf5b303acb44bd3d) }
        static var contextTodoTaskFallback: String { Localization.translate(key: "Chat.Context.Todo.TaskFallback", hash: 0xb49f6b2bc324db47) }
        static var contextTodoUncheck: String { Localization.translate(key: "Chat.Context.Todo.Uncheck", hash: 0x09f7fb2dded74ad2) }
        static var contextTranslate: String { Localization.translate(key: "Chat.Context.Translate", hash: 0x92283b89b58c2fee) }
        static var contextUnarchive: String { Localization.translate(key: "Chat.Context.Unarchive", hash: 0xae781f944fa972cb) }
        static var contextViewStatistics: String { Localization.translate(key: "Chat.Context.ViewStatistics", hash: 0xbf06278b5dc59ffc) }
        static var controllerAIAssistant: String { Localization.translate(key: "Chat.Controller.AIAssistant", hash: 0xbab6ffdba11dcbb7) }
        static var controllerAIRewriteFailed: String { Localization.translate(key: "Chat.Controller.AIRewriteFailed", hash: 0x9733c70e77ae0e3d) }
        static var controllerAddMembers: String { Localization.translate(key: "Chat.Controller.AddMembers", hash: 0xd4ddfa0256418c5d) }
        static var controllerAddressCopied: String { Localization.translate(key: "Chat.Controller.AddressCopied", hash: 0x7f1808a73f2cfc60) }
        static var controllerBlockBot: String { Localization.translate(key: "Chat.Controller.BlockBot", hash: 0x7ec31375e8564fd1) }
        static var controllerCopyAddress: String { Localization.translate(key: "Chat.Controller.CopyAddress", hash: 0x5be4b98109645d26) }
        static var controllerDeleteForEveryone: String { Localization.translate(key: "Chat.Controller.DeleteForEveryone", hash: 0x2e91d0f8da1b9964) }
        static var controllerDeleteForMe: String { Localization.translate(key: "Chat.Controller.DeleteForMe", hash: 0x182dbf5c72ad72d5) }
        static var controllerInvitationReported: String { Localization.translate(key: "Chat.Controller.InvitationReported", hash: 0x9ef2550339821e92) }
        static var controllerReportThePersonWhoInvitedYouToThisBot: String { Localization.translate(key: "Chat.Controller.ReportThePersonWhoInvitedYouToThisBot", hash: 0x7b7af7da5cb5a41f) }
        static var controllerSendMoney: String { Localization.translate(key: "Chat.Controller.SendMoney", hash: 0x4d4a421d42ef4924) }
        static var controllerViewInExplorer: String { Localization.translate(key: "Chat.Controller.ViewInExplorer", hash: 0x5231c6e9c9ac314c) }
        static var copySelectedText: String { Localization.translate(key: "Chat.CopySelectedText", hash: 0x163701d33946c69b) }
        static func datePhotosAndVideos(_ p1: Int) -> String { Localization.translate(key: "Chat.Date.PhotosAndVideos_other", pluralHashes: .init(zeroHolder: 0x49b82d22810ad1c7, zero: 0x9b6850cd313653a2, one: 0x6f3ae45aceb8c9dd, two: 0x2d32beb5c8fd518e, few: 0x069f13650340be63, many: 0x4b7aff12457cee04, other: 0x97452b4244c9b191), [p1]) }
        static func dateScheduledFor(_ p1: String) -> String { Localization.translate(key: "Chat.Date.ScheduledFor", hash: 0xb3776b4157c0cdb7, [p1]) }
        static var dateScheduledForToday: String { Localization.translate(key: "Chat.Date.ScheduledForToday", hash: 0xf0034b86a64eb6ce) }
        static var dateScheduledUntilOnline: String { Localization.translate(key: "Chat.Date.ScheduledUntilOnline", hash: 0xb5801ea1333cc9f9) }
        static var deleteMessageSuggestedPostActionDeleteAnyway: String { Localization.translate(key: "Chat.DeleteMessage.SuggestedPost.Action.DeleteAnyway", hash: 0xcca1f7fd2e2e9baa) }
        static var deleteMessageSuggestedPostHeaderStars: String { Localization.translate(key: "Chat.DeleteMessage.SuggestedPost.Header.Stars", hash: 0x35dc88c044e3b8f4) }
        static var deleteMessageSuggestedPostHeaderTon: String { Localization.translate(key: "Chat.DeleteMessage.SuggestedPost.Header.Ton", hash: 0x81db49ad4c643eed) }
        static var deleteMessageSuggestedPostInfoStars: String { Localization.translate(key: "Chat.DeleteMessage.SuggestedPost.Info.Stars", hash: 0x6f126f70c55bb7cf) }
        static var deleteMessageSuggestedPostInfoTon: String { Localization.translate(key: "Chat.DeleteMessage.SuggestedPost.Info.Ton", hash: 0xe13f38d5749e441c) }
        static var disableAdTooltip: String { Localization.translate(key: "Chat.DisableAd.Tooltip", hash: 0x8a1d62821e909cf4) }
        static var discussionMessageDeleted: String { Localization.translate(key: "Chat.Discussion.MessageDeleted", hash: 0xc222e2537a4b3614) }
        static func downloadLimitText(_ p1: Int) -> String { Localization.translate(key: "Chat.DownloadLimit.Text_other", pluralHashes: .init(zeroHolder: 0x8d553b48fb917f7e, zero: 0x99a23775bad20303, one: 0x82da991f93107751, two: 0x53d32ba3c0bed537, few: 0x1e608f8ad214ccc4, many: 0xf9de5ef9c635d976, other: 0xe27d59d7f8b96a1b), [p1]) }
        static var downloadLimitTitle: String { Localization.translate(key: "Chat.DownloadLimit.Title", hash: 0xb4594f207c8fd127) }
        static var dropAsFilesDesc: String { Localization.translate(key: "Chat.DropAsFilesDesc", hash: 0x0ec6b32658459df1) }
        static var dropEditDesc: String { Localization.translate(key: "Chat.DropEditDesc", hash: 0xe5ccc255a4ab9fef) }
        static var dropEditTitle: String { Localization.translate(key: "Chat.DropEditTitle", hash: 0xc35870dca6161bd5) }
        static var dropFolderDesc: String { Localization.translate(key: "Chat.DropFolder.Desc", hash: 0x5a5edf2deaae4c81) }
        static var dropFolderTitle: String { Localization.translate(key: "Chat.DropFolder.Title", hash: 0x2790088edfe7b06f) }
        static var dropQuickDesc: String { Localization.translate(key: "Chat.DropQuickDesc", hash: 0xd59a734b86b24bb5) }
        static var dropTitle: String { Localization.translate(key: "Chat.DropTitle", hash: 0xe5fad299ca450170) }
        static var editAttachError: String { Localization.translate(key: "Chat.Edit.Attach.Error", hash: 0x0d4b1040cf515649) }
        static var editCancelText: String { Localization.translate(key: "Chat.Edit.Cancel.Text", hash: 0x198a91fc0abed95f) }
        static var emojiDartResultNew: String { Localization.translate(key: "Chat.Emoji.Dart.ResultNew", hash: 0xc2a4dacda7905132) }
        static func emojiDefResultNew(_ p1: String) -> String { Localization.translate(key: "Chat.Emoji.Def.ResultNew", hash: 0xb7e2aa9596870364, [p1]) }
        static var emojiDiceResultNew: String { Localization.translate(key: "Chat.Emoji.Dice.ResultNew", hash: 0x5c5d05e6fd477689) }
        static var emojiSend: String { Localization.translate(key: "Chat.Emoji.Send", hash: 0xa7f7cdeb8a006d35) }
        static var emptyBusinessAwayMessage: String { Localization.translate(key: "Chat.Empty.Business.AwayMessage", hash: 0x5373489453362d1f) }
        static var emptyBusinessAwayMessageInfo: String { Localization.translate(key: "Chat.Empty.Business.AwayMessage.Info", hash: 0xb5ff7b88b3915af0) }
        static var emptyBusinessGreetingMessage: String { Localization.translate(key: "Chat.Empty.Business.GreetingMessage", hash: 0x1d2e9f64ff71ec65) }
        static var emptyBusinessGreetingMessageInfo: String { Localization.translate(key: "Chat.Empty.Business.GreetingMessage.Info", hash: 0x8d051e9f8c2dbd00) }
        static var emptyBusinessQuickReply: String { Localization.translate(key: "Chat.Empty.Business.QuickReply", hash: 0x8f014805ea3d57c0) }
        static func emptyBusinessQuickReplyInfo1(_ p1: String) -> String { Localization.translate(key: "Chat.Empty.Business.QuickReply.Info1", hash: 0xca9c7f1fdff3ee3b, [p1]) }
        static var emptyBusinessQuickReplyInfo2: String { Localization.translate(key: "Chat.Empty.Business.QuickReply.Info2", hash: 0xfb750d22e8e5bf23) }
        static var emptyChat: String { Localization.translate(key: "Chat.EmptyChat", hash: 0x90f1381972297b95) }
        static var emptyChatInfo: String { Localization.translate(key: "Chat.EmptyChat.Info", hash: 0x67ecd49641aee74a) }
        static var emptyComments: String { Localization.translate(key: "Chat.Empty.Comments", hash: 0x0a092da11ac75c3b) }
        static var emptyLinkPreview: String { Localization.translate(key: "Chat.Empty.LinkPreview", hash: 0x72589cc7dd0abcd1) }
        static var emptyMessageError: String { Localization.translate(key: "Chat.EmptyMessageError", hash: 0x98eb2ed1a028378d) }
        static func emptyPaidMessage(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Empty.PaidMessage", hash: 0xe737c57986494cb8, [p1, p2]) }
        static var emptyPeerItemAssistantCapabilities: String { Localization.translate(key: "Chat.EmptyPeerItem.AssistantCapabilities", hash: 0x6a898d75eca4be0d) }
        static var emptyPeerItemAssistantExamples: String { Localization.translate(key: "Chat.EmptyPeerItem.AssistantExamples", hash: 0x129f1d5a705ee80c) }
        static var emptyPeerItemAssistantPrivacy: String { Localization.translate(key: "Chat.EmptyPeerItem.AssistantPrivacy", hash: 0xeaffe149d404155d) }
        static var emptyPeerItemWhatCanIDoForYou: String { Localization.translate(key: "Chat.EmptyPeerItem.WhatCanIDoForYou", hash: 0xb722528dac4fb157) }
        static var emptyPremiumRequiredAction: String { Localization.translate(key: "Chat.Empty.PremiumRequired.Action", hash: 0x73a006df52145d19) }
        static func emptyPremiumRequiredState(_ p1: String) -> String { Localization.translate(key: "Chat.Empty.PremiumRequiredState", hash: 0xa5d5a2fab9bed1a1, [p1]) }
        static var emptyReplies: String { Localization.translate(key: "Chat.Empty.Replies", hash: 0x0358f61c96f9068f) }
        static var emptySearchHashtag: String { Localization.translate(key: "Chat.Empty.searchHashtag", hash: 0x6fb3cf087fe53914) }
        static var ephemeralMessageRevert: String { Localization.translate(key: "Chat.EphemeralMessage.Revert", hash: 0xd1b7f5ad953d34dd) }
        static var ephemeralMessageRevertInfo: String { Localization.translate(key: "Chat.EphemeralMessage.RevertInfo", hash: 0x3ebeda34c759264a) }
        static var gigagroupHelp: String { Localization.translate(key: "Chat.Gigagroup.Help", hash: 0xca2092b74d2b3295) }
        static func giveawayDeleteConfirmationText(_ p1: String) -> String { Localization.translate(key: "Chat.Giveaway.DeleteConfirmation.Text", hash: 0xed64a760def72a8e, [p1]) }
        static var giveawayDeleteConfirmationTitle: String { Localization.translate(key: "Chat.Giveaway.DeleteConfirmation.Title", hash: 0x7c6bcf09c548b818) }
        static func giveawayInfoActivatedLinks(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Info.ActivatedLinks_other", pluralHashes: .init(zeroHolder: 0xbaf72d4f4da7b16a, zero: 0x16a0ecb6d15ebab9, one: 0x4e1f7e342e596824, two: 0x1e9b1f64273ded59, few: 0x7342e28e01349a26, many: 0xaa6f249070034c7a, other: 0xe84bc3ff97e28158), [p1]) }
        static var giveawayInfoAlmostOver: String { Localization.translate(key: "Chat.Giveaway.Info.AlmostOver", hash: 0x09a27ef1cabe3348) }
        static var giveawayInfoDidntWin: String { Localization.translate(key: "Chat.Giveaway.Info.DidntWin", hash: 0xfdd76b0190faba61) }
        static func giveawayInfoEnded(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.Ended", hash: 0xa4e4226b6f952cc6, [p1, p2, p3]) }
        static func giveawayInfoEndedIntro(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.EndedIntro", hash: 0xe956a4717b87177e, [p1, p2, p3]) }
        static func giveawayInfoEndedIntroStars(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.EndedIntro.Stars", hash: 0x99e7c64c2bf56a8b, [p1, p2]) }
        static func giveawayInfoEndedMany(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.EndedMany", hash: 0x361a0563fd4491bc, [p1, p2, p3]) }
        static func giveawayInfoEndedNew(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.EndedNew", hash: 0xc70fd40315f70b39, [p1, p2, p3, p4]) }
        static func giveawayInfoEndedNewMany(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.EndedNewMany", hash: 0x223adefc412db7b6, [p1, p2, p3, p4]) }
        static var giveawayInfoEndedTitle: String { Localization.translate(key: "Chat.Giveaway.Info.EndedTitle", hash: 0xf671888547238a62) }
        static func giveawayInfoMonths(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Info.Months_other", pluralHashes: .init(zeroHolder: 0xef5fb2f897210b00, zero: 0x58f0bfedcc546a8d, one: 0x4ca401691698f42f, two: 0xc60f1d5f235629ad, few: 0x1c3dc4a27b85c39d, many: 0xbe608822a9d46f52, other: 0x0ea9a70603c14b7b), [p1]) }
        static func giveawayInfoNotAllowedAdmin(_ p1: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.NotAllowedAdmin", hash: 0x6799eb6d9026d70e, [p1]) }
        static var giveawayInfoNotAllowedCountry: String { Localization.translate(key: "Chat.Giveaway.Info.NotAllowedCountry", hash: 0xf0515bb7dbd2cc09) }
        static func giveawayInfoNotAllowedJoinedEarly(_ p1: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.NotAllowedJoinedEarly", hash: 0x068bd5743a07c4d2, [p1]) }
        static func giveawayInfoNotQualified(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.NotQualified", hash: 0xcad205618015cb75, [p1, p2]) }
        static func giveawayInfoNotQualifiedMany(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.NotQualifiedMany", hash: 0xc8172377bbfadd58, [p1, p2, p3]) }
        static func giveawayInfoOngoing(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.Ongoing", hash: 0x6e802daebd79673d, [p1, p2, p3]) }
        static func giveawayInfoOngoingIntro(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.OngoingIntro", hash: 0x8275b8392bf3abac, [p1, p2, p3]) }
        static func giveawayInfoOngoingIntroStars(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.OngoingIntro.Stars", hash: 0xb79d5fbe13cb6659, [p1, p2]) }
        static func giveawayInfoOngoingMany(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.OngoingMany", hash: 0x1919a249d58d2bc9, [p1, p2, p3, p4]) }
        static func giveawayInfoOngoingNew(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.OngoingNew", hash: 0x4615bdb7af78fa18, [p1, p2, p3, p4]) }
        static func giveawayInfoOngoingNewMany(_ p1: String, _ p2: String, _ p3: String, _ p4: String, _ p5: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.OngoingNewMany", hash: 0xd037047d069f6d18, [p1, p2, p3, p4, p5]) }
        static func giveawayInfoOtherChannels(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Info.OtherChannels_other", pluralHashes: .init(zeroHolder: 0xf6afede0d596434b, zero: 0x7c6a992fb72cfdda, one: 0x713eab61184d4fed, two: 0x124c6a8d3abfd4bc, few: 0x766d3b212116d64e, many: 0xf29758cc816c30d3, other: 0xd9280f4e65378307), [p1]) }
        static func giveawayInfoParticipating(_ p1: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.Participating", hash: 0x63cf5ab9137bcd60, [p1]) }
        static func giveawayInfoParticipatingMany(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.ParticipatingMany", hash: 0xd74c21d0d6b7c761, [p1, p2]) }
        static func giveawayInfoRandomSubscribers(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Info.RandomSubscribers_other", pluralHashes: .init(zeroHolder: 0x30856952307efaf9, zero: 0xbe09836c1054d026, one: 0x2b13da25f3af8d4a, two: 0x32f7f2deec77c402, few: 0x10b2a1c8530b105d, many: 0x8ab4604752feb081, other: 0x533dc87165db05ff), [p1]) }
        static func giveawayInfoRandomUsers(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Info.RandomUsers_other", pluralHashes: .init(zeroHolder: 0xb74effb0b949b252, zero: 0x089ceb5466895434, one: 0x4e587f0620856ce1, two: 0x392dd373c34d323e, few: 0x5f81d602ea32536c, many: 0x015eb6cc180c3f5e, other: 0xd84d8028a0852846), [p1]) }
        static var giveawayInfoRefunded: String { Localization.translate(key: "Chat.Giveaway.Info.Refunded", hash: 0xa03049958f63cee7) }
        static func giveawayInfoSubscriptions(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Info.Subscriptions_other", pluralHashes: .init(zeroHolder: 0x7e6a3e6192fa48ec, zero: 0x89e9ee6e96165a95, one: 0x34f9cf33b2327196, two: 0xd94e340f92e3c41e, few: 0xb552affb1eaac716, many: 0xc8b6fe5c8879f4b3, other: 0xfc6d9e79e1b1d33c), [p1]) }
        static var giveawayInfoTitle: String { Localization.translate(key: "Chat.Giveaway.Info.Title", hash: 0x549b03d88abd0a11) }
        static var giveawayInfoViewPrize: String { Localization.translate(key: "Chat.Giveaway.Info.ViewPrize", hash: 0x463f1b1790747b74) }
        static func giveawayInfoWon(_ p1: String) -> String { Localization.translate(key: "Chat.Giveaway.Info.Won", hash: 0x72e2d717e823e712, [p1]) }
        static var giveawayMessageCountriesDelimiter: String { Localization.translate(key: "Chat.Giveaway.Message.CountriesDelimiter", hash: 0xa557c4c667788f2c) }
        static func giveawayMessageCountriesFrom(_ p1: String) -> String { Localization.translate(key: "Chat.Giveaway.Message.CountriesFrom", hash: 0xaad7edf49b295d09, [p1]) }
        static var giveawayMessageCountriesLastDelimiter: String { Localization.translate(key: "Chat.Giveaway.Message.CountriesLastDelimiter", hash: 0xd6ee41b60540b675) }
        static var giveawayMessageDateTitle: String { Localization.translate(key: "Chat.Giveaway.Message.DateTitle", hash: 0xf55c3dc9da7cb642) }
        static func giveawayMessageMonths(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.Months_other", pluralHashes: .init(zeroHolder: 0xf8bf1ed6ee0f6aae, zero: 0xbd63579a3ef8bbeb, one: 0x8546570c4019092e, two: 0xc9e2a12db44a32d1, few: 0x46198bd0429b1165, many: 0x10e971cb242262cb, other: 0x3072bf779a44e82d), [p1]) }
        static var giveawayMessageParticipants: String { Localization.translate(key: "Chat.Giveaway.Message.Participants", hash: 0xe038985fb5753e71) }
        static var giveawayMessageParticipantsNew: String { Localization.translate(key: "Chat.Giveaway.Message.ParticipantsNew", hash: 0x314495ce8191d152) }
        static var giveawayMessagePrizeTitle: String { Localization.translate(key: "Chat.Giveaway.Message.PrizeTitle", hash: 0xf2841cbc98a28c8a) }
        static func giveawayMessageStarWinners(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.StarWinners_other", pluralHashes: .init(zeroHolder: 0xce18cb3ed8b4f1f9, zero: 0x1a5ed4dcfede3759, one: 0xad112ded9ca0e81d, two: 0x7635771187355865, few: 0x83f2a746d220d376, many: 0x584b7127dd7e2b99, other: 0xa011f4814ca73b1e), [p1]) }
        static func giveawayMessageStars(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.Stars_other", pluralHashes: .init(zeroHolder: 0x3c551ffd6debf110, zero: 0x0527df045f658a58, one: 0x2f73f605b6462479, two: 0x2b1a7f8a5090c3ad, few: 0x530c1278481dea2b, many: 0xfec705efb77cf682, other: 0xa5dc70efa6c26912), [p1]) }
        static func giveawayMessageStarsPrizeText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Giveaway.Message.Stars.PrizeText", hash: 0xa0f901e7babec5f7, [p1, p2]) }
        static func giveawayMessageSubscriptions(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.Subscriptions_other", pluralHashes: .init(zeroHolder: 0xc0cc87721d44a1c1, zero: 0x5bf152171d9993bf, one: 0x0a64baec6f3bfe33, two: 0x7ed2b2d7bb7b7fa2, few: 0xb8553a90732ae2fc, many: 0xace582eac03df407, other: 0xa29c17f9dcd254a2), [p1]) }
        static func giveawayMessageWinnersInfo(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.WinnersInfo_other", pluralHashes: .init(zeroHolder: 0x6d02091c77b8febb, zero: 0x2145190c8f44c27a, one: 0xb7c61b206787ab16, two: 0xd997db0aff5b1e42, few: 0x38136ff546dac314, many: 0x118e44875ae56892, other: 0x334273bbee370c0a), [p1]) }
        static func giveawayMessageWinnersInfoStar(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Chat.Giveaway.Message.WinnersInfo.Star_other", pluralHashes: .init(zeroHolder: 0x91eb357c1da5024d, zero: 0x1b572c23fa40a065, one: 0xa69ff1842f58c96d, two: 0xb094b9aef82c9527, few: 0x6744338a53668b73, many: 0xbed0cf4512f7c32e, other: 0xe1bf529bec6f0708), [p1, p2]) }
        static func giveawayMessageWinnersSelectedText(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.WinnersSelectedText_other", pluralHashes: .init(zeroHolder: 0x96f8ff1f07c9b699, zero: 0xe2c661da2c701a26, one: 0xfe4f5653f6901fe4, two: 0xcf97bb32db5cdfa9, few: 0xef27c4269d542312, many: 0xe927d04e9995bcbb, other: 0x5d3011a6b61e9d40), [p1]) }
        static func giveawayMessageWinnersSelectedTitle(_ p1: Int) -> String { Localization.translate(key: "Chat.Giveaway.Message.WinnersSelectedTitle_other", pluralHashes: .init(zeroHolder: 0xc59f425c7ceba8ee, zero: 0x2e3b8b64b71025ea, one: 0xc7adb7dfc7cbdc44, two: 0x7cbaa5a51f88f8aa, few: 0x2ba79dbb7bfced7d, many: 0xe7f418b309ed6a08, other: 0x41f98d66cc0e48e8), [p1]) }
        static var groupCallJoin: String { Localization.translate(key: "Chat.GroupCall.Join", hash: 0x6e9a86c194435e0a) }
        static var groupCallLiveTitle: String { Localization.translate(key: "Chat.GroupCall.Live.Title", hash: 0x2911e3e4c6467748) }
        static func groupCallMembers(_ p1: Int) -> String { Localization.translate(key: "Chat.GroupCall.Members_other", pluralHashes: .init(zeroHolder: 0x6b314e4d00c2dda5, zero: 0x091b0fda2bff23dc, one: 0x01168b5480974545, two: 0x8c06f7df3e1d4984, few: 0xb0298446423aa702, many: 0xc147742aa9a91c37, other: 0x5aaa650fc0b96788), [p1]) }
        static var groupCallMembersZeroValueHolder: String { Localization.translate(key: "Chat.GroupCall.Members_ZeroValueHolder", hash: 0x6b314e4d00c2dda5) }
        static func groupCallScheduledStatus(_ p1: String) -> String { Localization.translate(key: "Chat.GroupCall.Scheduled.Status", hash: 0x8aa0a58856b16575, [p1]) }
        static var groupCallScheduledTitle: String { Localization.translate(key: "Chat.GroupCall.Scheduled.Title", hash: 0x7dfb65e4eca86a80) }
        static var groupCallTitle: String { Localization.translate(key: "Chat.GroupCall.Title", hash: 0x5554421ebe279ceb) }
        static var groupUnaccessible: String { Localization.translate(key: "Chat.Group.Unaccessible", hash: 0x4067ce99d81e0930) }
        static var headerControllerBlockBot: String { Localization.translate(key: "Chat.HeaderController.BlockBot", hash: 0x7954f39b5d18289e) }
        static var headerControllerRunningTask: String { Localization.translate(key: "Chat.HeaderController.RunningTask", hash: 0xe5ea2d8746a61527) }
        static func headerControllerTaskPosition(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.HeaderController.TaskPosition_other", pluralHashes: .init(zeroHolder: 0x96d4af5db786ba54, zero: 0x03047317a4094469, one: 0x3734655eb3233d87, two: 0xf1a31e63a5d95ff4, few: 0x56956ebd1ce847b8, many: 0xbeee9e5d5c046d20, other: 0x9babfaeefd81ebf1), [p1, p2]) }
        static func headerPinnedMessageNumer(_ p1: Int) -> String { Localization.translate(key: "Chat.Header.PinnedMessage_Numer", hash: 0x8b4455ec9f6c1d26, [p1]) }
        static var headerPinnedPrevious: String { Localization.translate(key: "Chat.Header.PinnedPrevious", hash: 0xec6836c371a2e590) }
        static var headerRemoveFee: String { Localization.translate(key: "Chat.Header.RemoveFee", hash: 0x05859fb670094f56) }
        static var headerRemoveFeeConfirmHeader: String { Localization.translate(key: "Chat.Header.RemoveFee.Confirm.Header", hash: 0xdfb1fa2c52bfa733) }
        static func headerRemoveFeeConfirmInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Header.RemoveFee.Confirm.Info", hash: 0x7030fc88a4a33557, [p1]) }
        static var headerRemoveFeeConfirmOK: String { Localization.translate(key: "Chat.Header.RemoveFee.Confirm.OK", hash: 0x79c38301ed931ac0) }
        static func headerRemoveFeeConfirmOption(_ p1: String) -> String { Localization.translate(key: "Chat.Header.RemoveFee.Confirm.Option", hash: 0xb0b8db512bd6c71a, [p1]) }
        static func headerRemoveFeeMonoforumConfirmInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Header.RemoveFee.Monoforum.Confirm.Info", hash: 0x6de7cdebbe6cc1da, [p1]) }
        static func headerRemoveFeeMonoforumText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Header.RemoveFee.Monoforum.Text", hash: 0xf9f37a65f339dfdb, [p1, p2]) }
        static func headerRemoveFeeText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Header.RemoveFee.Text", hash: 0x9332e684ef298478, [p1, p2]) }
        static var headerReportSpam: String { Localization.translate(key: "Chat.Header.ReportSpam", hash: 0xaed91715484e3892) }
        static func headerRequestToJoin(_ p1: Int) -> String { Localization.translate(key: "Chat.Header.RequestToJoin_other", pluralHashes: .init(zeroHolder: 0xc7e9408b936b2198, zero: 0x41a3356766b266ec, one: 0xfe161df949447387, two: 0x6409840b4b106732, few: 0x773ada0b62ba60c3, many: 0xb4852e4a8eef31a3, other: 0xdf53e32c15047c62), [p1]) }
        static var historyNewThreadText: String { Localization.translate(key: "Chat.History.NewThread.Text", hash: 0x572198d28bf08807) }
        static var historyNewThreadTitle: String { Localization.translate(key: "Chat.History.NewThread.Title", hash: 0x0b30731c170679be) }
        static var inlineRequestLoading: String { Localization.translate(key: "Chat.InlineRequest.Loading", hash: 0xc5f91826959b9508) }
        static var inputAccessoryEditMessage: String { Localization.translate(key: "Chat.Input.Accessory.EditMessage", hash: 0x5e19470b28e33370) }
        static var inputActionsViewHideShortcuts: String { Localization.translate(key: "Chat.InputActionsView.HideShortcuts", hash: 0xdddd03621a7ab6b5) }
        static var inputActionsViewShortcuts: String { Localization.translate(key: "Chat.InputActionsView.Shortcuts", hash: 0x48b94541a75fe155) }
        static var inputActionsViewShowShortcuts: String { Localization.translate(key: "Chat.InputActionsView.ShowShortcuts", hash: 0x45920abdf31ad7f5) }
        static var inputAttachQuickReply: String { Localization.translate(key: "Chat.Input.Attach.QuickReply", hash: 0xbb47618c8fe3b667) }
        static var inputAutoDelete1Day: String { Localization.translate(key: "Chat.Input.AutoDelete.1Day", hash: 0xc7e900163adaab55) }
        static var inputAutoDelete7Days: String { Localization.translate(key: "Chat.Input.AutoDelete.7Days", hash: 0x73ded0ef284f1238) }
        static var inputClose: String { Localization.translate(key: "Chat.Input.Close", hash: 0x2da2cdedfae5edf7) }
        static var inputContextEditQuickReply: String { Localization.translate(key: "Chat.InputContext.EditQuickReply", hash: 0x19356dd1e9af0846) }
        static var inputDelete: String { Localization.translate(key: "Chat.Input.Delete", hash: 0xb92f052b8888f7a0) }
        static var inputDictationEnhance: String { Localization.translate(key: "Chat.Input.Dictation.Enhance", hash: 0x4c3d008911beca75) }
        static var inputDictationEnhanceAccessibility: String { Localization.translate(key: "Chat.Input.Dictation.Enhance.Accessibility", hash: 0x3958cd0e3eb4d4e3) }
        static var inputDictationEnhanceEditor: String { Localization.translate(key: "Chat.Input.Dictation.Enhance.Editor", hash: 0x41ae389da9aaba20) }
        static var inputDictationEnhanceFix: String { Localization.translate(key: "Chat.Input.Dictation.Enhance.Fix", hash: 0x613d6ca03cdd0d6e) }
        static var inputDictationEnhancing: String { Localization.translate(key: "Chat.Input.Dictation.Enhancing", hash: 0xd715cf05c5ca50b5) }
        static var inputDictationErrorLanguage: String { Localization.translate(key: "Chat.Input.Dictation.Error.Language", hash: 0x0418ec0501152817) }
        static var inputDictationErrorMicrophone: String { Localization.translate(key: "Chat.Input.Dictation.Error.Microphone", hash: 0x5cf9df26dcf3c6db) }
        static var inputDictationErrorSpeech: String { Localization.translate(key: "Chat.Input.Dictation.Error.Speech", hash: 0x070f47ec58bb7103) }
        static var inputDictationErrorUnavailable: String { Localization.translate(key: "Chat.Input.Dictation.Error.Unavailable", hash: 0x0b0e30ec1a2923a2) }
        static var inputDictationLanguageAutomatic: String { Localization.translate(key: "Chat.Input.Dictation.Language.Automatic", hash: 0xcb3e9c20953b140e) }
        static var inputDictationStart: String { Localization.translate(key: "Chat.Input.Dictation.Start", hash: 0xc8767caf6fe68df9) }
        static func inputErrorMessageTooLong(_ p1: Int) -> String { Localization.translate(key: "Chat.Input.Error.MessageTooLong_other", pluralHashes: .init(zeroHolder: 0xef224df0aa3cade6, zero: 0x8c9a10a51405f103, one: 0x49c445734a3e50b4, two: 0x9ecbeaf7065e01da, few: 0x96b314a87b4edf9a, many: 0x467dcf8907763040, other: 0x7abe3d1c1605ff01), [p1]) }
        static var inputJoin: String { Localization.translate(key: "Chat.Input.Join", hash: 0xb0817d90043192e7) }
        static var inputMute: String { Localization.translate(key: "Chat.Input.Mute", hash: 0x4b581a5123fc03e0) }
        static func inputPremiumRequiredState(_ p1: String) -> String { Localization.translate(key: "Chat.Input.PremiumRequiredState", hash: 0xf60fe13790449955, [p1]) }
        static var inputReplyToAnswer: String { Localization.translate(key: "Chat.Input.ReplyToAnswer", hash: 0x55a979563a01937b) }
        static var inputReplyToAnswerMonoforumNew: String { Localization.translate(key: "Chat.Input.ReplyToAnswer.Monoforum_New", hash: 0x3149432df2e45f05) }
        static var inputReturn: String { Localization.translate(key: "Chat.Input.Return", hash: 0x8a349c2a134d30b1) }
        static func inputSecretChatWaitingToUserOnline(_ p1: String) -> String { Localization.translate(key: "Chat.Input.SecretChat.WaitingToUserOnline", hash: 0x6f0c4065d2e28c21, [p1]) }
        static var inputStagedFilesViewEdit: String { Localization.translate(key: "Chat.InputStagedFilesView.Edit", hash: 0x46a6246a5cd4a6ac) }
        static var inputStagedFilesViewFile: String { Localization.translate(key: "Chat.InputStagedFilesView.File", hash: 0xae1ffe85f62e1905) }
        static func inputStagedFilesViewItemCount(_ p1: Int) -> String { Localization.translate(key: "Chat.InputStagedFilesView.ItemCount_other", pluralHashes: .init(zeroHolder: 0xbd60fd30bf112c2a, zero: 0xa5a3ffaea9754c6e, one: 0x2ab521850664cc2e, two: 0xa26e5158bb786183, few: 0xb3a8c19d8829dac4, many: 0x0ea5dd8bd819d538, other: 0xb37fc15ad94eddbc), [p1]) }
        static var inputStagedFilesViewRemove: String { Localization.translate(key: "Chat.InputStagedFilesView.Remove", hash: 0x67d717d7d134e50a) }
        static var inputStagedFilesViewShowInFinder: String { Localization.translate(key: "Chat.InputStagedFilesView.ShowInFinder", hash: 0x1f557abfeb2b90b7) }
        static var inputStartBot: String { Localization.translate(key: "Chat.Input.StartBot", hash: 0x74d7ef0ad3e6f419) }
        static var inputStateContainersAddToChats: String { Localization.translate(key: "Chat.InputStateContainers.AddToChats", hash: 0xe712e41646c69c03) }
        static var inputStateContainersAddToNews: String { Localization.translate(key: "Chat.InputStateContainers.AddToNews", hash: 0x30007ffbf64d2f1f) }
        static var inputStateContainersAddedToChats: String { Localization.translate(key: "Chat.InputStateContainers.AddedToChats", hash: 0xef3a424e6d8f15cf) }
        static func inputStateContainersAddedToChatsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.AddedToChatsConfirmation", hash: 0x03743cbd984c381c, [p1]) }
        static var inputStateContainersAddedToNews: String { Localization.translate(key: "Chat.InputStateContainers.AddedToNews", hash: 0xb982c8614bb5ec73) }
        static func inputStateContainersAddedToNewsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.AddedToNewsConfirmation", hash: 0x1cb74e19a1cdba97, [p1]) }
        static var inputStateContainersDoNotNotify: String { Localization.translate(key: "Chat.InputStateContainers.DoNotNotify", hash: 0x0910d5244be8e908) }
        static var inputStateContainersNotify: String { Localization.translate(key: "Chat.InputStateContainers.Notify", hash: 0xb07bb29f42d81f5f) }
        static var inputStateContainersRemoveFromChats: String { Localization.translate(key: "Chat.InputStateContainers.RemoveFromChats", hash: 0x32aeffbcaf476448) }
        static var inputStateContainersRemoveFromNews: String { Localization.translate(key: "Chat.InputStateContainers.RemoveFromNews", hash: 0xf43d489350736a88) }
        static func inputStateContainersRemovedFromChatsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.RemovedFromChatsConfirmation", hash: 0x0155fcdee5c63da2, [p1]) }
        static func inputStateContainersRemovedFromNewsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.RemovedFromNewsConfirmation", hash: 0xf6fa786931fd9015, [p1]) }
        static var inputTopicClosed: String { Localization.translate(key: "Chat.Input.TopicClosed", hash: 0x2cfd3531740f7277) }
        static var inputUnblock: String { Localization.translate(key: "Chat.Input.Unblock", hash: 0xe735d306fb7117e2) }
        static var inputUnmute: String { Localization.translate(key: "Chat.Input.Unmute", hash: 0x9ff73752fbd87231) }
        static var inputViewMessageAIAssistant: String { Localization.translate(key: "Chat.InputView.MessageAIAssistant", hash: 0x688026b262d626ad) }
        static var instantView: String { Localization.translate(key: "Chat.InstantView", hash: 0xb627f42b6c4c545c) }
        static func inviteRequestAdminChannel(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.InviteRequestAdminChannel", hash: 0xa89deef5414c5ee3, [p1, p2]) }
        static func inviteRequestAdminGroup(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.InviteRequestAdminGroup", hash: 0x83ea9792c6c9959a, [p1, p2]) }
        static func inviteRequestInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.InviteRequestInfo", hash: 0xd6514b89e91f7e23, [p1, p2]) }
        static var joinAuction: String { Localization.translate(key: "Chat.JoinAuction", hash: 0xef1ea2be6a773121) }
        static var joinGroupCall: String { Localization.translate(key: "Chat.JoinGroupCall", hash: 0x6455a1674e3deedb) }
        static var linkPreviewAuctionFinished: String { Localization.translate(key: "Chat.Link.Preview.Auction.Finished", hash: 0x2fdfff1fc3ea3eb0) }
        static var linkPreviewAuctionSoldOut: String { Localization.translate(key: "Chat.Link.Preview.Auction.SoldOut", hash: 0x0d8e1b3c1685c1f3) }
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var liveLocation: String { Localization.translate(key: "Chat.LiveLocation", hash: 0x2d885c27a366c9cd) }
        static func liveLocationUpdated(_ p1: Int) -> String { Localization.translate(key: "Chat.LiveLocation.Updated_other", pluralHashes: .init(zeroHolder: 0xf725dcec8b1201d7, zero: 0x74f8272f005489c1, one: 0x90972f7686b3c652, two: 0x499ea6d53c535716, few: 0x7b4b37f275c5b993, many: 0xa2dc3dbe268aae7f, other: 0xd483f23c5f7a9fd8), [p1]) }
        static var liveLocationUpdatedNow: String { Localization.translate(key: "Chat.LiveLocation.UpdatedNow", hash: 0x808dc003d6220862) }
        static func manageMessagesRestrictFully(_ p1: Int) -> String { Localization.translate(key: "Chat.ManageMessages.RestrictFully_other", pluralHashes: .init(zeroHolder: 0xc06da8450ddcd0ff, zero: 0x43999a3e727d4c60, one: 0x9435baff770cc28a, two: 0x2490532ef5866a67, few: 0x0918029b5405ffca, many: 0x401828671da42250, other: 0x06abdc4ca7477775), [p1]) }
        static func manageMessagesRestrictPartially(_ p1: Int) -> String { Localization.translate(key: "Chat.ManageMessages.RestrictPartially_other", pluralHashes: .init(zeroHolder: 0x2fbf0a0be652c4ba, zero: 0xe925da18be3d56d3, one: 0x8b075ff853755024, two: 0x10a614ee26cf7cbb, few: 0x1ea7a4ab1efc1987, many: 0xe5bf880e98d57c04, other: 0xa4688c6196f6d216), [p1]) }
        static func manageMessagesWhat(_ p1: Int) -> String { Localization.translate(key: "Chat.ManageMessages.What_other", pluralHashes: .init(zeroHolder: 0x2e11cd64a49bce85, zero: 0x461b8e3f4dc86634, one: 0x4817516b6d854fdb, two: 0xd5337ec276900dfd, few: 0x40407dcfb732d474, many: 0x9dd430873dfe8f4e, other: 0x664102130feb55a2), [p1]) }
        static var mediaDragAgainToExport: String { Localization.translate(key: "Chat.Media.DragAgainToExport", hash: 0x4dd0e0585c4b02bd) }
        static var messageActionRequestToJoin: String { Localization.translate(key: "Chat.MessageAction.RequestToJoin", hash: 0x0ef2912139a4a559) }
        static var messageActionShowMessage: String { Localization.translate(key: "Chat.MessageAction.ShowMessage", hash: 0xdb093d1a15ea9ce7) }
        static var messageAdUrl: String { Localization.translate(key: "Chat.Message.Ad.Url", hash: 0xdeff1b24d277dd37) }
        static var messageContextQuote: String { Localization.translate(key: "Chat.Message.Context.Quote", hash: 0x1bc86a3c649f1960) }
        static var messageContextQuoteLimitExceed: String { Localization.translate(key: "Chat.Message.Context.Quote.LimitExceed", hash: 0x7e54377773f3fe45) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
        static var messageEdited: String { Localization.translate(key: "Chat.Message.edited", hash: 0x17a6f2040553c234) }
        static var messageGiveawayLearnMore: String { Localization.translate(key: "Chat.Message.Giveaway.LearnMore", hash: 0xc1ab4a6aaae5be5d) }
        static func messageGuestChatForUser(_ p1: String) -> String { Localization.translate(key: "Chat.Message.GuestChatForUser", hash: 0x47c198f8bd836523, [p1]) }
        static var messageJoinVoiceChatAsListener: String { Localization.translate(key: "Chat.Message.JoinVoiceChat.AsListener", hash: 0x8b60fb6005b0c3e9) }
        static var messageJoinVoiceChatAsSpeaker: String { Localization.translate(key: "Chat.Message.JoinVoiceChat.AsSpeaker", hash: 0xc4b933f256c40456) }
        static var messageMenuItemsNotSent: String { Localization.translate(key: "Chat.MessageMenuItems.NotSent", hash: 0xd5c4db0477efc16f) }
        static var messageMenuItemsSendMoney: String { Localization.translate(key: "Chat.MessageMenuItems.SendMoney", hash: 0x1b2969c6e548e459) }
        static var messageMenuItemsSending: String { Localization.translate(key: "Chat.MessageMenuItems.Sending", hash: 0x8496355a748cd4c6) }
        static var messageMenuItemsSponsoredInfo: String { Localization.translate(key: "Chat.MessageMenuItems.SponsoredInfo", hash: 0x08e4be4f7e7a4c97) }
        static var messageOpenGiftLink: String { Localization.translate(key: "Chat.Message.OpenGiftLink", hash: 0x2f26d4e54de77225) }
        static var messageOpenGiftStars: String { Localization.translate(key: "Chat.Message.OpenGiftStars", hash: 0x1602b8ffec1259da) }
        static var messageOpenStory: String { Localization.translate(key: "Chat.Message.OpenStory", hash: 0x58675b2c0e83de38) }
        static var messageReadStatsEmptyViews: String { Localization.translate(key: "Chat.Message.ReadStats.EmptyViews", hash: 0x16d87f3825b1e723) }
        static func messageReadStatsListened(_ p1: Int) -> String { Localization.translate(key: "Chat.Message.ReadStats.Listened_other", pluralHashes: .init(zeroHolder: 0x3e502bb3e0170894, zero: 0x26868aa61efd620b, one: 0x8111042b80ec3355, two: 0x915a43ba2e4f99d7, few: 0xe682531d2c7c2dec, many: 0x5061aece7bc7190c, other: 0x07386066a77a3950), [p1]) }
        static func messageReadStatsSeen(_ p1: Int) -> String { Localization.translate(key: "Chat.Message.ReadStats.Seen_other", pluralHashes: .init(zeroHolder: 0x7d10dc1fbd519524, zero: 0xc805b95b312cad6d, one: 0x17e063d39b6701be, two: 0xea3a8f5fc010665e, few: 0x3068e843d43e51f3, many: 0x0d4cf66d430043b5, other: 0x2268f364f026754b), [p1]) }
        static var messageReadStatsShowDate: String { Localization.translate(key: "Chat.Message.ReadStats.ShowDate", hash: 0xc2abbd6650342d04) }
        static func messageReadStatsWatched(_ p1: Int) -> String { Localization.translate(key: "Chat.Message.ReadStats.Watched_other", pluralHashes: .init(zeroHolder: 0x003e7e0078d91712, zero: 0xdaec71a3bfe676f1, one: 0x0fbcc6b4c2434c99, two: 0x098915656cd1e5aa, few: 0x0e55875ee558ad6c, many: 0x8d70d922094706a9, other: 0x9ec7caf22384f165), [p1]) }
        static var messageRepeat1Min: String { Localization.translate(key: "Chat.Message.Repeat.1Min", hash: 0x85aaf9469ee5f293) }
        static var messageRepeat5Min: String { Localization.translate(key: "Chat.Message.Repeat.5Min", hash: 0x70c432ae3c170317) }
        static var messageRepeatBiweekly: String { Localization.translate(key: "Chat.Message.Repeat.Biweekly", hash: 0xc4d2bad787b660fe) }
        static var messageRepeatDaily: String { Localization.translate(key: "Chat.Message.Repeat.Daily", hash: 0xc01660e94a2f8dac) }
        static var messageRepeatEvery3Months: String { Localization.translate(key: "Chat.Message.Repeat.Every3Months", hash: 0x28186461d2d2c667) }
        static var messageRepeatEvery6Months: String { Localization.translate(key: "Chat.Message.Repeat.Every6Months", hash: 0x7edfc837fea9f511) }
        static var messageRepeatMonthly: String { Localization.translate(key: "Chat.Message.Repeat.Monthly", hash: 0x96470b99895512dd) }
        static var messageRepeatWeekly: String { Localization.translate(key: "Chat.Message.Repeat.Weekly", hash: 0x474cde5c4b522dbd) }
        static var messageRepeatYearly: String { Localization.translate(key: "Chat.Message.Repeat.Yearly", hash: 0x021a8f46a0151fd5) }
        static var messageSendMessage: String { Localization.translate(key: "Chat.Message.SendMessage", hash: 0xbc8b8b66778651ec) }
        static var messageSponsoredAdvertiser: String { Localization.translate(key: "Chat.Message.Sponsored.Advertiser", hash: 0x93fd26509053af14) }
        static var messageSponsoredWhat: String { Localization.translate(key: "Chat.Message.Sponsored.What", hash: 0x2fd9a6764019a60d) }
        static var messageTodoCompletePremium: String { Localization.translate(key: "Chat.Message.Todo.CompletePremium", hash: 0x2b1db2cc9b3b878e) }
        static var messageTodoEditForwardedError: String { Localization.translate(key: "Chat.Message.Todo.EditForwardedError", hash: 0xae5d6e7e3524ac80) }
        static func messageTodoEditRestrictedError(_ p1: String) -> String { Localization.translate(key: "Chat.Message.Todo.EditRestrictedError", hash: 0x11b5967cb2ae3e97, [p1]) }
        static var messageTodoTitleGroup: String { Localization.translate(key: "Chat.Message.Todo.Title.Group", hash: 0xe329d3c7cdafc218) }
        static var messageTodoTitleSingle: String { Localization.translate(key: "Chat.Message.Todo.Title.Single", hash: 0x7cd78fea8173740b) }
        static func messageTodoTotal(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Message.Todo.Total", hash: 0xfe11f44b99b7031b, [p1, p2]) }
        static var messageVia: String { Localization.translate(key: "Chat.Message.Via", hash: 0x58b8b8b6f2c3fd5c) }
        static var messageViewChannel: String { Localization.translate(key: "Chat.Message.ViewChannel", hash: 0x2902389c8afc342b) }
        static var messageViewGiftLink: String { Localization.translate(key: "Chat.Message.ViewGiftLink", hash: 0xafc99c03a13e3b30) }
        static var messageViewGroup: String { Localization.translate(key: "Chat.Message.ViewGroup", hash: 0x859998f2e553dd79) }
        static var monoforumUIAllTab: String { Localization.translate(key: "Chat.MonoforumUI.AllTab", hash: 0x2526c44106aa9004) }
        static var offThreadMessage: String { Localization.translate(key: "Chat.OffThreadMessage", hash: 0x4e16ee71f46e22b2) }
        static var openMessageNotExist: String { Localization.translate(key: "Chat.Open.MessageNotExist", hash: 0x7255546afa46b759) }
        static var payStarsConfirmCheckbox: String { Localization.translate(key: "Chat.PayStars.Confirm.Checkbox", hash: 0x11b83931343927c1) }
        static func payStarsConfirmMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Messages_other", pluralHashes: .init(zeroHolder: 0x629207e6915081d7, zero: 0x22d3cc6251fda0fe, one: 0xac89d8da21780f1d, two: 0xecee7bdc6cba67e1, few: 0x42a1a7ecc4eebf77, many: 0xc4af51fa2d9bb015, other: 0x545267dc2cf144bc), [p1]) }
        static func payStarsConfirmPay(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Pay_other", pluralHashes: .init(zeroHolder: 0x63a09e82e7fad64b, zero: 0xd961d1787fd3215d, one: 0x086116200d946ca9, two: 0xb3dfecdf80bb4344, few: 0x71cbe029d47cdff4, many: 0x974aa59c01805cca, other: 0x406c3b48d982c102), [p1]) }
        static func payStarsConfirmText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Text", hash: 0xd18683b82f8d00e0, [p1, p2, p3, p4]) }
        static var payStarsConfirmTitle: String { Localization.translate(key: "Chat.PayStars.Confirm.Title", hash: 0x536320ff3079073b) }
        static var pinnedDontShow: String { Localization.translate(key: "Chat.Pinned.DontShow", hash: 0xe5a9b422277f9cdd) }
        static func pinnedUnpinAll(_ p1: Int) -> String { Localization.translate(key: "Chat.Pinned.UnpinAll_other", pluralHashes: .init(zeroHolder: 0x89196916cd1428ae, zero: 0x003892bfbdf10a00, one: 0xb6e9ee5dac0fe376, two: 0xb046572bde062321, few: 0x6745423739756c1c, many: 0x96873405d1875be6, other: 0x6487d601f913e344), [p1]) }
        static var pollStop: String { Localization.translate(key: "Chat.Poll.Stop", hash: 0x8bf1eb236b942461) }
        static var pollStopConfirmHeader: String { Localization.translate(key: "Chat.Poll.Stop.Confirm.Header", hash: 0x144c3ad5a67ca059) }
        static var pollStopConfirmText: String { Localization.translate(key: "Chat.Poll.Stop.Confirm.Text", hash: 0x9ce3f4b9b2b7b97b) }
        static var pollSubmitVote: String { Localization.translate(key: "Chat.Poll.SubmitVote", hash: 0x948ac4781053948a) }
        static func pollTotalVotes1(_ p1: Int) -> String { Localization.translate(key: "Chat.Poll.TotalVotes1_other", pluralHashes: .init(zeroHolder: 0x83d06bd2d391b3ac, zero: 0x548c6899c5f6f8ff, one: 0xb8fdf71fe1f1735b, two: 0xa686a9826bbd5a16, few: 0x3da41b8df0c47972, many: 0x56e2df188c2f9de3, other: 0xe12fc76fa7187cf9), [p1]) }
        static var pollTotalVotesEmpty: String { Localization.translate(key: "Chat.Poll.TotalVotesEmpty", hash: 0xebb953e4eb652efe) }
        static var pollTotalVotesResultEmpty: String { Localization.translate(key: "Chat.Poll.TotalVotesResultEmpty", hash: 0xf643064dcb31b7a3) }
        static var pollUnvote: String { Localization.translate(key: "Chat.Poll.Unvote", hash: 0x15005abbea7dc73c) }
        static var proxySponsoredAlertHeader: String { Localization.translate(key: "Chat.ProxySponsored.AlertHeader", hash: 0xc3d57e92e6e464df) }
        static var proxySponsoredAlertSettings: String { Localization.translate(key: "Chat.ProxySponsored.AlertSettings", hash: 0x1b41fae308932c6b) }
        static var proxySponsoredAlertText: String { Localization.translate(key: "Chat.ProxySponsored.AlertText", hash: 0x031663db316249e8) }
        static var proxySponsoredCapDesc: String { Localization.translate(key: "Chat.ProxySponsored.CapDesc", hash: 0xd4b84582a8fe093b) }
        static var proxySponsoredCapTitle: String { Localization.translate(key: "Chat.ProxySponsored.CapTitle", hash: 0x6b1e3865c36c8147) }
        static func quickReplyMessageLimitReachedText(_ p1: Int) -> String { Localization.translate(key: "Chat.QuickReplyMessageLimitReachedText_other", pluralHashes: .init(zeroHolder: 0x3c20ef2c338099a6, zero: 0xa930ae4ff6aa0a14, one: 0xfcfe08b4a85bccda, two: 0xe6ae4fe868ded32c, few: 0x426789f9bde789d1, many: 0xc343cfe400baaebd, other: 0xcc8246691334fc9b), [p1]) }
        static var quizStop: String { Localization.translate(key: "Chat.Quiz.Stop", hash: 0x264e65ff3c53fe1d) }
        static var quizStopConfirmHeader: String { Localization.translate(key: "Chat.Quiz.Stop.Confirm.Header", hash: 0x854dfb5d56515364) }
        static var quizStopConfirmText: String { Localization.translate(key: "Chat.Quiz.Stop.Confirm.Text", hash: 0xcab59b6d8cc26b38) }
        static var quizTextType: String { Localization.translate(key: "Chat.Quiz.TextType", hash: 0xc053d8a4dd9f2e82) }
        static func quizTotalVotes(_ p1: Int) -> String { Localization.translate(key: "Chat.Quiz.TotalVotes_other", pluralHashes: .init(zeroHolder: 0x1da4a956bea0b5b7, zero: 0xf0121ae1c7cc257f, one: 0xaf03905d00a4d4e4, two: 0xe9ebf536d69d5533, few: 0xb6744416c800b485, many: 0xf04d533cf95523a9, other: 0xa2f4bb49eb31c138), [p1]) }
        static var quizTotalVotesEmpty: String { Localization.translate(key: "Chat.Quiz.TotalVotesEmpty", hash: 0x9942989c01db2368) }
        static var quizTotalVotesResultEmpty: String { Localization.translate(key: "Chat.Quiz.TotalVotesResultEmpty", hash: 0x1f7453c65848df33) }
        static var reactionContextAddLabel: String { Localization.translate(key: "Chat.Reaction.Context.AddLabel", hash: 0xfdbac37646ec30f9) }
        static var reactionContextEditTag: String { Localization.translate(key: "Chat.Reaction.Context.EditTag", hash: 0x838277b458b0f350) }
        static var reactionContextFilterByTag: String { Localization.translate(key: "Chat.Reaction.Context.FilterByTag", hash: 0x249bcd650aae45c3) }
        static var reactionContextRemoveTag: String { Localization.translate(key: "Chat.Reaction.Context.RemoveTag", hash: 0x5b563edfc7f1f53b) }
        static func reactionsDeleteAllFromPeerConfirm(_ p1: String) -> String { Localization.translate(key: "Chat.Reactions.DeleteAllFromPeerConfirm", hash: 0x08aa561c94b8e93f, [p1]) }
        static var recordingCancel: String { Localization.translate(key: "Chat.Recording.Cancel", hash: 0xd0287b771733e51a) }
        static var recordingTranscribeSwipe: String { Localization.translate(key: "Chat.Recording.Transcribe.Swipe", hash: 0xa3ca6ad7db0bda7d) }
        static var repliesDesc: String { Localization.translate(key: "Chat.Replies.Desc", hash: 0x741fb2f1c1da1bc6) }
        static var replyExpiredStoryError: String { Localization.translate(key: "Chat.Reply.ExpiredStory.Error", hash: 0x9a7622d6ccc8e7f2) }
        static func replyMessagePanelTitle(_ p1: String) -> String { Localization.translate(key: "Chat.ReplyMessagePanelTitle", hash: 0x804362abee88e3fe, [p1]) }
        static func replyQuotePanelTitle(_ p1: String) -> String { Localization.translate(key: "Chat.ReplyQuotePanelTitle", hash: 0x3497244807097a2d, [p1]) }
        static var richTextShowMore: String { Localization.translate(key: "Chat.RichText.ShowMore", hash: 0x50e1a5f1a9fced6f) }
        static func rowItemSharesCount(_ p1: Int) -> String { Localization.translate(key: "Chat.RowItem.SharesCount_other", pluralHashes: .init(zeroHolder: 0x58f9e36dc20680ef, zero: 0xef4df1f7da1ae2db, one: 0xa83834906b427d90, two: 0x58068f4471060315, few: 0x16a5086976c3d780, many: 0xfc93a90e0734fb7d, other: 0xf919370ff52bd0e6), [p1]) }
        static func rowItemViewsCount(_ p1: Int) -> String { Localization.translate(key: "Chat.RowItem.ViewsCount_other", pluralHashes: .init(zeroHolder: 0x974522ddf031be55, zero: 0xa741b01aed9b327d, one: 0x786ade5d62a501bf, two: 0x1908cc24d876af5a, few: 0x32ef93ea8c79f1ce, many: 0x528e16ada050c3a2, other: 0x4f62024389804438), [p1]) }
        static var scheduledInlineButtonError: String { Localization.translate(key: "Chat.Scheduled.InlineButton.Error", hash: 0xda60c5b3152443e8) }
        static func searchCount(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.SearchCount", hash: 0x6e3fddac3863ea42, [p1, p2]) }
        static var searchFrom: String { Localization.translate(key: "Chat.SearchFrom", hash: 0x99a196a4cefc6c79) }
        static var secretChat1Feature: String { Localization.translate(key: "Chat.SecretChat.1Feature", hash: 0x230da8e4eb22336b) }
        static var secretChat2Feature: String { Localization.translate(key: "Chat.SecretChat.2Feature", hash: 0x561c0321a23ee0df) }
        static var secretChat3Feature: String { Localization.translate(key: "Chat.SecretChat.3Feature", hash: 0xbf610428c2c099ee) }
        static var secretChat4Feature: String { Localization.translate(key: "Chat.SecretChat.4Feature", hash: 0x6e661a0a3c9f211b) }
        static var secretChatEmptyHeader: String { Localization.translate(key: "Chat.SecretChat.EmptyHeader", hash: 0xadb289aae24e3d9a) }
        static var secretChatPreviewHeader: String { Localization.translate(key: "Chat.SecretChat.Preview.Header", hash: 0xd348bff5d2cf8edd) }
        static var secretChatPreviewNO: String { Localization.translate(key: "Chat.SecretChat.Preview.NO", hash: 0x0eb11c0cf5c9bf72) }
        static var secretChatPreviewOK: String { Localization.translate(key: "Chat.SecretChat.Preview.OK", hash: 0x8c69de4eea5e2632) }
        static var secretChatPreviewText: String { Localization.translate(key: "Chat.SecretChat.Preview.Text", hash: 0x685a543282d04049) }
        static var sendAddToCalendar: String { Localization.translate(key: "Chat.Send.AddToCalendar", hash: 0x6ffba045371f0907) }
        static func sendAllowedContentText(_ p1: String) -> String { Localization.translate(key: "Chat.SendAllowedContentText", hash: 0x0c1b3842003e33c2, [p1]) }
        static var sendAllowedContentTypeFile: String { Localization.translate(key: "Chat.SendAllowedContentTypeFile", hash: 0x93f32cf3cb864b1f) }
        static var sendAllowedContentTypeMusic: String { Localization.translate(key: "Chat.SendAllowedContentTypeMusic", hash: 0x815c495f0479dd74) }
        static var sendAllowedContentTypePhoto: String { Localization.translate(key: "Chat.SendAllowedContentTypePhoto", hash: 0xa26407cf92fecda0) }
        static var sendAllowedContentTypeSticker: String { Localization.translate(key: "Chat.SendAllowedContentTypeSticker", hash: 0xc9bbd55a82b8d995) }
        static var sendAllowedContentTypeText: String { Localization.translate(key: "Chat.SendAllowedContentTypeText", hash: 0x98f2f64417c96e27) }
        static var sendAllowedContentTypeVideo: String { Localization.translate(key: "Chat.SendAllowedContentTypeVideo", hash: 0xf03052701c293d22) }
        static var sendAllowedContentTypeVideoMessage: String { Localization.translate(key: "Chat.SendAllowedContentTypeVideoMessage", hash: 0x7959112655aa0290) }
        static var sendAllowedContentTypeVoiceMessage: String { Localization.translate(key: "Chat.SendAllowedContentTypeVoiceMessage", hash: 0x39ec252358ed2c49) }
        static func sendAsChannel(_ p1: Int) -> String { Localization.translate(key: "Chat.SendAs.Channel_other", pluralHashes: .init(zeroHolder: 0xa3138eede78fd60f, zero: 0x8d9aac3c375353fb, one: 0x9821e71320dd0924, two: 0x4c2e5860c42e6552, few: 0x91ee40455f3a7d64, many: 0x547d914a0096ee98, other: 0xf2f3a0a4ff2864ab), [p1]) }
        static func sendAsGroup(_ p1: Int) -> String { Localization.translate(key: "Chat.SendAs.Group_other", pluralHashes: .init(zeroHolder: 0xca7029993fd2a502, zero: 0xf55f0e05752ffb10, one: 0x72bf07834e09cd69, two: 0x4fb5b0e5d2c493cd, few: 0x74fd276c91b24694, many: 0x75da70b62ce86c4e, other: 0xa588ce1c9cf887e2), [p1]) }
        static var sendAsHeader: String { Localization.translate(key: "Chat.SendAs.Header", hash: 0xd935198fa34dcbc8) }
        static var sendAsPersonalAccount: String { Localization.translate(key: "Chat.SendAs.PersonalAccount", hash: 0xe45ab4389d884b39) }
        static var sendJoinRequestInfo: String { Localization.translate(key: "Chat.SendJoinRequest.Info", hash: 0xbe135cb1ad6ff0c0) }
        static var sendJoinRequestTitle: String { Localization.translate(key: "Chat.SendJoinRequest.Title", hash: 0x3e8ddea15bbaa7dc) }
        static var sendMessageErrorFlood: String { Localization.translate(key: "Chat.SendMessageErrorFlood", hash: 0x559dcd13a4f4d47d) }
        static var sendMessageErrorGroupRestricted: String { Localization.translate(key: "Chat.SendMessageErrorGroupRestricted", hash: 0xbe406838ff0916c5) }
        static func sendMessageErrorNonPremiumForbidden(_ p1: String) -> String { Localization.translate(key: "Chat.SendMessageErrorNonPremiumForbidden", hash: 0x82149cec2662b144, [p1]) }
        static var sendMessageErrorTooFast: String { Localization.translate(key: "Chat.SendMessage.Error.TooFast", hash: 0xb51f0850250ed807) }
        static var sendMessageErrorTooMuchScheduled: String { Localization.translate(key: "Chat.SendMessageError.TooMuchScheduled", hash: 0xbee4cfe508f63623) }
        static var sendMessageSlowmodeError: String { Localization.translate(key: "Chat.SendMessageSlowmodeError", hash: 0xde2663fde5373615) }
        static var sendReactionRestricted: String { Localization.translate(key: "Chat.SendReactionRestricted", hash: 0x648e771b47f76083) }
        static var sendScheduledMessage: String { Localization.translate(key: "Chat.Send.ScheduledMessage", hash: 0xf6f884a5de399184) }
        static var sendSendWhenOnline: String { Localization.translate(key: "Chat.Send.SendWhenOnline", hash: 0xdb6ec8fdcbc6dae2) }
        static var sendSetReminder: String { Localization.translate(key: "Chat.Send.SetReminder", hash: 0xd859acfc45e52cb1) }
        static func sendVoicePrivacyError(_ p1: String) -> String { Localization.translate(key: "Chat.SendVoice.PrivacyError", hash: 0x0cc460c8560f6cf4, [p1]) }
        static var sendWithoutSound: String { Localization.translate(key: "Chat.Send.WithoutSound", hash: 0xa4e9d0ea67db6ab5) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var sensitiveContentConfirm: String { Localization.translate(key: "Chat.SensitiveContent.Confirm", hash: 0x1164ed2be26bc52f) }
        static var sensitiveContentConfirmOk: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Ok", hash: 0x1394715fc7b34a15) }
        static var sensitiveContentConfirmThird: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Third", hash: 0xe7fbe748f5ebf373) }
        static func serviceBirthdaySuggestedToOther(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Birthday.SuggestedToOther", hash: 0x7df1d2fffeb8a679, [p1]) }
        static func serviceBirthdaySuggestedToYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Birthday.SuggestedToYou", hash: 0x499b2ffc8528fb57, [p1]) }
        static func serviceBotPermissionAllowed(_ p1: String) -> String { Localization.translate(key: "Chat.Service.BotPermissionAllowed", hash: 0x57b41871c5ff6503, [p1]) }
        static var serviceBotWriteAllowed: String { Localization.translate(key: "Chat.Service.BotWriteAllowed", hash: 0x94fb95cd67cfd91f) }
        static var serviceCallCancelled: String { Localization.translate(key: "Chat.Service.Call.Cancelled", hash: 0x2bb8fa0e1e9f8080) }
        static var serviceCallMissed: String { Localization.translate(key: "Chat.Service.Call.Missed", hash: 0x88e1d69f16c6e822) }
        static var serviceCancelledGroupCall: String { Localization.translate(key: "Chat.Service.CancelledGroupCall", hash: 0x36193fc6415e35db) }
        static var serviceChannelDisabledTimer: String { Localization.translate(key: "Chat.Service.Channel.DisabledTimer", hash: 0x70bd162f9bde2bb5) }
        static var serviceChannelRemovedPhoto: String { Localization.translate(key: "Chat.Service.Channel.RemovedPhoto", hash: 0x83012964474d2a3a) }
        static func serviceChannelSetTimer(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Channel.SetTimer", hash: 0xb2f25f04bc1b1f36, [p1]) }
        static var serviceChannelUpdatedPhoto: String { Localization.translate(key: "Chat.Service.Channel.UpdatedPhoto", hash: 0xd0c9c71fcbc53135) }
        static func serviceChannelUpdatedTitle(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Channel.UpdatedTitle", hash: 0x42b2ee0847d38feb, [p1]) }
        static var serviceChannelUpdatedVideo: String { Localization.translate(key: "Chat.Service.Channel.UpdatedVideo", hash: 0xd687897e22c7293a) }
        static var serviceDeclinedGroupCall: String { Localization.translate(key: "Chat.Service.DeclinedGroupCall", hash: 0xc98da769055aed6c) }
        static func serviceDisabledTheme(_ p1: String) -> String { Localization.translate(key: "Chat.Service.DisabledTheme", hash: 0xd177c15ffce2bf89, [p1]) }
        static var serviceDisabledThemeYou: String { Localization.translate(key: "Chat.Service.DisabledTheme.You", hash: 0x03cd23d91c47663e) }
        static var serviceGiftBurnedHeader: String { Localization.translate(key: "Chat.Service.Gift.BurnedHeader", hash: 0x6f2d16182162fd0c) }
        static var serviceGiftRibbonBurned: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Burned", hash: 0xc252513dbb5fda8e) }
        static var serviceGiftRibbonGift: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Gift", hash: 0xfa0863e2e7a9e2c0) }
        static var serviceGiftRibbonSold: String { Localization.translate(key: "Chat.Service.Gift.Ribbon.Sold", hash: 0x9659cda53e4f434a) }
        static var serviceGiftUnpackIncoming: String { Localization.translate(key: "Chat.Service.GiftUnpack.Incoming", hash: 0x7d24d417535f590f) }
        static func serviceGiftUnpackOutgoing(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GiftUnpack.Outgoing", hash: 0x933e62fe051c76c3, [p1]) }
        static var serviceGiftView: String { Localization.translate(key: "Chat.Service.Gift.View", hash: 0x392ae5f189c7617e) }
        static func serviceGiveawayStarted(_ p1: String) -> String { Localization.translate(key: "Chat.Service.GiveawayStarted", hash: 0xc2f6baa3b4d7c8f7, [p1]) }
        static func serviceGiveawayStartedStars(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Chat.Service.GiveawayStarted.Stars_other", pluralHashes: .init(zeroHolder: 0x5a7fec16cc2eae84, zero: 0x214244211bc0d164, one: 0x207d77963656ad46, two: 0x0aade789d55f0cd3, few: 0xd2e7666ce497a733, many: 0x97cd75254e05a42a, other: 0x5c6d87c22ce3563c), [p1, p2]) }
        static func serviceGroupAddedMembers1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.AddedMembers1", hash: 0xb56645197f40a7c2, [p1, p2]) }
        static func serviceGroupAddedSelf(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.AddedSelf", hash: 0x41a60e4fd43b165b, [p1]) }
        static func serviceGroupCreated1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.Created1", hash: 0x17708bcf0052b6cc, [p1, p2]) }
        static var serviceGroupDisabledTimer: String { Localization.translate(key: "Chat.Service.Group.DisabledTimer", hash: 0x7f10dab9589f624a) }
        static func serviceGroupJoinedByLink(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.JoinedByLink", hash: 0x7a4166522450d05c, [p1]) }
        static var serviceGroupMigratedToSupergroup: String { Localization.translate(key: "Chat.Service.Group.MigratedToSupergroup", hash: 0x374208a53d657c71) }
        static func serviceGroupRemovedMembers1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.RemovedMembers1", hash: 0x337e45854933c551, [p1, p2]) }
        static func serviceGroupRemovedPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.RemovedPhoto", hash: 0x490b9350eaba66b1, [p1]) }
        static func serviceGroupRemovedSelf(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.RemovedSelf", hash: 0x97cce23d9ac7a805, [p1]) }
        static func serviceGroupSetTimer(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.SetTimer", hash: 0x6850f93320c0f90c, [p1]) }
        static func serviceGroupTookScreenshot(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TookScreenshot", hash: 0x289dc83b4a595448, [p1]) }
        static func serviceGroupTopicCreated(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicCreated", hash: 0xb6f40334cdfe61ac, [p1]) }
        static func serviceGroupTopicCreatedIcon(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicCreated.Icon", hash: 0x5fc6fe6831375c27, [p1, p2]) }
        static func serviceGroupTopicEditedHided(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Hided", hash: 0x6134e52ddadff09a, [p1]) }
        static func serviceGroupTopicEditedIcon(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Icon", hash: 0x0160fd653de76da4, [p1, p2]) }
        static func serviceGroupTopicEditedIconRemoved(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Icon.Removed", hash: 0xb094a1cc9c0476f8, [p1]) }
        static func serviceGroupTopicEditedMixed(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Mixed", hash: 0x927319c65429650e, [p1, p2, p3]) }
        static func serviceGroupTopicEditedPaused(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Paused", hash: 0x63a5396a665817d0, [p1]) }
        static func serviceGroupTopicEditedResumed(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Resumed", hash: 0x20052cb04a134fb5, [p1]) }
        static func serviceGroupTopicEditedTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Title", hash: 0x3e7c526049ca2823, [p1, p2]) }
        static func serviceGroupTopicEditedUnhided(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.Unhided", hash: 0x8e4704463c911338, [p1]) }
        static var serviceGroupTopicEditedYouHided: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Hided", hash: 0x2e4bd45d5eae5342) }
        static func serviceGroupTopicEditedYouIcon(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Icon", hash: 0xde41c5f591d809bc, [p1]) }
        static var serviceGroupTopicEditedYouIconRemoved: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Icon.Removed", hash: 0xf5e4449fd6c4f9e5) }
        static func serviceGroupTopicEditedYouMixed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Mixed", hash: 0x91d06cbf4e13700e, [p1, p2]) }
        static var serviceGroupTopicEditedYouPaused: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Paused", hash: 0x8dcdf0d3e8a71b1d) }
        static var serviceGroupTopicEditedYouResumed: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Resumed", hash: 0xd3be36971eaa3005) }
        static func serviceGroupTopicEditedYouTitle(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Title", hash: 0xead5e95b60190728, [p1]) }
        static var serviceGroupTopicEditedYouUnhided: String { Localization.translate(key: "Chat.Service.Group.TopicEdited.You.Unhided", hash: 0x9abae3077730c5f7) }
        static func serviceGroupUpdatedPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedPhoto", hash: 0x105d75ae0e33d5e3, [p1]) }
        static func serviceGroupUpdatedPinnedMessage1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedPinnedMessage1", hash: 0x1e7f98603d7db9f0, [p1, p2]) }
        static func serviceGroupUpdatedTitle1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedTitle1", hash: 0xd1fcd21e29f7159e, [p1, p2]) }
        static func serviceGroupUpdatedVideo(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Group.UpdatedVideo", hash: 0xc5aa3669d1f6b92c, [p1]) }
        static func serviceGroupsInCommon(_ p1: Int) -> String { Localization.translate(key: "Chat.Service.GroupsInCommon_other", pluralHashes: .init(zeroHolder: 0xfa96f57f42b91703, zero: 0xb7c1440942bda96f, one: 0x1951740bf38989b4, two: 0x0a8a6f8150c6fb74, few: 0x03e414968c32a5cf, many: 0x4c4785aa37689ae0, other: 0xc8dfface853f8d51), [p1]) }
        static var serviceIncomingGroupCall: String { Localization.translate(key: "Chat.Service.IncomingGroupCall", hash: 0x93daba7c3b17b4a4) }
        static var serviceItemBought: String { Localization.translate(key: "Chat.ServiceItem.Bought", hash: 0xe4e1685943a09e3f) }
        static func serviceItemBoughtViaProvider(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.BoughtViaProvider", hash: 0x2a7821d73c08e120, [p1, p2]) }
        static var serviceItemEncryptedComment: String { Localization.translate(key: "Chat.ServiceItem.EncryptedComment", hash: 0x3db98e73ca1ac9ac) }
        static func serviceItemGramTransfer(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.GramTransfer", hash: 0x1dba75873cbfd374, [p1, p2]) }
        static func serviceItemGramTransferFiat(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.GramTransferFiat", hash: 0x99908acaba334f6c, [p1]) }
        static func serviceItemGramTransferUnknown(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.GramTransferUnknown", hash: 0xccb99198375228b1, [p1]) }
        static func serviceItemGramTransferYou(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.GramTransferYou", hash: 0x2fcc2e551949257d, [p1, p2]) }
        static func serviceItemOfferAccepted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.OfferAccepted", hash: 0xdf70b80092934d6e, [p1, p2]) }
        static var serviceItemOffered: String { Localization.translate(key: "Chat.ServiceItem.Offered", hash: 0x69d77eb4d699b39d) }
        static func serviceItemOfferedAmount(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.OfferedAmount", hash: 0x3f6be97f6446906e, [p1]) }
        static func serviceItemOnChainGiftOffer(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.OnChainGiftOffer", hash: 0x755230f677b59c1a, [p1]) }
        static func serviceItemOnChainOffer(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.OnChainOffer", hash: 0x3ba5b30399d6b610, [p1, p2]) }
        static var serviceItemReview: String { Localization.translate(key: "Chat.ServiceItem.Review", hash: 0xf083b91b48977a3c) }
        static var serviceItemRibbonReceived: String { Localization.translate(key: "Chat.ServiceItem.RibbonReceived", hash: 0x9fff87737dfa6479) }
        static var serviceItemRibbonSent: String { Localization.translate(key: "Chat.ServiceItem.RibbonSent", hash: 0xaebeb9b0893cd550) }
        static var serviceItemUnknownUser: String { Localization.translate(key: "Chat.ServiceItem.UnknownUser", hash: 0xd5be430dc0226bf6) }
        static var serviceItemWalletRequest: String { Localization.translate(key: "Chat.ServiceItem.WalletRequest", hash: 0xd664338ec63311a5) }
        static var serviceItemWalletRequestAccepted: String { Localization.translate(key: "Chat.ServiceItem.WalletRequestAccepted", hash: 0x5e8b54ad221acab9) }
        static var serviceItemWalletRequestDeclined: String { Localization.translate(key: "Chat.ServiceItem.WalletRequestDeclined", hash: 0x7ae24e7420527893) }
        static func serviceItemWalletRequestFrom(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.WalletRequestFrom", hash: 0xfb469b7171280fa8, [p1]) }
        static func serviceItemWalletRequestFromAccepted(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.WalletRequestFromAccepted", hash: 0x9417091665e1eae3, [p1]) }
        static func serviceItemWalletRequestFromDeclined(_ p1: String) -> String { Localization.translate(key: "Chat.ServiceItem.WalletRequestFromDeclined", hash: 0xd46c58fc7496e8ce, [p1]) }
        static var serviceItemWalletUnavailable: String { Localization.translate(key: "Chat.ServiceItem.WalletUnavailable", hash: 0x0e974b9caa2d6ff2) }
        static var serviceItemWithdraw: String { Localization.translate(key: "Chat.ServiceItem.Withdraw", hash: 0xf5a4eff4fe60fcf2) }
        static func serviceItemYourOffer(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.ServiceItem.YourOffer", hash: 0x790e61d599b6caf4, [p1, p2]) }
        static var serviceMissedGroupCall: String { Localization.translate(key: "Chat.Service.MissedGroupCall", hash: 0xcc34e80dfb10cae0) }
        static var serviceNotOfficial: String { Localization.translate(key: "Chat.Service.NotOfficial", hash: 0x8675a75d7b172483) }
        static var serviceOfferAccept: String { Localization.translate(key: "Chat.Service.Offer.Accept", hash: 0xd3fba63c2b081db7) }
        static var serviceOfferAccepted: String { Localization.translate(key: "Chat.Service.Offer.Accepted", hash: 0x8e716567e01a9dca) }
        static func serviceOfferBoughtGift(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.BoughtGift", hash: 0xadfdf6846bbd06b5, [p1, p2, p3]) }
        static func serviceOfferConfirmSale(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.Service.Offer.ConfirmSale", hash: 0xe269cd0a004ef08d, [p1, p2, p3, p4]) }
        static var serviceOfferConfirmSaleOk: String { Localization.translate(key: "Chat.Service.Offer.ConfirmSaleOk", hash: 0xec7069a0056946d1) }
        static var serviceOfferExpired: String { Localization.translate(key: "Chat.Service.Offer.Expired", hash: 0x6d8c58b96f2832da) }
        static func serviceOfferExpiresIn(_ p1: String) -> String { Localization.translate(key: "Chat.Service.Offer.ExpiresIn", hash: 0x20dcaf2c80fb67f8, [p1]) }
        static func serviceOfferReceivedOffer(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.ReceivedOffer", hash: 0x16da61cfb2ae6d9f, [p1, p2, p3]) }
        static var serviceOfferReject: String { Localization.translate(key: "Chat.Service.Offer.Reject", hash: 0x6749738786d92804) }
        static var serviceOfferRejectConfirm: String { Localization.translate(key: "Chat.Service.Offer.RejectConfirm", hash: 0x4b94c1ffd2b44515) }
        static var serviceOfferRejected: String { Localization.translate(key: "Chat.Service.Offer.Rejected", hash: 0x11ae05746bbeb64e) }
        static func serviceOfferSentOffer(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.SentOffer", hash: 0x3e695cff5deba7e6, [p1, p2, p3]) }
        static func serviceOfferSoldGift(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Offer.SoldGift", hash: 0x3cf1d415c84cd9f4, [p1, p2, p3]) }
        static var serviceOutgoingGroupCall: String { Localization.translate(key: "Chat.Service.OutgoingGroupCall", hash: 0x6b047b678211db34) }
        static func servicePaymentSent1(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.PaymentSent1", hash: 0xb9508c682d14622c, [p1, p2, p3]) }
        static func servicePaymentSent1NoTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PaymentSent1NoTitle", hash: 0xb007093e1c16dd0b, [p1, p2]) }
        static func servicePaymentSentRecurringInit(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.PaymentSentRecurringInit", hash: 0x05521f055e6a5fa0, [p1, p2, p3]) }
        static func servicePaymentSentRecurringInitNoTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PaymentSentRecurringInitNoTitle", hash: 0x77f6d54a5cdd7d18, [p1, p2]) }
        static func servicePaymentSentRecurringUsed(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.PaymentSentRecurringUsed", hash: 0xff33be7bf5ce17e2, [p1, p2, p3]) }
        static func servicePaymentSentRecurringUsedNoTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PaymentSentRecurringUsedNoTitle", hash: 0x2dc4650d93fd0f97, [p1, p2]) }
        static func servicePeerJoinedTelegram(_ p1: String) -> String { Localization.translate(key: "Chat.Service.PeerJoinedTelegram", hash: 0x9b3cf1e6bcd1a3b9, [p1]) }
        static func servicePeerRequested(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PeerRequested", hash: 0x628476de2bfdbf94, [p1, p2]) }
        static func servicePeerRequestedMultiple(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PeerRequested.Multiple", hash: 0x162bde17ed6ed61b, [p1, p2]) }
        static func servicePremiumGiftSent(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.PremiumGift.Sent", hash: 0x9d11ff34e7c563c9, [p1, p2]) }
        static func servicePremiumGiftSentYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.PremiumGift.SentYou", hash: 0x0ef27e1b398e6910, [p1]) }
        static var servicePremiumUnknown: String { Localization.translate(key: "Chat.Service.Premium.Unknown", hash: 0xb3df64a10802f4cf) }
        static func serviceRefund(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Refund", hash: 0xd968e72676babadb, [p1, p2]) }
        static func serviceResale(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Resale", hash: 0xd895a837c434b528, [p1, p2, p3]) }
        static func serviceResaleYou(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.Resale.You", hash: 0x96a5d38ee47364b2, [p1, p2, p3]) }
        static func serviceResaleYouSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.Resale.You.Self", hash: 0xf35160e1acabd8e7, [p1, p2]) }
        static func serviceSecretChatDisabledTimer1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SecretChat.DisabledTimer1", hash: 0xd172322d07ce22b0, [p1]) }
        static var serviceSecretChatDisabledTimerSelf1: String { Localization.translate(key: "Chat.Service.SecretChat.DisabledTimer.Self1", hash: 0x5e293aa145be8114) }
        static func serviceSecretChatSetTimer1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SecretChat.SetTimer1", hash: 0xdd6bea236f77656d, [p1, p2]) }
        static func serviceSecretChatSetTimerSelf1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SecretChat.SetTimer.Self1", hash: 0x7a071d8755f3898e, [p1]) }
        static func serviceSecureIdAccessGranted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SecureId.AccessGranted", hash: 0x4af1612bdb2f7cd7, [p1, p2]) }
        static var serviceSendAnother: String { Localization.translate(key: "Chat.Service.SendAnother", hash: 0x58cc9f5854218b4b) }
        static func serviceSendGift(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SendGift", hash: 0x291034c199ef2856, [p1]) }
        static var serviceSetThemeButtonView: String { Localization.translate(key: "Chat.Service.SetTheme.Button.View", hash: 0xce03e89f8c7ba01f) }
        static func serviceStarGiftChannelSelt(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.Service.StarGift.ChannelSelt", hash: 0xce98654d4aeaf182, [p1, p2, p3]) }
        static func serviceStarGiftFor(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.For", hash: 0x822ea61748857479, [p1]) }
        static func serviceStarGiftFrom(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.From", hash: 0x61e7ec7f6113228a, [p1]) }
        static var serviceStarGiftRefunded: String { Localization.translate(key: "Chat.Service.StarGift.Refunded", hash: 0x85a3624d81a370eb) }
        static func serviceStarGiftSent(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.StarGift.Sent", hash: 0x478ecd29b067893d, [p1, p2]) }
        static func serviceStarGiftSentYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StarGift.SentYou", hash: 0xf105326a5519f0fa, [p1]) }
        static var serviceStoryExpiredMentionTextIncoming: String { Localization.translate(key: "Chat.Service.StoryExpiredMentionTextIncoming", hash: 0xed3bdef5ada6026b) }
        static func serviceStoryExpiredMentionTextOutgoing(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StoryExpiredMentionTextOutgoing", hash: 0xe99918de78bc2faf, [p1]) }
        static func serviceStoryMentioned(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StoryMentioned", hash: 0x574e059af17808fd, [p1]) }
        static func serviceStoryMentionedYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.StoryMentioned.You", hash: 0x69dac1e4184b607a, [p1]) }
        static func serviceSuggestPhotoInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPhoto.Info", hash: 0xcfb1f33b6f09a987, [p1]) }
        static func serviceSuggestPhotoInfoYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPhoto.Info.You", hash: 0xd47b1dfe91663119, [p1]) }
        static var serviceSuggestPostHeaderLabelPrice: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Label.Price", hash: 0x9f19bc8dd77f669d) }
        static var serviceSuggestPostHeaderLabelTime: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Label.Time", hash: 0x9a3e58e78bbc15c4) }
        static var serviceSuggestPostHeaderPriceFree: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Price.Free", hash: 0x9a24c930fbbcbb2a) }
        static var serviceSuggestPostHeaderTimeAnytime: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Time.Anytime", hash: 0x1f636be79bd98294) }
        static func serviceSuggestPostHeaderTitle(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Title", hash: 0xc705b597cc395f08, [p1]) }
        static var serviceSuggestPostHeaderTitleYou: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Title.You", hash: 0x7e2fe4ae82ed0187) }
        static var serviceSuggestPostRefundedDeleted: String { Localization.translate(key: "Chat.Service.SuggestPost.Refunded.Deleted", hash: 0x5c713cf673002778) }
        static var serviceSuggestPostRefundedOther: String { Localization.translate(key: "Chat.Service.SuggestPost.Refunded.Other", hash: 0xef97b1257bdac50c) }
        static var serviceSuggestPostRefundedUser: String { Localization.translate(key: "Chat.Service.SuggestPost.Refunded.User", hash: 0x8dbb58d16852e7a5) }
        static func serviceSuggestPostStatusChargeIncoming(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Charge.Incoming", hash: 0xd00866e3e026b591, [p1]) }
        static func serviceSuggestPostStatusChargeOutgoing(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Charge.Outgoing", hash: 0x491a20ff3cab2d42, [p1]) }
        static func serviceSuggestPostStatusPublishIncoming(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Publish.Incoming", hash: 0x75f1fadc97a57340, [p1, p2]) }
        static func serviceSuggestPostStatusPublishOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Publish.Outgoing", hash: 0x4c26ccfb757df265, [p1, p2]) }
        static func serviceSuggestPostStatusRefundCondition(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.RefundCondition", hash: 0x61fa8a0165639317, [p1]) }
        static func serviceSuggestPostStatusRejectedIncomingLowBalance(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Incoming.LowBalance", hash: 0x3586bbee744b912d, [p1]) }
        static func serviceSuggestPostStatusRejectedIncomingNoComment(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Incoming.NoComment", hash: 0x6fa72bfaf4f2a882, [p1]) }
        static func serviceSuggestPostStatusRejectedIncomingWithComment(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Incoming.WithComment", hash: 0xa4594750b7d4dead, [p1, p2]) }
        static var serviceSuggestPostStatusRejectedLowBalanceTitle: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.LowBalanceTitle", hash: 0x8d158a14d6d2db47) }
        static func serviceSuggestPostStatusRejectedOutgoingLowBalance(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Outgoing.LowBalance", hash: 0xcc50aac8d585f3b3, [p1]) }
        static var serviceSuggestPostStatusRejectedOutgoingNoComment: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Outgoing.NoComment", hash: 0x101f6f19f9e6329a) }
        static func serviceSuggestPostStatusRejectedOutgoingWithComment(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Outgoing.WithComment", hash: 0x1fd8ab230968da3c, [p1]) }
        static var serviceSuggestPostStatusRejectedTitle: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Rejected.Title", hash: 0xa33b455f798ee1aa) }
        static func serviceSuggestPostStatusReleaseIncoming(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Release.Incoming", hash: 0x6e4d909383b2c7a7, [p1]) }
        static func serviceSuggestPostStatusReleaseOutgoing(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Release.Outgoing", hash: 0x55ca003521fe66c0, [p1]) }
        static var serviceSuggestPostStatusTitle: String { Localization.translate(key: "Chat.Service.SuggestPost.Status.Title", hash: 0x9a0533f4b08d5d23) }
        static func serviceSuggestPostSuccessReceived(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Success.Received", hash: 0x5269c10fbf1c0775, [p1, p2]) }
        static func serviceSuggestedPhoto(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestedPhoto", hash: 0xbbb81e6292fdbfc0, [p1]) }
        static var serviceTodoAdded: String { Localization.translate(key: "Chat.Service.Todo.Added", hash: 0xe788db755ad8ccfe) }
        static var serviceTodoAddedMulti: String { Localization.translate(key: "Chat.Service.Todo.Added.Multi", hash: 0x20b187c71c8bb6c9) }
        static var serviceTodoAddedMultiYou: String { Localization.translate(key: "Chat.Service.Todo.Added.Multi.You", hash: 0x22aa80c5bdca8905) }
        static var serviceTodoAddedYou: String { Localization.translate(key: "Chat.Service.Todo.Added.You", hash: 0xa0009cde8885b069) }
        static var serviceTodoCompletePremium: String { Localization.translate(key: "Chat.Service.Todo.Complete.Premium", hash: 0xc2a31badacb1feb6) }
        static var serviceTodoMarkedDone: String { Localization.translate(key: "Chat.Service.Todo.Marked.Done", hash: 0x9ddfeefa8cdcc044) }
        static var serviceTodoMarkedDoneYou: String { Localization.translate(key: "Chat.Service.Todo.Marked.Done.You", hash: 0x07ca6a6a7d581e79) }
        static var serviceTodoMarkedUndone: String { Localization.translate(key: "Chat.Service.Todo.Marked.Undone", hash: 0x2472a53fe17e5188) }
        static var serviceTodoMarkedUndoneYou: String { Localization.translate(key: "Chat.Service.Todo.Marked.Undone.You", hash: 0x738168b8eb888550) }
        static var serviceTonGiftInfo: String { Localization.translate(key: "Chat.Service.TonGift.Info", hash: 0x9301d3efb8d3474a) }
        static func serviceUpdateTheme(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.UpdateTheme", hash: 0xa6934412c7566f2b, [p1, p2]) }
        static func serviceUpdateThemeYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.UpdateTheme.You", hash: 0x3af986b672a765a2, [p1]) }
        static func serviceVoiceChatFinished(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinished", hash: 0xfefedde035396779, [p1, p2]) }
        static func serviceVoiceChatFinishedChannel1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinished.Channel1", hash: 0x0b0fe80c092f1363, [p1]) }
        static func serviceVoiceChatFinishedYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatFinishedYou", hash: 0xe80dc4ae78f3438f, [p1]) }
        static func serviceVoiceChatInvitation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatInvitation", hash: 0x8843175075e90c5b, [p1, p2]) }
        static func serviceVoiceChatInvitationByYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatInvitationByYou", hash: 0x37dcb6687106081c, [p1]) }
        static func serviceVoiceChatInvitationForYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatInvitationForYou", hash: 0x82f4e583f5add027, [p1]) }
        static func serviceVoiceChatScheduled(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatScheduled", hash: 0xf709def071e69396, [p1, p2]) }
        static func serviceVoiceChatScheduledChannel1(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatScheduled.Channel1", hash: 0xa1eb93a84386427b, [p1]) }
        static func serviceVoiceChatScheduledYou(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatScheduledYou", hash: 0x6f2941edf9135e02, [p1]) }
        static func serviceVoiceChatStarted(_ p1: String) -> String { Localization.translate(key: "Chat.Service.VoiceChatStarted", hash: 0x20b1e526bf0b5134, [p1]) }
        static var serviceVoiceChatStartedChannel1: String { Localization.translate(key: "Chat.Service.VoiceChatStarted.Channel1", hash: 0xf27cb9fd8ceaf172) }
        static var serviceVoiceChatStartedYou: String { Localization.translate(key: "Chat.Service.VoiceChatStartedYou", hash: 0xd6483654d1993c97) }
        static func serviceWebData(_ p1: String) -> String { Localization.translate(key: "Chat.Service.WebData", hash: 0x44fe25867b0790f8, [p1]) }
        static var serviceYou: String { Localization.translate(key: "Chat.Service.You", hash: 0x0ddca19d7154a3e4) }
        static var serviceYouSuggestedPhoto: String { Localization.translate(key: "Chat.Service.YouSuggestedPhoto", hash: 0x95eeffe4f8e6f90f) }
        static var starsGiftButtonUnpack: String { Localization.translate(key: "Chat.StarsGift.Button.Unpack", hash: 0x8c4f5612a0918a0c) }
        static func starsGiftUpgradeOther(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.StarsGift.Upgrade.Other", hash: 0x60c45166d792cacc, [p1, p2, p3]) }
        static func starsGiftUpgradeSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.StarsGift.Upgrade.Self", hash: 0x3754bcf2824278e8, [p1, p2]) }
        static var stateHideOtherMessages: String { Localization.translate(key: "Chat.State.HideOtherMessages", hash: 0x97ae7afeafedf7c9) }
        static var stateShowOtherMessages: String { Localization.translate(key: "Chat.State.ShowOtherMessages", hash: 0x1e9bc27cfa5348f5) }
        static var suggestPostPublishAcceptTitle: String { Localization.translate(key: "Chat.SuggestPost.Publish.AcceptTitle", hash: 0x68599a7f1c7ed271) }
        static var suggestPostPublishActionNow: String { Localization.translate(key: "Chat.SuggestPost.Publish.ActionNow", hash: 0xeb9daf1b7a1f23e3) }
        static var suggestPostPublishConfirmButton: String { Localization.translate(key: "Chat.SuggestPost.Publish.ConfirmButton", hash: 0x34df73c3c045c153) }
        static var suggestPostPublishConfirmHeader: String { Localization.translate(key: "Chat.SuggestPost.Publish.ConfirmHeader", hash: 0x52d6f79ec2e49a13) }
        static func suggestPostPublishConfirmInfo(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Chat.SuggestPost.Publish.ConfirmInfo", hash: 0xf952baeadb31fc9d, [p1, p2, p3]) }
        static func suggestPostPublishConfirmInfoFree(_ p1: String) -> String { Localization.translate(key: "Chat.SuggestPost.Publish.ConfirmInfoFree", hash: 0x41dd24def3fab7a1, [p1]) }
        static func suggestPostPublishDateConfirm(_ p1: String) -> String { Localization.translate(key: "Chat.SuggestPost.Publish.DateConfirm", hash: 0x8557a772542fb0a5, [p1]) }
        static func suggestPostPublishInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.SuggestPost.Publish.Info", hash: 0x98639fd4bc2f5988, [p1, p2]) }
        static var suggestPostPublishInfoFree: String { Localization.translate(key: "Chat.SuggestPost.Publish.InfoFree", hash: 0x0916318bfc082407) }
        static func themeOtherSet(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Chat.Theme.OtherSet", hash: 0xad3e2bc31cbc5c51, [p1, p2]) }
        static func themeSelfSet(_ p1: String) -> String { Localization.translate(key: "Chat.Theme.SelfSet", hash: 0x132dd3b04068991d, [p1]) }
        static func titleChats(_ p1: Int) -> String { Localization.translate(key: "Chat.Title.Chats_other", pluralHashes: .init(zeroHolder: 0x6ed9cdf1df6233df, zero: 0xe5dc8cdd7b3abe36, one: 0xd5f48cb6fbb7568c, two: 0x30b9220f2abe25fc, few: 0x7c5d5fbf171eef32, many: 0xa705442988e5c236, other: 0xeff8d6a9a9b09bff), [p1]) }
        static func titleComments(_ p1: Int) -> String { Localization.translate(key: "Chat.Title.Comments_other", pluralHashes: .init(zeroHolder: 0xbab892fd0567c2a0, zero: 0xe0bd080b2b1790f9, one: 0x561758d3afc036e3, two: 0x0bc554f3330408f3, few: 0x6672ca1524771304, many: 0xb4e9a6aff5447b2d, other: 0x05445d86346f55f8), [p1]) }
        static var titleDiscussion: String { Localization.translate(key: "Chat.Title.Discussion", hash: 0xe3416a3b3fd1058a) }
        static func titlePinnedMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.Title.PinnedMessages_other", pluralHashes: .init(zeroHolder: 0x76251423b9b91f06, zero: 0x1f03674f34b9e1f1, one: 0x482a6d030e1345c6, two: 0x7caee766efda6264, few: 0x2f6a324818271867, many: 0xbba8597901fd88b7, other: 0x8cc0dfd73330640f), [p1]) }
        static var titleReminder: String { Localization.translate(key: "Chat.Title.Reminder", hash: 0x997825f164e80138) }
        static func titleReplies(_ p1: Int) -> String { Localization.translate(key: "Chat.Title.Replies_other", pluralHashes: .init(zeroHolder: 0x8deb0af4e8af84a2, zero: 0x68e8d4ae87bac572, one: 0x9b3b163a66bd0dd6, two: 0x30691c2dbb8a7c56, few: 0xa8b1a0a28ffc339e, many: 0x880510dbc148f76b, other: 0x7473d915198eecf1), [p1]) }
        static var titleScheduledMessages: String { Localization.translate(key: "Chat.Title.ScheduledMessages", hash: 0xcc7837b3858e45d5) }
        static func titleTopic(_ p1: Int) -> String { Localization.translate(key: "Chat.Title.Topic_other", pluralHashes: .init(zeroHolder: 0xf58648d367ebc4f7, zero: 0x1ef21458f9cc4099, one: 0xb902d37bc4f10139, two: 0xf2ce9bebb1e7ff12, few: 0xf42dc837e425e846, many: 0x8f1f93c6eeb07861, other: 0x067e1ca1f9ef8fdd), [p1]) }
        static var toastQuoteChatUnavailbalePrivateChannel: String { Localization.translate(key: "Chat.ToastQuoteChatUnavailbalePrivateChannel", hash: 0x7b983ededc0b3b94) }
        static var toastQuoteChatUnavailbalePrivateChat: String { Localization.translate(key: "Chat.ToastQuoteChatUnavailbalePrivateChat", hash: 0x0faa3de39675bd71) }
        static var toastQuoteChatUnavailbalePrivateGroup: String { Localization.translate(key: "Chat.ToastQuoteChatUnavailbalePrivateGroup", hash: 0xc3f0ecfa605766c5) }
        static var tooltipHiddenForwardName: String { Localization.translate(key: "Chat.Tooltip.HiddenForwardName", hash: 0xb19ef4a47466b5a0) }
        static var topicHeaderEmpty: String { Localization.translate(key: "Chat.TopicHeader.Empty", hash: 0x8aae8cb39e702396) }
        static var topicHeaderFull: String { Localization.translate(key: "Chat.TopicHeader.Full", hash: 0xfb8632f36b2edf50) }
        static var transcriptionCancel: String { Localization.translate(key: "Chat.Transcription.Cancel", hash: 0xbaf469ea16e1d297) }
        static func translateMenuDoNotTranslate(_ p1: String) -> String { Localization.translate(key: "Chat.Translate.Menu.DoNotTranslate", hash: 0x3b62e74bfc7dd9c0, [p1]) }
        static var translateMenuHide: String { Localization.translate(key: "Chat.Translate.Menu.Hide", hash: 0x8374a3350f503976) }
        static var translateMenuHideBotTooltip: String { Localization.translate(key: "Chat.Translate.Menu.Hide.Bot.Tooltip", hash: 0x4a7ac491588ac700) }
        static var translateMenuHideChannelTooltip: String { Localization.translate(key: "Chat.Translate.Menu.Hide.Channel.Tooltip", hash: 0x324a125df21af61b) }
        static var translateMenuHideGroupTooltip: String { Localization.translate(key: "Chat.Translate.Menu.Hide.Group.Tooltip", hash: 0x9439465f3a9d35a1) }
        static var translateMenuHideUserTooltip: String { Localization.translate(key: "Chat.Translate.Menu.Hide.User.Tooltip", hash: 0x7da46da2df5557f0) }
        static var translateMenuTo: String { Localization.translate(key: "Chat.Translate.Menu.To", hash: 0x3cbf67dba539d06f) }
        static var translateShowOriginal: String { Localization.translate(key: "Chat.Translate.ShowOriginal", hash: 0xf07a717ceb64f12b) }
        static func translateTo(_ p1: String) -> String { Localization.translate(key: "Chat.Translate.To", hash: 0x024b2aa16872b0b9, [p1]) }
        static var translationPoweredByCocoon: String { Localization.translate(key: "Chat.TranslationPoweredByCocoon", hash: 0xaf86278a352ebe60) }
        static func unpinAllMessagesConfirmation(_ p1: Int) -> String { Localization.translate(key: "Chat.UnpinAllMessagesConfirmation_other", pluralHashes: .init(zeroHolder: 0x811ff4e1b0663f79, zero: 0xaa172c4f6173b1bc, one: 0xc118c84a4f3fa86a, two: 0x335f77b8afbcc0c3, few: 0x9174c548aa04ca3f, many: 0x1f8a1e9dbc308eb5, other: 0x2f2e15210e1b2026), [p1]) }
        static var unsupportedMessageInfo: String { Localization.translate(key: "Chat.Unsupported.MessageInfo", hash: 0xf4ca99e93f0b826e) }
        static var unsupportedMessageTitle: String { Localization.translate(key: "Chat.Unsupported.MessageTitle", hash: 0x0dbaef7392f4dbea) }
        static var unsupportedUpdate: String { Localization.translate(key: "Chat.Unsupported.Update", hash: 0x12b5c985e0d3a88f) }
        static func uploadLimitText(_ p1: Int) -> String { Localization.translate(key: "Chat.UploadLimit.Text_other", pluralHashes: .init(zeroHolder: 0x0fc3d248eb3d6294, zero: 0x48f0f5f5e5e6c7f0, one: 0xfef5762f774c85f2, two: 0x4cd0dbf99d035a04, few: 0xd0c784592d60a850, many: 0xa055dce2c8568114, other: 0x195055014d396a44), [p1]) }
        static var uploadLimitTitle: String { Localization.translate(key: "Chat.UploadLimit.Title", hash: 0x15f80af307c9e819) }
        static var videoCallIncoming: String { Localization.translate(key: "Chat.VideoCall.Incoming", hash: 0xfe06b79f376b83c3) }
        static var videoCallOutgoing: String { Localization.translate(key: "Chat.VideoCall.Outgoing", hash: 0xcbc80aba453370b7) }
        static var videoProccessingContext: String { Localization.translate(key: "Chat.VideoProccessing.Context", hash: 0x23887df607d680c4) }
        static var videoProccessingImproving: String { Localization.translate(key: "Chat.VideoProccessing.Improving", hash: 0xc035807fcc29b0a3) }
        static var videoProccessingImprovingInfo: String { Localization.translate(key: "Chat.VideoProccessing.Improving.Info", hash: 0xe19f32d5a11660e7) }
        static var videoProccessingImprovingInfoForward: String { Localization.translate(key: "Chat.VideoProccessing.Improving.Info.Forward", hash: 0x618100488bde54db) }
        static func videoProccessingMessageTime(_ p1: String) -> String { Localization.translate(key: "Chat.VideoProccessing.MessageTime", hash: 0x84168f3ca7b6ca16, [p1]) }
        static var videoProccessingPublished: String { Localization.translate(key: "Chat.VideoProccessing.Published", hash: 0x85d33086a9c0226a) }
        static var videoProccessingPublishedView: String { Localization.translate(key: "Chat.VideoProccessing.Published.View", hash: 0xeab95083c6b835bf) }
        static var videoProccessingSendNowHeader: String { Localization.translate(key: "Chat.VideoProccessing.SendNow.Header", hash: 0xb004ab3eecce2c7f) }
        static var videoProccessingSendNowInfo: String { Localization.translate(key: "Chat.VideoProccessing.SendNow.Info", hash: 0x171b127310fd534c) }
        static var videoProccessingSendNowOK: String { Localization.translate(key: "Chat.VideoProccessing.SendNow.OK", hash: 0x796e84db210860ec) }
        static var videoProccessingTooltip: String { Localization.translate(key: "Chat.VideoProccessing.Tooltip", hash: 0x692b69d6f67f4fe6) }
        static var viewBackground: String { Localization.translate(key: "Chat.ViewBackground", hash: 0x345c1930b6b61cfd) }
        static var viewCollectible: String { Localization.translate(key: "Chat.ViewCollectible", hash: 0x4f275f59780159fa) }
        static var viewContact: String { Localization.translate(key: "Chat.ViewContact", hash: 0x2635fdb26b513b55) }
        static var voiceChatJoinLinkUnavailable: String { Localization.translate(key: "Chat.VoiceChat.JoinLink.Unavailable", hash: 0x83fc141928435204) }
        static var voiceSingleClose: String { Localization.translate(key: "Chat.Voice.Single.Close", hash: 0x7895e5505a07b4cc) }
        static var voiceSingleDeleteAndClose: String { Localization.translate(key: "Chat.Voice.Single.DeleteAndClose", hash: 0x237089e7899143ed) }
        static var voiceTransribeError: String { Localization.translate(key: "Chat.Voice.Transribe.Error", hash: 0x8e9676d5a2f58301) }
        static func webpageMediaCount1(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.Webpage.MediaCount1", hash: 0x9376edfb9abe5dc5, [p1, p2]) }
        static var widgetInstall: String { Localization.translate(key: "Chat.Widget.Install", hash: 0x4a4025dbdd6542e8) }
        static var wpAuctionUpcoming: String { Localization.translate(key: "Chat.WP.Auction.Upcoming", hash: 0x77c0a8886137795e) }
        static var wpBackgroundTitle: String { Localization.translate(key: "Chat.WP.BackgroundTitle", hash: 0x79cd2c97b0d88a2e) }
        static var wpVoiceChatTitle: String { Localization.translate(key: "Chat.WP.VoiceChatTitle", hash: 0xbf704ccb690a060a) }
    }

    enum chatAudio {
        static var fileTranscriptionFailed: String { Localization.translate(key: "ChatAudio.FileTranscription.Failed", hash: 0xa734903cb31c60d4) }
        static var fileTranscriptionInvalidAudio: String { Localization.translate(key: "ChatAudio.FileTranscription.InvalidAudio", hash: 0xfcc64328722a33a8) }
        static func fileTranscriptionLimitExceeded(_ p1: Int) -> String { Localization.translate(key: "ChatAudio.FileTranscription.LimitExceeded_other", pluralHashes: .init(zeroHolder: 0x206299a02abe0ae9, zero: 0x0edb0feec4b7a9a4, one: 0x15866061a6f2660f, two: 0x86392b8d66f97481, few: 0xd54c69ad85fbbb6c, many: 0xc9a9047a7c5601a7, other: 0x843a7bef33f8667a), [p1]) }
        static var fileTranscriptionPremiumRequired: String { Localization.translate(key: "ChatAudio.FileTranscription.PremiumRequired", hash: 0x44efdba4123a7854) }
        static var fileTranscriptionTooBig: String { Localization.translate(key: "ChatAudio.FileTranscription.TooBig", hash: 0x2f31e6fc56e559ec) }
        static var fileTranscriptionTooLong: String { Localization.translate(key: "ChatAudio.FileTranscription.TooLong", hash: 0x2250950f59cfa342) }
    }

    enum chatEmpty {
        static func businessIntroHow(_ p1: String) -> String { Localization.translate(key: "ChatEmpty.BusinessIntro.How", hash: 0x0d56f310a6b8ea29, [p1]) }
        static var businessLinkText: String { Localization.translate(key: "ChatEmpty.BusinessLink.Text", hash: 0xcb9cdfd6f52f30ae) }
        static var businessLinkTitle: String { Localization.translate(key: "ChatEmpty.BusinessLink.Title", hash: 0x38c6f23c4f23f8ae) }
        static var managedBotEditInfo: String { Localization.translate(key: "ChatEmpty.ManagedBot.EditInfo", hash: 0x2b05626f8776d7c2) }
        static var managedBotHere: String { Localization.translate(key: "ChatEmpty.ManagedBot.Here", hash: 0x5a00aff700fd630d) }
        static var managedBotIsReady: String { Localization.translate(key: "ChatEmpty.ManagedBot.IsReady", hash: 0x469b619d35b2495c) }
        static var managedBotStart: String { Localization.translate(key: "ChatEmpty.ManagedBot.Start", hash: 0xb2882604c60f8e2b) }
        static var managedBotTap: String { Localization.translate(key: "ChatEmpty.ManagedBot.Tap", hash: 0x56d9f6d3edf47fc5) }
        static var managedBotTestInfo: String { Localization.translate(key: "ChatEmpty.ManagedBot.TestInfo", hash: 0x623eea9eda6a90f6) }
        static var savedMessages: String { Localization.translate(key: "ChatEmpty.SavedMessages", hash: 0x0aa444282e48c9a9) }
        static var topic: String { Localization.translate(key: "ChatEmpty.Topic", hash: 0xd84831e790002d7c) }
        static var userInfoCommonGroups: String { Localization.translate(key: "ChatEmpty.UserInfo.CommonGroups", hash: 0x5e2d3a462ed657ad) }
        static var userInfoPhoneNumber: String { Localization.translate(key: "ChatEmpty.UserInfo.PhoneNumber", hash: 0xcdb4086fd12306ed) }
        static var userInfoRegistration: String { Localization.translate(key: "ChatEmpty.UserInfo.Registration", hash: 0xf8096826e74f5594) }
    }

    enum chatGift {
        static func infoFromGiveAway(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatGift.Info.FromGiveAway", hash: 0xab3e0fbb250c3ee4, [p1, p2]) }
        static func infoGiveawayStars(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatGift.Info.GiveawayStars_other", pluralHashes: .init(zeroHolder: 0xd9a803d6c2ec1bac, zero: 0xec5ce7a57b45cba3, one: 0xaca432478a0e3a7f, two: 0x48146facd88fb136, few: 0xfc93b9fc67fa1ea5, many: 0x8f13da4034424855, other: 0x83e24d24e559dd79), [p1, p2, p3]) }
        static func infoUnclaimed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatGift.Info.Unclaimed", hash: 0x42f06b1e9227a9d1, [p1, p2]) }
        static func infoUnclaimedGift(_ p1: String) -> String { Localization.translate(key: "ChatGift.Info.Unclaimed.Gift", hash: 0x1a319e4ccb4ef8d1, [p1]) }
        static func infoUnclaimedGiftYou(_ p1: String) -> String { Localization.translate(key: "ChatGift.Info.Unclaimed.Gift.You", hash: 0x5e8edba98abec086, [p1]) }
        static var titleClaimed: String { Localization.translate(key: "ChatGift.Title.Claimed", hash: 0xb193337f3931ef52) }
        static var titleGift: String { Localization.translate(key: "ChatGift.Title.Gift", hash: 0x9924c1dee7eb552e) }
        static var titleUnclaimed: String { Localization.translate(key: "ChatGift.Title.Unclaimed", hash: 0x1fb2619408a522a9) }
    }

    enum chatHTML {
        static var rowItemNetworkWarning: String { Localization.translate(key: "ChatHTML.RowItem.NetworkWarning", hash: 0x9a11646750f4843a) }
    }

    enum chatHeader {
        static var controllerSetProfilePhoto: String { Localization.translate(key: "ChatHeader.Controller.SetProfilePhoto", hash: 0xa5a59ca81fe2e1a4) }
        static var restartTopic: String { Localization.translate(key: "ChatHeader.RestartTopic", hash: 0x63436b6ac294e1de) }
        static var searchAddTags: String { Localization.translate(key: "ChatHeader.Search.AddTags", hash: 0xc49f179643eab8b6) }
        static var searchAddTagsSecond: String { Localization.translate(key: "ChatHeader.Search.AddTags.Second", hash: 0x4e58ba1c457a2778) }
        static var tone: String { Localization.translate(key: "ChatHeader.Tone", hash: 0xfd3b6a1cbaf6bcb8) }
        static var toneCasual: String { Localization.translate(key: "ChatHeader.Tone.Casual", hash: 0xcd31a00ad6ddfa70) }
        static var toneFormal: String { Localization.translate(key: "ChatHeader.Tone.Formal", hash: 0x1e59fb6587d36ece) }
        static var toneNeutral: String { Localization.translate(key: "ChatHeader.Tone.Neutral", hash: 0x5129f6dde62bcad1) }
    }

    enum chatInput {
        static var attachViewMoney: String { Localization.translate(key: "ChatInput.AttachView.Money", hash: 0x853b4e265d788eb8) }
        static var businessAway: String { Localization.translate(key: "ChatInput.Business.Away", hash: 0xf933bdfcb72ee89a) }
        static var businessGreeting: String { Localization.translate(key: "ChatInput.Business.Greeting", hash: 0x283bd8fb156f5641) }
        static var businessLink: String { Localization.translate(key: "ChatInput.Business.Link", hash: 0x5258c9d200f10016) }
        static var businessQuickReply: String { Localization.translate(key: "ChatInput.Business.QuickReply", hash: 0x85c4822c91c40b1e) }
        static var editLinkAboveTheMessage: String { Localization.translate(key: "ChatInput.EditLink.AboveTheMessage", hash: 0xa52b9559070d99ee) }
        static var editLinkBelowTheMessage: String { Localization.translate(key: "ChatInput.EditLink.BelowTheMessage", hash: 0x31f96c0dcc6e637d) }
        static var editLinkLargerMedia: String { Localization.translate(key: "ChatInput.EditLink.LargerMedia", hash: 0xbb1edc4960874b8f) }
        static var editLinkRemovePreview: String { Localization.translate(key: "ChatInput.EditLink.RemovePreview", hash: 0xf784fd2d3459363b) }
        static var editLinkSmallerMedia: String { Localization.translate(key: "ChatInput.EditLink.SmallerMedia", hash: 0xd7bee6538fa78a01) }
        static var emptyMessageError: String { Localization.translate(key: "ChatInput.EmptyMessageError", hash: 0x58d40e89590ac32b) }
        static var openChat: String { Localization.translate(key: "ChatInput.OpenChat", hash: 0xa73f4b53b539659f) }
        static var recordingViewClickToEdit: String { Localization.translate(key: "ChatInput.RecordingView.ClickToEdit", hash: 0xea2a0b46cca9b284) }
        static var recordingViewResume: String { Localization.translate(key: "ChatInput.RecordingView.Resume", hash: 0x6dbc3ef69b2b897c) }
        static var recordingViewResumeDiscardTrimmed: String { Localization.translate(key: "ChatInput.RecordingView.ResumeDiscardTrimmed", hash: 0xfbb6c9a66419be08) }
        static var replyReplyToAnother: String { Localization.translate(key: "ChatInput.Reply.ReplyToAnother", hash: 0xbd74369a37267f68) }
    }

    enum chatInputAccessory {
        static var hideSenderPremium: String { Localization.translate(key: "ChatInputAccessory.HideSenderPremium", hash: 0xf7d0524336653ab6) }
    }

    enum chatList {
        static var contextDelete: String { Localization.translate(key: "ChatList.Context.Delete", hash: 0xfcb8261c09f653b4) }
        static var contextDeleteAndExit: String { Localization.translate(key: "ChatList.Context.DeleteAndExit", hash: 0x1ec5033ec8b09a25) }
        static var contextDeleteChat: String { Localization.translate(key: "ChatList.Context.DeleteChat", hash: 0x92651ac8262c806b) }
        static var contextLeaveChannel: String { Localization.translate(key: "ChatList.Context.LeaveChannel", hash: 0xfc4d141a7d5ae552) }
        static var contextLeaveGroup: String { Localization.translate(key: "ChatList.Context.LeaveGroup", hash: 0x98ab713aa319f07e) }
        static var contextMaskAsRead: String { Localization.translate(key: "ChatList.Context.MaskAsRead", hash: 0xfdfeeb2037aa0391) }
        static var contextMute: String { Localization.translate(key: "ChatList.Context.Mute", hash: 0xbbe7c0116b638bd0) }
        static var contextPause: String { Localization.translate(key: "ChatList.Context.Pause", hash: 0xa697033789a457a5) }
        static var contextPin: String { Localization.translate(key: "ChatList.Context.Pin", hash: 0xa6c9afe024ff50e6) }
        static func contextPinErrorTopics(_ p1: Int) -> String { Localization.translate(key: "ChatList.Context.PinError.Topics_other", pluralHashes: .init(zeroHolder: 0x9ce3e3c9624fe9e7, zero: 0x3b6b6c697ecbf578, one: 0x056e8437cc46edb3, two: 0x645e9acd58453eb2, few: 0x8339854eac376077, many: 0x5c44b848fb87a799, other: 0xd90dec4b3448d6cc), [p1]) }
        static var contextStart: String { Localization.translate(key: "ChatList.Context.Start", hash: 0xaf7aa0b0d754cb40) }
        static var contextUnmute: String { Localization.translate(key: "ChatList.Context.Unmute", hash: 0x532aefe523b7a080) }
        static var contextUnpin: String { Localization.translate(key: "ChatList.Context.Unpin", hash: 0xc341becbcf34818c) }
        static var mute1Day: String { Localization.translate(key: "ChatList.Mute.1Day", hash: 0x4d8640640478cfff) }
        static var mute1Hour: String { Localization.translate(key: "ChatList.Mute.1Hour", hash: 0x556a830e14bf4377) }
        static var mute3Days: String { Localization.translate(key: "ChatList.Mute.3Days", hash: 0x95a8812a9f43d8a8) }
        static var mute4Hours: String { Localization.translate(key: "ChatList.Mute.4Hours", hash: 0xd054e33702461998) }
        static var mute8Hours: String { Localization.translate(key: "ChatList.Mute.8Hours", hash: 0x3d3653742a51ccfa) }
        static var muteForever: String { Localization.translate(key: "ChatList.Mute.Forever", hash: 0x45816c4e8af4292a) }
        static var searchPlaceholder: String { Localization.translate(key: "ChatList.Search.Placeholder", hash: 0xa1a132d3dcaff0d4) }
        static var serviceCallCancelled: String { Localization.translate(key: "ChatList.Service.Call.Cancelled", hash: 0x540c1edb14f8ab62) }
        static func serviceCallIncoming(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.Call.incoming", hash: 0xa2cd69534286666a, [p1]) }
        static var serviceCallMissed: String { Localization.translate(key: "ChatList.Service.Call.Missed", hash: 0x3aec3b66779c66ab) }
        static func serviceCallOutgoing(_ p1: String) -> String { Localization.translate(key: "ChatList.Service.Call.outgoing", hash: 0x8345d5bde7718ae8, [p1]) }
        static func serviceGameScored1(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ChatList.Service.GameScored1_other", pluralHashes: .init(zeroHolder: 0xca4ca331cdc92e84, zero: 0xb746ac63cadd9ad0, one: 0xaca5783821e69bf5, two: 0xb202489d13bbfbc6, few: 0x5a88c3bccad86286, many: 0x4f6960d31b25aaeb, other: 0x2a7a404f8029f059), [p1, p2]) }
        static var topicsTag: String { Localization.translate(key: "ChatList.TopicsTag", hash: 0x961341f369db75b3) }
    }

    enum chatMenu {
        static func addedBy(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatMenu.AddedBy", hash: 0x78d3643f6a0bd8df, [p1, p2]) }
        static var addedByYou: String { Localization.translate(key: "ChatMenu.AddedByYou", hash: 0x2a40333f25f11e1e) }
        static var deleteOption: String { Localization.translate(key: "ChatMenu.DeleteOption", hash: 0x6a0506e88446fc77) }
        static var replyToOption: String { Localization.translate(key: "ChatMenu.ReplyToOption", hash: 0x0143a6024ca826bf) }
    }

    enum chatMessage {
        static var boostChannel: String { Localization.translate(key: "ChatMessage.BoostChannel", hash: 0x55e0df1461d27b85) }
        static var openApp: String { Localization.translate(key: "ChatMessage.OpenApp", hash: 0xe3db116407fde055) }
        static var recommendedTitle: String { Localization.translate(key: "ChatMessage.Recommended.Title", hash: 0x2fd16253e9852d11) }
        static var sponsoredAbout: String { Localization.translate(key: "ChatMessage.Sponsored.About", hash: 0x216c4f0fbdf5db84) }
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Title", hash: 0xbd9ba36a8e791013) }
        static var viewChatList: String { Localization.translate(key: "ChatMessage.ViewChatList", hash: 0x53ea5e31537d5648) }
    }

    enum chatMessageMenu {
        static func sentAt(_ p1: String) -> String { Localization.translate(key: "ChatMessageMenu.SentAt", hash: 0x9962bd4c67bdcb1b, [p1]) }
    }

    enum chatMessageMenuItems {
        static var andJoiner: String { Localization.translate(key: "ChatMessageMenuItems.AndJoiner", hash: 0xc54d72fa81d609f0) }
        static var onlyOldSubscribersCanVote: String { Localization.translate(key: "ChatMessageMenuItems.OnlyOldSubscribersCanVote", hash: 0xce3ed74195f142c0) }
        static func onlySubscribersOfCanVote(_ p1: String) -> String { Localization.translate(key: "ChatMessageMenuItems.OnlySubscribersOfCanVote", hash: 0xc6562bce6efaa514, [p1]) }
        static func onlyUsersFromCountriesCanVote(_ p1: String) -> String { Localization.translate(key: "ChatMessageMenuItems.OnlyUsersFromCountriesCanVote", hash: 0x79be1aa8a901e840, [p1]) }
        static var viewStats: String { Localization.translate(key: "ChatMessageMenuItems.ViewStats", hash: 0x0e40c00764a2539b) }
    }

    enum chatMonoforum {
        static var newChat: String { Localization.translate(key: "ChatMonoforum.NewChat", hash: 0x1c0be3da6c7c272c) }
    }

    enum chatPoll {
        static var addOption: String { Localization.translate(key: "ChatPoll.AddOption", hash: 0x2293215c61dd1a4c) }
        static var explanation: String { Localization.translate(key: "ChatPoll.Explanation", hash: 0x3b7ef8e861f09fda) }
        static var resultsAfterEnd: String { Localization.translate(key: "ChatPoll.ResultsAfterEnd", hash: 0x5d55092eb10dca59) }
        static func resultsIn(_ p1: String) -> String { Localization.translate(key: "ChatPoll.ResultsIn", hash: 0x7845519c346b98dd, [p1]) }
        static func viewVotes(_ p1: Int) -> String { Localization.translate(key: "ChatPoll.ViewVotes_other", pluralHashes: .init(zeroHolder: 0xdf3d9a98936b50d6, zero: 0x40960dec6ea1136b, one: 0x4f2e3e93321d535a, two: 0xc0f4ee7cbec11866, few: 0xeea6500ef2d8eb0b, many: 0xc5c3e06820d99849, other: 0x33d539f5ceb8d4d9), [p1]) }
    }

    enum chatReaction {
        static var undo: String { Localization.translate(key: "ChatReaction.Undo", hash: 0x0a6b4dd7aa474654) }
        static func undoReacted(_ p1: Int) -> String { Localization.translate(key: "ChatReaction.Undo.Reacted_other", pluralHashes: .init(zeroHolder: 0x39196665f9480da5, zero: 0x8fd6e43152c9a3ee, one: 0x51d7d525d89916af, two: 0xda26e93e018b58b5, few: 0xbb3bdffbe5f64b33, many: 0x1618e9096bd908df, other: 0x8a421f7073be7ba8), [p1]) }
        static var undoStarsSent: String { Localization.translate(key: "ChatReaction.Undo.StarsSent", hash: 0x09291f75c161f267) }
    }

    enum chatReactions {
        static var tagMessage: String { Localization.translate(key: "ChatReactions.TagMessage", hash: 0x538b22f005f88fae) }
        static var tagMessagePremium: String { Localization.translate(key: "ChatReactions.TagMessage.Premium", hash: 0x01179f07c59df7ce) }
    }

    enum chatRecorder {
        static var overlayWindowConvertToText: String { Localization.translate(key: "ChatRecorder.OverlayWindow.ConvertToText", hash: 0x6694f7a266f4e847) }
    }

    enum chatRow {
        static func edited(_ p1: String) -> String { Localization.translate(key: "ChatRow.Edited", hash: 0x6bc0e7032145deae, [p1]) }
    }

    enum chatSend {
        static var failureAdminRequired: String { Localization.translate(key: "ChatSend.Failure.AdminRequired", hash: 0xc3cab55825fc7ac0) }
        static var failureChannelRestricted: String { Localization.translate(key: "ChatSend.Failure.ChannelRestricted", hash: 0x5c35018b6b3efcfb) }
        static var failureChannelWriteForbidden: String { Localization.translate(key: "ChatSend.Failure.ChannelWriteForbidden", hash: 0x872e3e377a4ec3f3) }
        static var failureChatInaccessible: String { Localization.translate(key: "ChatSend.Failure.ChatInaccessible", hash: 0xeb62baf96ca5f038) }
        static var failureChatWriteForbidden: String { Localization.translate(key: "ChatSend.Failure.ChatWriteForbidden", hash: 0x4e25722df961e0fc) }
        static var failureEntitiesTooLong: String { Localization.translate(key: "ChatSend.Failure.EntitiesTooLong", hash: 0x504276de155b2c9f) }
        static var failureFileReferenceExpired: String { Localization.translate(key: "ChatSend.Failure.FileReferenceExpired", hash: 0x305d28daa812cc02) }
        static var failureForwardsRestricted: String { Localization.translate(key: "ChatSend.Failure.ForwardsRestricted", hash: 0xcbe268b3cf9d4fde) }
        static var failureGeneric: String { Localization.translate(key: "ChatSend.Failure.Generic", hash: 0xfdf13f9b5327a4a2) }
        static var failureGuestSendForbidden: String { Localization.translate(key: "ChatSend.Failure.GuestSendForbidden", hash: 0x5b3cba7d891fd893) }
        static var failureMediaForbidden: String { Localization.translate(key: "ChatSend.Failure.MediaForbidden", hash: 0x6acb18e6f31d39fa) }
        static var failureMessageTooLong: String { Localization.translate(key: "ChatSend.Failure.MessageTooLong", hash: 0x6ae2ee721a528166) }
        static var failurePlainForbidden: String { Localization.translate(key: "ChatSend.Failure.PlainForbidden", hash: 0x0cd2ed390b062559) }
        static var failurePremiumRequired: String { Localization.translate(key: "ChatSend.Failure.PremiumRequired", hash: 0xe22aab7674254d72) }
        static func failureServerError(_ p1: String) -> String { Localization.translate(key: "ChatSend.Failure.ServerError", hash: 0x63af6df5dd6e7e4f, [p1]) }
        static func failureSlowModeWait(_ p1: String) -> String { Localization.translate(key: "ChatSend.Failure.SlowModeWait", hash: 0x611a99961d2accd3, [p1]) }
        static var failureTopicDeleted: String { Localization.translate(key: "ChatSend.Failure.TopicDeleted", hash: 0x86b9c03c345ab167) }
        static var failureUserBlocked: String { Localization.translate(key: "ChatSend.Failure.UserBlocked", hash: 0x84d0fa36ebaa61ff) }
        static var paymentConfirmationPriceChanged: String { Localization.translate(key: "ChatSend.PaymentConfirmation.PriceChanged", hash: 0x2526ccea3eff07ce) }
        static var paymentConfirmationPriceChangedInfo: String { Localization.translate(key: "ChatSend.PaymentConfirmation.PriceChangedInfo", hash: 0xf95214b5813c3b32) }
    }

    enum chatService {
        static func addedGroup(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatService.AddedGroup", hash: 0xa435566a405bf110, [p1, p2]) }
        static func botAddedToCommunity(_ p1: String) -> String { Localization.translate(key: "ChatService.BotAddedToCommunity", hash: 0xe7cef064f71b5406, [p1]) }
        static func changedToSameWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.ChangedToSameWallpaper", hash: 0xd3c87c7404b5c0a4, [p1]) }
        static func changedWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.ChangedWallpaper", hash: 0xf70316100a3d78e7, [p1]) }
        static func channelAddedToCommunity(_ p1: String) -> String { Localization.translate(key: "ChatService.ChannelAddedToCommunity", hash: 0x038b2b884381d979, [p1]) }
        static var channelCreated: String { Localization.translate(key: "ChatService.ChannelCreated", hash: 0xb984847f6ba6c605) }
        static var copyProtectionAccept: String { Localization.translate(key: "ChatService.CopyProtection.Accept", hash: 0x54704db7a0154c1a) }
        static var copyProtectionCopyingMessages: String { Localization.translate(key: "ChatService.CopyProtection.CopyingMessages", hash: 0x1d7a4195cc4cc817) }
        static var copyProtectionForwardingMessages: String { Localization.translate(key: "ChatService.CopyProtection.ForwardingMessages", hash: 0x114814d3934bc995) }
        static var copyProtectionReject: String { Localization.translate(key: "ChatService.CopyProtection.Reject", hash: 0x9739beaf80365a3d) }
        static var copyProtectionRequestExpired: String { Localization.translate(key: "ChatService.CopyProtection.RequestExpired", hash: 0x17f4c90cc18b752d) }
        static var copyProtectionSavingPhotosVideos: String { Localization.translate(key: "ChatService.CopyProtection.SavingPhotosVideos", hash: 0x7b370edf1c2cd43a) }
        static func copyProtectionSharingDisabled(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.SharingDisabled", hash: 0xdb834804b090e75b, [p1]) }
        static var copyProtectionSharingDisabledToast: String { Localization.translate(key: "ChatService.CopyProtection.SharingDisabledToast", hash: 0x5c73cfe4f37a6ac0) }
        static func copyProtectionSharingEnabled(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.SharingEnabled", hash: 0x1c982587681587d8, [p1]) }
        static var copyProtectionSharingEnabledToast: String { Localization.translate(key: "ChatService.CopyProtection.SharingEnabledToast", hash: 0x9a372d236c8daed5) }
        static var copyProtectionSharingWillBeDisabled: String { Localization.translate(key: "ChatService.CopyProtection.SharingWillBeDisabled", hash: 0x4fd2c4e66d460d36) }
        static var copyProtectionSharingWillBeEnabled: String { Localization.translate(key: "ChatService.CopyProtection.SharingWillBeEnabled", hash: 0x3c8876bbe3dbab94) }
        static var copyProtectionTakingScreenshots: String { Localization.translate(key: "ChatService.CopyProtection.TakingScreenshots", hash: 0x9e70fd72a649c56c) }
        static func copyProtectionWouldLikeDisableIncludes(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.WouldLikeDisableIncludes", hash: 0x2e9294878c956ed4, [p1]) }
        static func copyProtectionWouldLikeEnableIncludes(_ p1: String) -> String { Localization.translate(key: "ChatService.CopyProtection.WouldLikeEnableIncludes", hash: 0x1ed346e206842c81, [p1]) }
        static var craftedGift: String { Localization.translate(key: "ChatService.CraftedGift", hash: 0xdf36b1e4a5bb4163) }
        static var craftedUniqueCollectible: String { Localization.translate(key: "ChatService.CraftedUniqueCollectible", hash: 0x29f52dc7aed4917f) }
        static func giftOfferExpiredIncoming(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.ExpiredIncoming", hash: 0xb2cfdf1c3bdbb428, [p1, p2, p3]) }
        static func giftOfferExpiredOutgoing(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.ExpiredOutgoing", hash: 0x9ee9da3bbd236486, [p1, p2, p3]) }
        static func giftOfferRejectedIncoming(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.RejectedIncoming", hash: 0x625d7abefd95e758, [p1, p2, p3]) }
        static func giftOfferRejectedOutgoing(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "ChatService.GiftOffer.RejectedOutgoing", hash: 0xbcc0311410f845a2, [p1, p2, p3]) }
        static func giftOfferValueHigher(_ p1: String) -> String { Localization.translate(key: "ChatService.GiftOffer.ValueHigher", hash: 0x0c9e877d5707116b, [p1]) }
        static func giftOfferValueLower(_ p1: String) -> String { Localization.translate(key: "ChatService.GiftOffer.ValueLower", hash: 0xc8d7ef1e6182e01e, [p1]) }
        static var giftUsedForCrafting: String { Localization.translate(key: "ChatService.GiftUsedForCrafting", hash: 0x6ba4c91ca25ba72b) }
        static func giveawayResults(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResults_other", pluralHashes: .init(zeroHolder: 0x4ed3e15751d843f9, zero: 0x621904081ce28ab6, one: 0xf46d7deb3cef3741, two: 0xd8bccf5e7f683e40, few: 0xeb296212837cef71, many: 0xaa5c61cd34e238a3, other: 0x2cf6bd1b8bee9369), [p1]) }
        static func giveawayResultsMixedUnclaimed(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedUnclaimed_other", pluralHashes: .init(zeroHolder: 0xbe58de6d353813ec, zero: 0x05b6fa2af54398c2, one: 0x2501a9ee34896761, two: 0x9ae632b7b8879b83, few: 0x02d6a8ba7c256fa4, many: 0x422520d701bc67d7, other: 0x8518e7c375789094), [p1]) }
        static func giveawayResultsMixedUnclaimedStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedUnclaimed.Stars_other", pluralHashes: .init(zeroHolder: 0x76b8c096ddfddf13, zero: 0x019731f8e05c2fd7, one: 0x9eff45a289ce6db3, two: 0x37bf40ca73068e05, few: 0x15aab0ea76716a67, many: 0x6893e6f6528fa7e1, other: 0x89e7d6b515b6c171), [p1]) }
        static func giveawayResultsMixedWinners(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedWinners_other", pluralHashes: .init(zeroHolder: 0x9c8a35602c92fd37, zero: 0xf2a07423d2e425fd, one: 0xfc141a1a8713fdf3, two: 0xa350afce1032eee9, few: 0x6e4a2d4caedbe9d7, many: 0x2b9bf5b1147d45c6, other: 0xeabea0c92475573e), [p1]) }
        static func giveawayResultsMixedWinnersStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsMixedWinners.Stars_other", pluralHashes: .init(zeroHolder: 0x18161ff48004dc7a, zero: 0x7a8ac1f97b56ffa8, one: 0x321022e07c884532, two: 0x6a8d70cdc955bb57, few: 0x66189959bedbc52b, many: 0x2acacf0badb8e48c, other: 0x4538d2206fc38709), [p1]) }
        static func giveawayResultsNoWinners(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsNoWinners_other", pluralHashes: .init(zeroHolder: 0x6fad54bc7a96b79a, zero: 0xf73a641bf3372ecb, one: 0x99367f4af515ba82, two: 0x80318423582dcc78, few: 0x0249cc7303a68249, many: 0x8c522a5f6a674fdb, other: 0xabd3deeff0b5e0ef), [p1]) }
        static func giveawayResultsNoWinnersStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResultsNoWinners.Stars_other", pluralHashes: .init(zeroHolder: 0x160ea18630a7dfa6, zero: 0x0e8e4f14dbaec22e, one: 0x8c42856852903e04, two: 0x3c658a4e6365ca04, few: 0x4340fd67ef5ee3ed, many: 0x98064e06c51b9112, other: 0xa17842f7de9edfdb), [p1]) }
        static func giveawayResultsStars(_ p1: Int) -> String { Localization.translate(key: "ChatService.GiveawayResults.Stars_other", pluralHashes: .init(zeroHolder: 0x5de1d497ca8de447, zero: 0xe6196589dd4450e9, one: 0xb6d2b82b63863b46, two: 0xc4f44b0212a7c678, few: 0xfa2f146c92af660b, many: 0x2f0f50d270690de6, other: 0x7261f0abf8a1816a), [p1]) }
        static var joinedChannel: String { Localization.translate(key: "ChatService.JoinedChannel", hash: 0xf2afdb57f5ea04ec) }
        static var joinedChannelByRequest: String { Localization.translate(key: "ChatService.JoinedChannelByRequest", hash: 0xaa88fea267b4c487) }
        static var joinedGroupByRequest: String { Localization.translate(key: "ChatService.JoinedGroupByRequest", hash: 0x837afd88714eb18e) }
        static func managedBotCreated(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatService.ManagedBotCreated", hash: 0x6394533ef59c124a, [p1, p2]) }
        static func pollOptionAppended(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatService.PollOptionAppended", hash: 0x6a95938ac5bac8cf, [p1, p2]) }
        static func pollOptionDeleted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatService.PollOptionDeleted", hash: 0xfcbc40ed5f84eddb, [p1, p2]) }
        static var removeBackground: String { Localization.translate(key: "ChatService.RemoveBackground", hash: 0x0bd4a32b2dcbad70) }
        static var suggestView: String { Localization.translate(key: "ChatService.Suggest.View", hash: 0x2f0662cdcb893281) }
        static var updateBackground: String { Localization.translate(key: "ChatService.UpdateBackground", hash: 0x3d6227e3ff7a25fa) }
        static func uploadingWallpaper(_ p1: String) -> String { Localization.translate(key: "ChatService.UploadingWallpaper", hash: 0x1ed2572b34f05eb2, [p1]) }
        static func userJoinedChannelByRequest(_ p1: String) -> String { Localization.translate(key: "ChatService.UserJoinedChannelByRequest", hash: 0x61aa98cd96cb6a41, [p1]) }
        static func userJoinedGroupByRequest(_ p1: String) -> String { Localization.translate(key: "ChatService.UserJoinedGroupByRequest", hash: 0x1d39a7ecf544d180, [p1]) }
        static var viewBackground: String { Localization.translate(key: "ChatService.ViewBackground", hash: 0x353c8031e802723e) }
        static func youAddedGroup(_ p1: String) -> String { Localization.translate(key: "ChatService.YouAddedGroup", hash: 0x63e57ac672c314ae, [p1]) }
        static var youChangedToSameWallpaper: String { Localization.translate(key: "ChatService.YouChangedToSameWallpaper", hash: 0x63ff68491c1a83f0) }
        static var youChangedWallpaper: String { Localization.translate(key: "ChatService.YouChangedWallpaper", hash: 0xd87aa8626905c2e5) }
        static func youChangedWallpaperBoth(_ p1: String) -> String { Localization.translate(key: "ChatService.YouChangedWallpaperBoth", hash: 0x3e004c2890a7e247, [p1]) }
    }

    enum chatTheme {
        static var colorful: String { Localization.translate(key: "ChatTheme.Colorful", hash: 0xb2323361d7064bc0) }
        static var theme: String { Localization.translate(key: "ChatTheme.Theme", hash: 0x888a75e9627ac674) }
        static func themeInfo(_ p1: String) -> String { Localization.translate(key: "ChatTheme.Theme.Info", hash: 0x0884dbbf6f4c0296, [p1]) }
        static func uniqueGiftReplaceConfirm(_ p1: String) -> String { Localization.translate(key: "ChatTheme.UniqueGift.Replace.Confirm", hash: 0xb29f1f06951b8ae3, [p1]) }
        static var uniqueGiftReplaceTitle: String { Localization.translate(key: "ChatTheme.UniqueGift.Replace.Title", hash: 0xa33217fe57ba0aac) }
    }

    enum chatVoice {
        static var transcriptionAutomaticPunctuation: String { Localization.translate(key: "ChatVoice.Transcription.AutomaticPunctuation", hash: 0x94af29c1261206ae) }
        static func transcriptionLanguage(_ p1: String) -> String { Localization.translate(key: "ChatVoice.Transcription.Language", hash: 0x1e9d8c96331cbd61, [p1]) }
        static var transcriptionLanguageInfo: String { Localization.translate(key: "ChatVoice.Transcription.LanguageInfo", hash: 0xfbe5361909dc56f8) }
        static var transcriptionRecordMessage: String { Localization.translate(key: "ChatVoice.Transcription.RecordMessage", hash: 0x678421e94e821448) }
        static var transcriptionShortcutInfo: String { Localization.translate(key: "ChatVoice.Transcription.ShortcutInfo", hash: 0x340b58c99e596294) }
    }

    enum checkout {
        static var receiptTitle: String { Localization.translate(key: "Checkout.Receipt.Title", hash: 0xa43d665e1ce925b5) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
        static var deleteAdminedChannel: String { Localization.translate(key: "Confirm.DeleteAdminedChannel", hash: 0x5272f34f56ca049f) }
        static var leaveGroup: String { Localization.translate(key: "Confirm.LeaveGroup", hash: 0xe7bbaa137821a9c8) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
        static var alertCopyPrivate: String { Localization.translate(key: "Context.Alert.CopyPrivate", hash: 0x83cd8864bca44298) }
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
        static var copyToClipboard: String { Localization.translate(key: "Context.CopyToClipboard", hash: 0xbb04dc865c306cac) }
        static var menuSearch: String { Localization.translate(key: "Context.Menu.Search", hash: 0x3862edfd22edbf02) }
        static var viewStickerSet: String { Localization.translate(key: "Context.ViewStickerSet", hash: 0x051d2fb6be83761d) }
    }

    enum contextList {
        static var rowItemWidget: String { Localization.translate(key: "ContextList.RowItem.Widget", hash: 0x0c688fc3a5e5d752) }
    }

    enum conversation {
        static var copyProtectionForwardingDisabledBot: String { Localization.translate(key: "Conversation.CopyProtectionForwardingDisabledBot", hash: 0x9026e921b36db365) }
        static var copyProtectionForwardingDisabledChannel: String { Localization.translate(key: "Conversation.CopyProtectionForwardingDisabledChannel", hash: 0x62ecf7cb3a8dfd9d) }
        static var copyProtectionForwardingDisabledGroup: String { Localization.translate(key: "Conversation.CopyProtectionForwardingDisabledGroup", hash: 0x1d009b3a6235eda0) }
        static var copyProtectionForwardingDisabledSecret: String { Localization.translate(key: "Conversation.CopyProtectionForwardingDisabledSecret", hash: 0xd4edd468fc5a94db) }
        static func freeTranscriptionCooldownTooltip(_ p1: Int) -> String { Localization.translate(key: "Conversation.FreeTranscriptionCooldownTooltip_other", pluralHashes: .init(zeroHolder: 0x5b1c2df75e8a8d30, zero: 0x92b7a532529b72ae, one: 0x9fd41ae4bdc42062, two: 0xf0255161095789ee, few: 0x364437c759a4c9f9, many: 0x56f2444fc3abb3db, other: 0xd45f2b2ff00f41b7), [p1]) }
        static func freeTranscriptionLimitTooltip(_ p1: Int) -> String { Localization.translate(key: "Conversation.FreeTranscriptionLimitTooltip_other", pluralHashes: .init(zeroHolder: 0x6675cb54c8b410a2, zero: 0x6a6f8691efdcaba8, one: 0x1f4ddd2d8de58147, two: 0x93e4b927f6ad40e8, few: 0xb0317259e040b90f, many: 0x946373cd3f52bfed, other: 0xf4f436a6b1567b4e), [p1]) }
        static func freeTranscriptionWaitOrSubscribe(_ p1: String) -> String { Localization.translate(key: "Conversation.FreeTranscriptionWaitOrSubscribe", hash: 0x92b0042390a3f23e, [p1]) }
    }

    enum customReaction {
        static var premiumAlert: String { Localization.translate(key: "CustomReaction.PremiumAlert", hash: 0xf714dd7e3e031eb4) }
    }

    enum customStatus {
        static var reportSpam: String { Localization.translate(key: "CustomStatus.ReportSpam", hash: 0x8d4dda67c2bb43cf) }
    }

    enum date {
        static var today: String { Localization.translate(key: "Date.Today", hash: 0x3deb170a03067d18) }
    }

    enum declineSuggestPost {
        static var actionReject: String { Localization.translate(key: "DeclineSuggestPost.Action.Reject", hash: 0xa5d255b5e0e62883) }
        static var description: String { Localization.translate(key: "DeclineSuggestPost.Description", hash: 0x565ab8a611243c18) }
        static var placeholderComment: String { Localization.translate(key: "DeclineSuggestPost.Placeholder.Comment", hash: 0x14ad610dc4921103) }
        static var title: String { Localization.translate(key: "DeclineSuggestPost.Title", hash: 0x88883b734946d8c0) }
    }

    enum deleteChat {
        static var deleteGroupForAll: String { Localization.translate(key: "DeleteChat.DeleteGroupForAll", hash: 0x84ab2e8fcdbd583e) }
    }

    enum deleteGroupMessages {
        static var ban: String { Localization.translate(key: "DeleteGroupMessages.Ban", hash: 0x10f87c75ccbd6bf0) }
        static var banFromCommunity: String { Localization.translate(key: "DeleteGroupMessages.BanFromCommunity", hash: 0x52c8bf52267286ba) }
        static func communityBanWarning(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "DeleteGroupMessages.CommunityBanWarning_other", pluralHashes: .init(zeroHolder: 0xdef732c7bc1b34c4, zero: 0x201ed115c4b4baf8, one: 0x23b0e5f1b5aab6b2, two: 0xff15c7469c8de55e, few: 0x72c20990bbdfb160, many: 0xf5dea8eb377533d8, other: 0x0be3f5921ee19bc0), [p1, p2]) }
        static func deleteAllFromPeer(_ p1: String) -> String { Localization.translate(key: "DeleteGroupMessages.DeleteAllFromPeer", hash: 0x8cd4d141f9058c1b, [p1]) }
        static var deleteAllReactions: String { Localization.translate(key: "DeleteGroupMessages.DeleteAllReactions", hash: 0x4d6dc24b10b6b43c) }
        static var deleteReaction: String { Localization.translate(key: "DeleteGroupMessages.DeleteReaction", hash: 0x3ba3111c4bef907c) }
        static func memberCount(_ p1: Int) -> String { Localization.translate(key: "DeleteGroupMessages.MemberCount_other", pluralHashes: .init(zeroHolder: 0x20f789ac9e3f76ba, zero: 0x082504a46f3ed69d, one: 0x2b6360674f38f9d9, two: 0xc2e4eca5004717e0, few: 0xfcdef110eee795ce, many: 0xbd50cd87d7fc1ea9, other: 0xa99097e4d31dffb8), [p1]) }
        static var reactionTitle: String { Localization.translate(key: "DeleteGroupMessages.ReactionTitle", hash: 0x54476e4ae876519c) }
        static func removedFromChatsCount(_ p1: Int) -> String { Localization.translate(key: "DeleteGroupMessages.RemovedFromChatsCount_other", pluralHashes: .init(zeroHolder: 0xdfe88333fcbfe597, zero: 0x68bb77055255f94a, one: 0x3b2d16c550e16eeb, two: 0xeae1b39a2aa760bf, few: 0x0fc97365a556a489, many: 0x98a7868b50175728, other: 0x684951765dc5558c), [p1]) }
        static var warningTitle: String { Localization.translate(key: "DeleteGroupMessages.WarningTitle", hash: 0x4fd23890094f1b2b) }
    }

    enum diceRoll {
        static var emojiStake: String { Localization.translate(key: "DiceRoll.EmojiStake", hash: 0x9ce3b477629b2505) }
        static var emojiStakeDescription: String { Localization.translate(key: "DiceRoll.EmojiStakeDescription", hash: 0xba6cecf6efd64952) }
        static var enterStakePlaceholder: String { Localization.translate(key: "DiceRoll.EnterStakePlaceholder", hash: 0x6a28cad4a9365c8c) }
        static func maxStake(_ p1: String) -> String { Localization.translate(key: "DiceRoll.MaxStake", hash: 0xf9c975c5ade5c8bd, [p1]) }
        static func minStake(_ p1: String) -> String { Localization.translate(key: "DiceRoll.MinStake", hash: 0x0f5d28f13d987e3f, [p1]) }
        static var resultsAndReturns: String { Localization.translate(key: "DiceRoll.ResultsAndReturns", hash: 0xa53a4b2e14e4fd04) }
        static var saveAndRoll: String { Localization.translate(key: "DiceRoll.SaveAndRoll", hash: 0xa35923841e7bb6f2) }
        static func streakResetInfo(_ p1: String) -> String { Localization.translate(key: "DiceRoll.StreakResetInfo", hash: 0xc54d856ec99668d4, [p1]) }
        static func yourStake(_ p1: String) -> String { Localization.translate(key: "DiceRoll.YourStake", hash: 0x07857a3f3445941c, [p1]) }
    }

    enum edit {
        static var messageEditCurrentPhoto: String { Localization.translate(key: "Edit.Message.EditCurrentPhoto", hash: 0x8e0de621b22a8c13) }
        static func postSuggestionActionOffer(_ p1: String) -> String { Localization.translate(key: "Edit.PostSuggestion.Action.Offer", hash: 0x80a1ddd937e2a0db, [p1]) }
        static var postSuggestionActionUpdate: String { Localization.translate(key: "Edit.PostSuggestion.Action.Update", hash: 0x82b322b708966698) }
        static var postSuggestionCurrencyStars: String { Localization.translate(key: "Edit.PostSuggestion.Currency.Stars", hash: 0xcd606ec2c6ce46de) }
        static var postSuggestionCurrencyTon: String { Localization.translate(key: "Edit.PostSuggestion.Currency.Ton", hash: 0x65a81d7b8d9b5caf) }
        static var postSuggestionDateDone: String { Localization.translate(key: "Edit.PostSuggestion.Date.Done", hash: 0x685bb1b64848bb6b) }
        static var postSuggestionDateReset: String { Localization.translate(key: "Edit.PostSuggestion.Date.Reset", hash: 0x87a868300b44e1cc) }
        static var postSuggestionDateTitle: String { Localization.translate(key: "Edit.PostSuggestion.Date.Title", hash: 0xbc1028b4b7937b33) }
        static func postSuggestionPriceDescription(_ p1: String) -> String { Localization.translate(key: "Edit.PostSuggestion.Price.Description", hash: 0x50997211473566e4, [p1]) }
        static var postSuggestionPriceLabel: String { Localization.translate(key: "Edit.PostSuggestion.Price.Label", hash: 0x70a228dfd028eab9) }
        static func postSuggestionPriceTonDescription(_ p1: String) -> String { Localization.translate(key: "Edit.PostSuggestion.Price.Ton.Description", hash: 0x5dc5fe82a9af1db0, [p1]) }
        static var postSuggestionPriceTonLabel: String { Localization.translate(key: "Edit.PostSuggestion.Price.Ton.Label", hash: 0x993ab94347de62d9) }
        static var postSuggestionTimeAnytime: String { Localization.translate(key: "Edit.PostSuggestion.Time.Anytime", hash: 0xe3580268aa67e8a6) }
        static var postSuggestionTimeDescription: String { Localization.translate(key: "Edit.PostSuggestion.Time.Description", hash: 0x2d1ea4c18612fa89) }
        static var postSuggestionTimeLabel: String { Localization.translate(key: "Edit.PostSuggestion.Time.Label", hash: 0x80c7ecf7e007e692) }
        static var postSuggestionTitleEdit: String { Localization.translate(key: "Edit.PostSuggestion.Title.Edit", hash: 0x878d48fca3cdbeaa) }
        static var postSuggestionTitleNew: String { Localization.translate(key: "Edit.PostSuggestion.Title.New", hash: 0x984cdf1cd3b279cd) }
        static var postSuggestionTitleSuggest: String { Localization.translate(key: "Edit.PostSuggestion.Title.Suggest", hash: 0x050ee7313436ba26) }
    }

    enum emojiPack {
        static var moreEmoji: String { Localization.translate(key: "EmojiPack.MoreEmoji", hash: 0x46b3b4fe3099310e) }
    }

    enum emptyGroupInfo {
        static func line1(_ p1: String) -> String { Localization.translate(key: "EmptyGroupInfo.Line1", hash: 0xb02434e91f5308f0, [p1]) }
        static var line2: String { Localization.translate(key: "EmptyGroupInfo.Line2", hash: 0x2fc37a54835291d3) }
        static var line3: String { Localization.translate(key: "EmptyGroupInfo.Line3", hash: 0xb17e65c2db09897d) }
        static var line4: String { Localization.translate(key: "EmptyGroupInfo.Line4", hash: 0xf872a589a2cad68c) }
        static var subtitle: String { Localization.translate(key: "EmptyGroupInfo.Subtitle", hash: 0xf8cf451dfa36ea79) }
        static var title: String { Localization.translate(key: "EmptyGroupInfo.Title", hash: 0x7d92cab9febc8f9a) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
    }

    enum factCheck {
        static var contextEdit: String { Localization.translate(key: "FactCheck.Context.Edit", hash: 0x189f3c90a99d5117) }
        static func infoSecond(_ p1: String) -> String { Localization.translate(key: "FactCheck.Info.Second", hash: 0x88896d2f8799fb4a, [p1]) }
        static var placeholder: String { Localization.translate(key: "FactCheck.Placeholder", hash: 0xa56a8189b00d5cbc) }
        static var saveDelete: String { Localization.translate(key: "FactCheck.Save.Delete", hash: 0xe731019075773179) }
        static var saveUpdated: String { Localization.translate(key: "FactCheck.Save.Updated", hash: 0xe6c4d442b3759cc3) }
        static var title: String { Localization.translate(key: "FactCheck.Title", hash: 0xb7785bfbc2756ac1) }
        static var whatThis: String { Localization.translate(key: "FactCheck.WhatThis", hash: 0x451a381ba85aceec) }
    }

    enum forumTopic {
        static var contextNew: String { Localization.translate(key: "ForumTopic.Context.New", hash: 0x1ef8b135e0001a29) }
        static var titleCreate: String { Localization.translate(key: "ForumTopic.Title.Create", hash: 0xdf1610aca497080f) }
    }

    enum forwardModalAction {
        static func description(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "ForwardModalAction.description_other", pluralHashes: .init(zeroHolder: 0xd3e27500e357bcd3, zero: 0x1ecc742ab5c7f721, one: 0xa0b196f64f515092, two: 0x545da0923a0b0b7f, few: 0x01ce932f5c0645a3, many: 0x3776576fbfb22584, other: 0x8a1f251dcc96d7da), [p1, p2]) }
        static func title(_ p1: Int) -> String { Localization.translate(key: "ForwardModalAction.Title_other", pluralHashes: .init(zeroHolder: 0x732315ce219c5b83, zero: 0x6a291188e17bff4c, one: 0x9be22e4b5e3bb06f, two: 0x728559b34c5ea7c8, few: 0xd74a133b26c76a3c, many: 0x15bb754d275cbdb6, other: 0xc2f4968cf781b689), [p1]) }
    }

    enum fragment {
        static var starAmountPlaceholder: String { Localization.translate(key: "Fragment.Star.AmountPlaceholder", hash: 0x3953440ffee06148) }
    }

    enum freezeAccount {
        static var clickDetails: String { Localization.translate(key: "FreezeAccount.ClickDetails", hash: 0x1a9b8a134e1c4f20) }
        static var title: String { Localization.translate(key: "FreezeAccount.Title", hash: 0x8f49177e41bc3f8f) }
    }

    enum gallery {
        static var contextAlertDownloaded: String { Localization.translate(key: "Gallery.Context.Alert.Downloaded", hash: 0x00caf6f94ac61382) }
        static var contextAlertDownloading: String { Localization.translate(key: "Gallery.Context.Alert.Downloading", hash: 0x8a48ddcb1faa4a16) }
        static var contextOriginal: String { Localization.translate(key: "Gallery.Context.Original", hash: 0xc767a68e0c8e3a71) }
        static var contextSaveVideo: String { Localization.translate(key: "Gallery.Context.SaveVideo", hash: 0x3145665bd386b256) }
    }

    enum generalSettings {
        static var emojiPredictionDisable: String { Localization.translate(key: "GeneralSettings.EmojiPrediction.Disable", hash: 0x7898792ae212b1a5) }
        static var emojiPredictionDisableText: String { Localization.translate(key: "GeneralSettings.EmojiPrediction.DisableText", hash: 0x833ff942efa720c2) }
    }

    enum generic {
        static var errorMoreInfo: String { Localization.translate(key: "Generic.ErrorMoreInfo", hash: 0x2fa2cee7af6718c4) }
    }

    enum gift {
        static func premiumHeader(_ p1: String) -> String { Localization.translate(key: "Gift.Premium.Header", hash: 0x781c5a7d7538985c, [p1]) }
        static var premiumText: String { Localization.translate(key: "Gift.Premium.Text", hash: 0x750b15717d71469f) }
        static var uniqueBackdrop: String { Localization.translate(key: "Gift.Unique.Backdrop", hash: 0xbe76dfb54d867161) }
        static var uniqueModel: String { Localization.translate(key: "Gift.Unique.Model", hash: 0x5f3c1181504b1f2f) }
        static var uniqueSymbol: String { Localization.translate(key: "Gift.Unique.Symbol", hash: 0xda0d82a80ae5dad2) }
        static var upgradeRefunded: String { Localization.translate(key: "Gift.Upgrade.Refunded", hash: 0xe177ae36c1db09f2) }
    }

    enum gifting {
        static func starGiftBadgeRemaining(_ p1: Int) -> String { Localization.translate(key: "Gifting.StarGift.Badge.Remaining_other", pluralHashes: .init(zeroHolder: 0xfb808cbde33a7634, zero: 0xf97986f72d27ed9a, one: 0x564e41ed65f4c7d0, two: 0x0a5d530583139dbb, few: 0x7affd09a09c0c9f1, many: 0x493a18855c418824, other: 0x191809ffb1b61f3e), [p1]) }
    }

    enum giveaway {
        static func additionalPrize(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Giveaway.AdditionalPrize", hash: 0xddaf5fef2962210b, [p1, p2]) }
        static var with: String { Localization.translate(key: "Giveaway.with", hash: 0x7bd24929afec2ece) }
    }

    enum group {
        static var appointAnotherAdmin: String { Localization.translate(key: "Group.AppointAnotherAdmin", hash: 0xbd3608ca7e098188) }
        static var appointAnotherOwner: String { Localization.translate(key: "Group.AppointAnotherOwner", hash: 0xaf37928e45d9150d) }
        static var leaveButton: String { Localization.translate(key: "Group.LeaveButton", hash: 0xbd5a1754922a9e89) }
        static func leaveInfoAdmin(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Group.LeaveInfoAdmin", hash: 0x2083123272bdfdee, [p1, p2]) }
        static func leaveInfoOwner(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Group.LeaveInfoOwner", hash: 0x67a6e738309617cd, [p1, p2]) }
        static func leaveTitle(_ p1: String) -> String { Localization.translate(key: "Group.LeaveTitle", hash: 0x48814c02d27b1ce9, [p1]) }
        static var ownershipTransferErrorLocatedGroupsTooMuch: String { Localization.translate(key: "Group.OwnershipTransfer.ErrorLocatedGroupsTooMuch", hash: 0xefb67897fc89a93c) }
        static var transferOwnerErrorAdminsTooMuch: String { Localization.translate(key: "Group.TransferOwner.ErrorAdminsTooMuch", hash: 0xaad56f7f74fe3b91) }
        static var transferOwnerErrorPrivacyRestricted: String { Localization.translate(key: "Group.TransferOwner.ErrorPrivacyRestricted", hash: 0x4a66db1b66dda5d1) }
        static var usersTooMuchError: String { Localization.translate(key: "Group.UsersTooMuchError", hash: 0x8972468b5ac8404c) }
    }

    enum groupCall {
        static var inviteNotAvailable: String { Localization.translate(key: "GroupCall.Invite.NotAvailable", hash: 0x780e0c295e6cd093) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum inlineModalAction {
        static func desc(_ p1: String) -> String { Localization.translate(key: "InlineModalAction.Desc", hash: 0xf7cd90cd0776ca6a, [p1]) }
        static var title: String { Localization.translate(key: "InlineModalAction.Title", hash: 0xdcb58b58bfe1c839) }
    }

    enum inputAttach {
        static var audio: String { Localization.translate(key: "InputAttach.Audio", hash: 0x69dbd405059d1e32) }
        static var popoverChecklist: String { Localization.translate(key: "InputAttach.Popover.Checklist", hash: 0xa22fefbd44aa4441) }
        static var popoverFile: String { Localization.translate(key: "InputAttach.Popover.File", hash: 0x6c75544c32862edc) }
        static var popoverGift: String { Localization.translate(key: "InputAttach.Popover.Gift", hash: 0x1b50aade3e672cec) }
        static var popoverLocation: String { Localization.translate(key: "InputAttach.Popover.Location", hash: 0xd34e2f50b814079c) }
        static var popoverMusic: String { Localization.translate(key: "InputAttach.Popover.Music", hash: 0x93458776eaca85ee) }
        static var popoverPhoto: String { Localization.translate(key: "InputAttach.Popover.Photo", hash: 0xe28b36af82df5642) }
        static var popoverPhotoOrVideo: String { Localization.translate(key: "InputAttach.Popover.PhotoOrVideo", hash: 0xcb9f416ed9131b83) }
        static var popoverPicture: String { Localization.translate(key: "InputAttach.Popover.Picture", hash: 0x0a8e12ae5e100324) }
        static var popoverPoll: String { Localization.translate(key: "InputAttach.Popover.Poll", hash: 0x355fdfdedebe9578) }
        static var popoverVideo: String { Localization.translate(key: "InputAttach.Popover.Video", hash: 0x169fe19ab6386473) }
    }

    enum inputContext {
        static var hashtashHelpBasic: String { Localization.translate(key: "InputContext.HashtashHelp.Basic", hash: 0xb3aeb7e4c28d4794) }
        static var hashtashHelpChannel: String { Localization.translate(key: "InputContext.HashtashHelp.Channel", hash: 0x2da082023b511b9a) }
        static func hashtashHelpUse(_ p1: String) -> String { Localization.translate(key: "InputContext.HashtashHelp.Use", hash: 0x27b3cbbb066867dc, [p1]) }
    }

    enum invite {
        static var channelsTooMuch: String { Localization.translate(key: "Invite.ChannelsTooMuch", hash: 0x87047723ba8eb0f1) }
    }

    enum leaveChat {
        static var actionsChatDeleted: String { Localization.translate(key: "LeaveChat.Actions.ChatDeleted", hash: 0x3d14fdc18e626245) }
        static var actionsChatDeletedForBothSides: String { Localization.translate(key: "LeaveChat.Actions.ChatDeletedForBothSides", hash: 0x60c83b7b22fbb15a) }
        static var actionsDeleteForAllSubscribers: String { Localization.translate(key: "LeaveChat.Actions.DeleteForAllSubscribers", hash: 0x1cf28cbe625bc1b0) }
        static var actionsDeletedChannel: String { Localization.translate(key: "LeaveChat.Actions.DeletedChannel", hash: 0x50c037b80404d88a) }
        static var actionsDeletedGroup: String { Localization.translate(key: "LeaveChat.Actions.DeletedGroup", hash: 0x90dc848ddb127909) }
        static var actionsLeftChannel: String { Localization.translate(key: "LeaveChat.Actions.LeftChannel", hash: 0xe5d6ca409440ae3a) }
        static var actionsLeftGroup: String { Localization.translate(key: "LeaveChat.Actions.LeftGroup", hash: 0x0ac496096eceb9d5) }
        static var actionsRemovedFromChatList: String { Localization.translate(key: "LeaveChat.Actions.RemovedFromChatList", hash: 0x8afb345ad4900c1f) }
        static var actionsSecretChatDeleted: String { Localization.translate(key: "LeaveChat.Actions.SecretChatDeleted", hash: 0xd8a4100e0bbfd265) }
    }

    enum lockdown {
        static var blockedDestructiveActions: String { Localization.translate(key: "Lockdown.Blocked.DestructiveActions", hash: 0x1b0a53df01adf11b) }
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

    enum mediaSender {
        static var discardChangesHeader: String { Localization.translate(key: "MediaSender.DiscardChanges.Header", hash: 0xdd4d7deab46fa7ba) }
        static var discardChangesOK: String { Localization.translate(key: "MediaSender.DiscardChanges.OK", hash: 0xccf03b376ba4ca56) }
        static var discardChangesText: String { Localization.translate(key: "MediaSender.DiscardChanges.Text", hash: 0x2b68eb8fdb714bd7) }
    }

    enum message {
        static var actionsPanelEmptySelected: String { Localization.translate(key: "Message.ActionsPanel.EmptySelected", hash: 0xb2f4d5ed6bae7757) }
        static func actionsPanelSelectedCount(_ p1: Int) -> String { Localization.translate(key: "Message.ActionsPanel.SelectedCount_other", pluralHashes: .init(zeroHolder: 0xcc4b5c0fca5ef775, zero: 0xe581e6545d4c8589, one: 0x3bcf7508e7739480, two: 0xf49a419ddc87550a, few: 0xea1f24a0ad81c973, many: 0x17c85c6345709881, other: 0xa4314a763c8e796e), [p1]) }
        static var contextConfirmNotifyPin: String { Localization.translate(key: "Message.Context.Confirm.NotifyPin", hash: 0x52f8c9f08c249104) }
        static var contextConfirmPin1: String { Localization.translate(key: "Message.Context.Confirm.Pin1", hash: 0xecaf0eab76ab85c2) }
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
        static var contextEdit: String { Localization.translate(key: "Message.Context.Edit", hash: 0x6ad46a894110d4ea) }
        static var contextForward: String { Localization.translate(key: "Message.Context.Forward", hash: 0x75663717db532b6e) }
        static var contextPin: String { Localization.translate(key: "Message.Context.Pin", hash: 0xcda5d2986dc8b6ce) }
        static var contextRemoveGif: String { Localization.translate(key: "Message.Context.RemoveGif", hash: 0x7c4c3fb25d5b93f9) }
        static var contextReply1: String { Localization.translate(key: "Message.Context.Reply1", hash: 0x81c2ab874105eadd) }
        static var contextReport: String { Localization.translate(key: "Message.Context.Report", hash: 0xaefad28e49f6f37c) }
        static var contextSaveGif: String { Localization.translate(key: "Message.Context.SaveGif", hash: 0x5a7e235501d7e27f) }
        static var contextSelect: String { Localization.translate(key: "Message.Context.Select", hash: 0xb5ea8fb04be1be8d) }
        static var contextUnpin: String { Localization.translate(key: "Message.Context.Unpin", hash: 0x13ef4fb4aa5339d4) }
        static func contextViewComments(_ p1: Int) -> String { Localization.translate(key: "Message.Context.ViewComments_other", pluralHashes: .init(zeroHolder: 0x411eed22f7eacb58, zero: 0xb806d0925de37036, one: 0xf76eb83bca8623f6, two: 0x3f951787392da993, few: 0xeb8e48121559c0fc, many: 0xc89bbae6307fb7e1, other: 0x678bbb02f350ed6a), [p1]) }
        static func contextViewReplies(_ p1: Int) -> String { Localization.translate(key: "Message.Context.ViewReplies_other", pluralHashes: .init(zeroHolder: 0x4ed395238c8e2e0b, zero: 0xec5b59688f4cefb8, one: 0x717c1775ea1fff8b, two: 0xf20957e23a6bad97, few: 0x106b97df0edfaa57, many: 0x71940c1d1a4d525d, other: 0x2261910c203784ad), [p1]) }
        static var invoiceLabel: String { Localization.translate(key: "Message.InvoiceLabel", hash: 0x82a9c062c5e0f598) }
        static var placeholderEdit: String { Localization.translate(key: "Message.Placeholder.Edit", hash: 0x0350c37f915f0c13) }
        static var placeholderMessageInGeneral: String { Localization.translate(key: "Message.Placeholder.MessageInGeneral", hash: 0x0359fe87dd094060) }
        static func placeholderPaidMessage(_ p1: String) -> String { Localization.translate(key: "Message.Placeholder.PaidMessage", hash: 0xde1ed2dd0b96dadc, [p1]) }
        static func placeholderReplyToTopic(_ p1: String) -> String { Localization.translate(key: "Message.Placeholder.ReplyToTopic", hash: 0x4e18daa0ad7caabc, [p1]) }
        static var replyActionButtonShowReceipt: String { Localization.translate(key: "Message.ReplyActionButtonShowReceipt", hash: 0xe2d841914eec0240) }
        static var statusArchiveFailed: String { Localization.translate(key: "Message.Status.Archive.Failed", hash: 0xe8eb227588301791) }
        static var statusArchiveFailedSizeLimit: String { Localization.translate(key: "Message.Status.Archive.FailedSizeLimit", hash: 0x78d816c5808bc416) }
        static var statusArchivePreparing: String { Localization.translate(key: "Message.Status.ArchivePreparing", hash: 0x8bb9e501ae4321cf) }
        static var statusArchived: String { Localization.translate(key: "Message.Status.Archived", hash: 0x92d2bf8f85149f7e) }
        static func statusArchiving1(_ p1: String) -> String { Localization.translate(key: "Message.Status.Archiving1", hash: 0xe93e9b26b4a1b6fe, [p1]) }
    }

    enum messageContext {
        static var copyMessageLink1: String { Localization.translate(key: "MessageContext.CopyMessageLink1", hash: 0x66792ef2bcb944c9) }
    }

    enum messageTimer {
        static func shortDays(_ p1: String) -> String { Localization.translate(key: "MessageTimer.ShortDays", hash: 0x8c8385d554cd39ed, [p1]) }
    }

    enum messages {
        static func fileStateFetchingIn2(_ p1: String) -> String { Localization.translate(key: "Messages.File.State.FetchingIn_2", hash: 0x0eba8ef9c323febf, [p1]) }
        static func fileStateFetchingOut2(_ p1: String) -> String { Localization.translate(key: "Messages.File.State.FetchingOut_2", hash: 0x68cbde7c07e8851d, [p1]) }
        static var fileStateLocal: String { Localization.translate(key: "Messages.File.State.Local", hash: 0x2ec4353cd9b159ce) }
        static var fileStateRemote: String { Localization.translate(key: "Messages.File.State.Remote", hash: 0x2fe4c3b38ba34f0e) }
        static var fileStateSave: String { Localization.translate(key: "Messages.File.State.Save", hash: 0xb96de063b8dc0ee6) }
        static var forwardHeader: String { Localization.translate(key: "Messages.ForwardHeader", hash: 0x667d4dfb24e21f10) }
        static var placeholderAnonymous: String { Localization.translate(key: "Messages.Placeholder.Anonymous", hash: 0x15fe4c928c145253) }
        static var placeholderBroadcast: String { Localization.translate(key: "Messages.Placeholder.Broadcast", hash: 0x74aa5e04d2130dc8) }
        static var placeholderComment: String { Localization.translate(key: "Messages.Placeholder.Comment", hash: 0xf5faefcbb0f80228) }
        static var placeholderReply: String { Localization.translate(key: "Messages.Placeholder.Reply", hash: 0x766a24b1945d7c29) }
        static var placeholderScheduled: String { Localization.translate(key: "Messages.Placeholder.Scheduled", hash: 0x6d6efe8d626bb316) }
        static var placeholderSentMessage: String { Localization.translate(key: "Messages.Placeholder.SentMessage", hash: 0xdb1f386bdcc1b010) }
        static var placeholderSilentBroadcast: String { Localization.translate(key: "Messages.Placeholder.SilentBroadcast", hash: 0x955a051b1b284116) }
        static var replyLoadingLoading: String { Localization.translate(key: "Messages.ReplyLoading.Loading", hash: 0xcb8b9f3ff575c5b4) }
        static var silentTooltip: String { Localization.translate(key: "Messages.Silent.Tooltip", hash: 0x826897465f516a8c) }
        static var silentTooltipSilent: String { Localization.translate(key: "Messages.Silent.Tooltip.Silent", hash: 0x134f218dfad6d0d8) }
        static var unreadMark: String { Localization.translate(key: "Messages.UnreadMark", hash: 0x9d5e7d17a501ac5d) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var remove: String { Localization.translate(key: "Modal.Remove", hash: 0x36265c7df589e997) }
        static var send: String { Localization.translate(key: "Modal.Send", hash: 0xdd61767489acc34f) }
        static var yes: String { Localization.translate(key: "Modal.Yes", hash: 0xadcb56e3dab8a06a) }
    }

    enum monoforum {
        static func sentBy(_ p1: String) -> String { Localization.translate(key: "Monoforum.SentBy", hash: 0x2aaecb8eeb8eaa42, [p1]) }
    }

    enum navigation {
        static var cancel: String { Localization.translate(key: "Navigation.Cancel", hash: 0xba58e1426c0528a8) }
        static var close: String { Localization.translate(key: "Navigation.Close", hash: 0x0f8046ea7253d2de) }
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
    }

    enum newContact {
        static var exceptionShareMyPhoneNumber: String { Localization.translate(key: "NewContact.Exception.ShareMyPhoneNumber", hash: 0x31cce61a7c42e1ba) }
        static func exceptionShareMyPhoneNumberDesc(_ p1: String) -> String { Localization.translate(key: "NewContact.Exception.ShareMyPhoneNumber.Desc", hash: 0xab126035347e2564, [p1]) }
        static var phone: String { Localization.translate(key: "NewContact.Phone", hash: 0xc9ddd83dac6e9472) }
        static var phoneHidden: String { Localization.translate(key: "NewContact.Phone.Hidden", hash: 0x824f3b9d77832a7c) }
        static func phoneHiddenText(_ p1: String) -> String { Localization.translate(key: "NewContact.Phone.Hidden.Text", hash: 0xa2b2ca82cf4b0966, [p1]) }
        static var title: String { Localization.translate(key: "NewContact.Title", hash: 0xd65d9f46d417f541) }
    }

    enum notification {
        static func boostMultiple(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.Boost.Multiple", hash: 0xc9a3cf2fdd7069dc, [p1, p2]) }
        static func boostMultipleYou(_ p1: String) -> String { Localization.translate(key: "Notification.Boost.MultipleYou", hash: 0x00bfc9de02da8c94, [p1]) }
        static func boostSingle(_ p1: String) -> String { Localization.translate(key: "Notification.Boost.Single", hash: 0x415917b1e88272bd, [p1]) }
        static var boostSingleYou: String { Localization.translate(key: "Notification.Boost.SingleYou", hash: 0xa36cceb83cdae997) }
        static func boostTimes(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Notification.Boost.Times_other", pluralHashes: .init(zeroHolder: 0x02340ed82dd850cf, zero: 0x10fcc94bae9b764b, one: 0x45321fdf609aefbb, two: 0x0eb69cef888d51e0, few: 0xc96231ff296bb0a3, many: 0x7c735a1bc5dbd042, other: 0x78a1cb7b75151a7c), [p1, p2]) }
        static func groupCreatorChangeApplied(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.GroupCreatorChangeApplied", hash: 0x82e327cbc50df309, [p1, p2]) }
        static func groupCreatorChangePending(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.GroupCreatorChangePending", hash: 0xe6619948ded19175, [p1, p2]) }
        static func paidMessagePriceChanged(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessagePriceChanged", hash: 0x0bf749873f180eee, [p1, p2]) }
        static func paidMessagePriceChangedYou(_ p1: String) -> String { Localization.translate(key: "Notification.PaidMessagePriceChangedYou", hash: 0x6cb87b2e3eedc343, [p1]) }
        static func paidMessageRefund(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessageRefund", hash: 0x95632110d90812ad, [p1, p2]) }
        static func paidMessageRefundYou(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessageRefundYou", hash: 0x01cd3637dfd49a6e, [p1, p2]) }
        static func proximityReached1(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.ProximityReached_1", hash: 0x1cc9ca24fd7784fd, [p1, p2, p3]) }
        static func proximityReachedYou1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.ProximityReachedYou_1", hash: 0xb1e3582f1528083a, [p1, p2]) }
        static func proximityYouReached1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.ProximityYouReached_1", hash: 0xc99d0d2620c4d1bc, [p1, p2]) }
        static var starGiftSelfTitle: String { Localization.translate(key: "Notification.StarGift.Self.Title", hash: 0x813a22d7f5c06230) }
        static func starsGiftSelfAuctionBought(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Self.AuctionBought", hash: 0x4cb9380843365fd3, [p1]) }
        static func starsGiftSelfBought(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Self.Bought", hash: 0x45be32a720dd25b9, [p1]) }
        static var starsGiftSubtitleSelf: String { Localization.translate(key: "Notification.StarsGift.Subtitle.Self", hash: 0x6993728a02bf55c8) }
        static func starsGiftTransfer(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Transfer", hash: 0xd2a3a07ce61c1b8b, [p1]) }
        static var starsGiftTransferYou: String { Localization.translate(key: "Notification.StarsGift.TransferYou", hash: 0xe39af3c0eb50ef0f) }
        static func starsGiftUpgrade(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Upgrade", hash: 0xff7232f5e4719b4a, [p1]) }
        static func starsGiftUpgradeChannel(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.Upgrade.Channel", hash: 0x516fc87db4bf97e2, [p1]) }
        static func starsGiftUpgradeFromOther(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeFromOther", hash: 0x1805dc003b3b672a, [p1, p2, p3]) }
        static func starsGiftUpgradeGeneric(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeGeneric", hash: 0x0ee3f58dce2dd9ef, [p1, p2]) }
        static func starsGiftUpgradePrepaid(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradePrepaid", hash: 0x5c94b44112c0c215, [p1]) }
        static func starsGiftUpgradePrepaidYou(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradePrepaidYou", hash: 0x6f3180291560db39, [p1]) }
        static func starsGiftUpgradeToSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeToSelf", hash: 0x60b2dba0571a8a7a, [p1, p2]) }
        static func starsGiftUpgradeYou(_ p1: String) -> String { Localization.translate(key: "Notification.StarsGift.UpgradeYou", hash: 0xc06ec14a35515c1e, [p1]) }
    }

    enum paidMedia {
        static var statusPurchased: String { Localization.translate(key: "PaidMedia.Status.Purchased", hash: 0xe4a9ee80d5a844bd) }
        static func unlockFor(_ p1: Int) -> String { Localization.translate(key: "PaidMedia.UnlockFor_other", pluralHashes: .init(zeroHolder: 0x7120fc3bb350ce2f, zero: 0xe881aaaca9c352bd, one: 0xb0bbf2f2d9e91739, two: 0x190eaeb58af0e887, few: 0xd5b2cc04381a081a, many: 0x49735fc684c1e17b, other: 0xbc6200a7937354af), [p1]) }
    }

    enum payments {
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static func forwardPremiumRequired(_ p1: String) -> String { Localization.translate(key: "Peer.Forward.PremiumRequired", hash: 0x2e82850dde49b82a, [p1]) }
        static var myNotes: String { Localization.translate(key: "Peer.MyNotes", hash: 0xb2ad71012cc17782) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
        static var statusChannel: String { Localization.translate(key: "Peer.Status.channel", hash: 0xadae555405160567) }
        static var statusGroup: String { Localization.translate(key: "Peer.Status.group", hash: 0x91ac907c01486bac) }
    }

    enum peerInfo {
        static var actionLiveStream: String { Localization.translate(key: "PeerInfo.Action.LiveStream", hash: 0x66f10eaaa8bd323b) }
        static var actionVideoCall: String { Localization.translate(key: "PeerInfo.Action.VideoCall", hash: 0xafef5bf637d6e07a) }
        static var actionVoiceChat: String { Localization.translate(key: "PeerInfo.Action.VoiceChat", hash: 0xf0e41f5d00f21c60) }
        static var addContact: String { Localization.translate(key: "PeerInfo.AddContact", hash: 0x0db7304988396fa7) }
        static func addUserToContact(_ p1: String) -> String { Localization.translate(key: "PeerInfo.AddUserToContact", hash: 0x23cd3829d53bfffb, [p1]) }
        static var blockUser: String { Localization.translate(key: "PeerInfo.BlockUser", hash: 0x14bed85752394735) }
        static var channelReported: String { Localization.translate(key: "PeerInfo.ChannelReported", hash: 0xc20cb85143e7eed1) }
        static var chatBackground: String { Localization.translate(key: "PeerInfo.ChatBackground", hash: 0x4305cba426b0b5c6) }
        static func confirmDeleteChat(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.DeleteChat", hash: 0xc3dd8479aafba1ce, [p1]) }
        static var confirmDeleteGroupConfirmation: String { Localization.translate(key: "PeerInfo.Confirm.DeleteGroupConfirmation", hash: 0x382997a0c9cbd9f1) }
        static var confirmDeleteUserChat: String { Localization.translate(key: "PeerInfo.Confirm.DeleteUserChat", hash: 0xefa5c74b4921a62d) }
        static var confirmLeave: String { Localization.translate(key: "peerInfo.Confirm.Leave", hash: 0x18cf4b51b870d059) }
        static var confirmLeaveChannel: String { Localization.translate(key: "PeerInfo.Confirm.LeaveChannel", hash: 0xc203f328bd50a828) }
        static var fakeWarning: String { Localization.translate(key: "PeerInfo.FakeWarning", hash: 0x28deeed0ffb39950) }
        static var notifications: String { Localization.translate(key: "PeerInfo.Notifications", hash: 0x3e39035d37c3e285) }
        static var scamWarning: String { Localization.translate(key: "PeerInfo.ScamWarning", hash: 0x16254ceceedd5eae) }
        static var shareMyInfo: String { Localization.translate(key: "PeerInfo.ShareMyInfo", hash: 0x717e50af7cc865f8) }
        static var stopBot: String { Localization.translate(key: "PeerInfo.StopBot", hash: 0xad567aa237f29287) }
        static func topicStatusIn(_ p1: String) -> String { Localization.translate(key: "PeerInfo.TopicStatus.In", hash: 0xe7d5bccf59da4ec8, [p1]) }
        static var unarchive: String { Localization.translate(key: "PeerInfo.Unarchive", hash: 0x631c1eba0b71e2c6) }
    }

    enum peerMedia {
        static var similarChannelsMoreChannels: String { Localization.translate(key: "PeerMedia.SimilarChannels.MoreChannels", hash: 0x94648d886a77268b) }
    }

    enum plugins {
        static var pressEscToExit: String { Localization.translate(key: "Plugins.PressEscToExit", hash: 0xd6f643527424ddf5) }
        static var sidePanelToggle: String { Localization.translate(key: "Plugins.SidePanelToggle", hash: 0xd749b3b4635f5c5b) }
    }

    enum premium {
        static var getPremiumDouble: String { Localization.translate(key: "Premium.GetPremium.Double", hash: 0xccfa28699a6e6493) }
    }

    enum previewSender {
        static var moveTextDown: String { Localization.translate(key: "PreviewSender.MoveTextDown", hash: 0x893a2e12690c9fe4) }
        static var moveTextUp: String { Localization.translate(key: "PreviewSender.MoveTextUp", hash: 0x92e991da3a3f2ff2) }
        static var removeMedia: String { Localization.translate(key: "PreviewSender.RemoveMedia", hash: 0x5d6327b38f7770ef) }
        static var spoilerTooltipDisable: String { Localization.translate(key: "PreviewSender.SpoilerTooltip.Disable", hash: 0xc69b8d18def258e0) }
        static var spoilerTooltipEnable: String { Localization.translate(key: "PreviewSender.SpoilerTooltip.Enable", hash: 0x908fa8ee46a80053) }
    }

    enum privateChannel {
        static var peekCancel: String { Localization.translate(key: "PrivateChannel.Peek.Cancel", hash: 0x7555fd6efbeef30e) }
        static var peekHeader: String { Localization.translate(key: "PrivateChannel.Peek.Header", hash: 0x5ba7cb80ee1686c2) }
        static var peekOK: String { Localization.translate(key: "PrivateChannel.Peek.OK", hash: 0x9dafa85c54168be8) }
        static var peekText: String { Localization.translate(key: "PrivateChannel.Peek.Text", hash: 0x829324bc43d193ca) }
    }

    enum psa {
        static var chatTitle: String { Localization.translate(key: "psa.chat.title", hash: 0xb9281d17b6750696) }
    }

    enum quickReply {
        static var chatRemoveAwayMessageText: String { Localization.translate(key: "QuickReply.ChatRemoveAwayMessage.Text", hash: 0x32a70b5624f0e3af) }
        static var chatRemoveAwayMessageTitle: String { Localization.translate(key: "QuickReply.ChatRemoveAwayMessage.Title", hash: 0xa126d926646af1cc) }
        static var chatRemoveGenericDeleteAction: String { Localization.translate(key: "QuickReply.ChatRemoveGeneric.DeleteAction", hash: 0x5a5a818d22d73b71) }
        static var chatRemoveGenericText: String { Localization.translate(key: "QuickReply.ChatRemoveGeneric.Text", hash: 0x6a8ef84c9ba75463) }
        static var chatRemoveGenericTitle: String { Localization.translate(key: "QuickReply.ChatRemoveGeneric.Title", hash: 0x55b349659ec53fe6) }
        static var chatRemoveGreetingMessageTitle: String { Localization.translate(key: "QuickReply.ChatRemoveGreetingMessage.Title", hash: 0x2a1a58f9c687fa84) }
    }

    enum report {
        static var complicatedMessageTitle: String { Localization.translate(key: "Report.Complicated.Message.Title", hash: 0x409496f49eaf1882) }
    }

    enum requestAcces {
        static var errorConirmSettings: String { Localization.translate(key: "RequestAcces.Error.Conirm.Settings", hash: 0x5275074c351b6b24) }
        static var errorHaveNotAccessVideoMessages: String { Localization.translate(key: "RequestAcces.Error.HaveNotAccess.VideoMessages", hash: 0xf5a4e97db4e7e9bf) }
        static var errorHaveNotAccessVoiceMessages: String { Localization.translate(key: "RequestAcces.Error.HaveNotAccess.VoiceMessages", hash: 0xfb50da54d3695c72) }
    }

    enum requestJoin {
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
    }

    enum richText {
        static var editorWindowControllerSecretChatEmptyDraft: String { Localization.translate(key: "RichText.EditorWindowController.SecretChatEmptyDraft", hash: 0xc210c74c4fc91802) }
        static var editorWindowControllerSecretChatFormattedTextInfo: String { Localization.translate(key: "RichText.EditorWindowController.SecretChatFormattedTextInfo", hash: 0xee6c093fed7010bd) }
        static var editorWindowControllerSendFormattedText: String { Localization.translate(key: "RichText.EditorWindowController.SendFormattedText", hash: 0x0bbb6d0b762bcec5) }
    }

    enum richTextAiCompose {
        static var generate: String { Localization.translate(key: "RichTextAiCompose.Generate", hash: 0x211dbc586c2e75eb) }
        static var promptPlaceholder: String { Localization.translate(key: "RichTextAiCompose.PromptPlaceholder", hash: 0x7fe4249e9ddf7180) }
        static var result: String { Localization.translate(key: "RichTextAiCompose.Result", hash: 0xbc8846aa5c9d42b2) }
        static var title: String { Localization.translate(key: "RichTextAiCompose.Title", hash: 0xa72d61d52fb94a71) }
    }

    enum richTextEditor {
        static var addMedia: String { Localization.translate(key: "RichTextEditor.AddMedia", hash: 0xdf7cf1bbd2d5315a) }
        static var alignCenter: String { Localization.translate(key: "RichTextEditor.AlignCenter", hash: 0x2a676971dc62553a) }
        static var alignLeft: String { Localization.translate(key: "RichTextEditor.AlignLeft", hash: 0xc3935864feb9c35e) }
        static var alignRight: String { Localization.translate(key: "RichTextEditor.AlignRight", hash: 0x8b611169b543997b) }
        static var apply: String { Localization.translate(key: "RichTextEditor.Apply", hash: 0x7c2df576fcc4914e) }
        static var attachTitle: String { Localization.translate(key: "RichTextEditor.AttachTitle", hash: 0x68a7a6c9d0cdd169) }
        static var body: String { Localization.translate(key: "RichTextEditor.Body", hash: 0x6a729a777708a4c5) }
        static var bulletList: String { Localization.translate(key: "RichTextEditor.BulletList", hash: 0xb1d002b575e82128) }
        static var buttonActionDisabled: String { Localization.translate(key: "RichTextEditor.ButtonActionDisabled", hash: 0x971f0349b32cade2) }
        static var buttonActionNotEditable: String { Localization.translate(key: "RichTextEditor.ButtonActionNotEditable", hash: 0x607f3be9e88899f9) }
        static var buttonDelete: String { Localization.translate(key: "RichTextEditor.ButtonDelete", hash: 0x053c6bba869d74df) }
        static var buttonEditorTitle: String { Localization.translate(key: "RichTextEditor.ButtonEditorTitle", hash: 0xd12f62a6c55b4626) }
        static var buttonLabelPlaceholder: String { Localization.translate(key: "RichTextEditor.ButtonLabelPlaceholder", hash: 0xa12fc56f20b48f05) }
        static var buttonSectionContent: String { Localization.translate(key: "RichTextEditor.ButtonSectionContent", hash: 0x78fa7b36f6b05768) }
        static var buttonSectionStyle: String { Localization.translate(key: "RichTextEditor.ButtonSectionStyle", hash: 0x992f48107c3183af) }
        static var buttonStyleDanger: String { Localization.translate(key: "RichTextEditor.ButtonStyleDanger", hash: 0x6a9e2cedcc1400fe) }
        static var buttonStyleDefault: String { Localization.translate(key: "RichTextEditor.ButtonStyleDefault", hash: 0xdb6cb4cf440908a8) }
        static var buttonStyleLink: String { Localization.translate(key: "RichTextEditor.ButtonStyleLink", hash: 0x398f58cb65b13c0b) }
        static var buttonStylePrimary: String { Localization.translate(key: "RichTextEditor.ButtonStylePrimary", hash: 0xf6a253f6cdef4da0) }
        static var buttonStyleSuccess: String { Localization.translate(key: "RichTextEditor.ButtonStyleSuccess", hash: 0x53a45bd984cc972b) }
        static var buttonURLPlaceholder: String { Localization.translate(key: "RichTextEditor.ButtonURLPlaceholder", hash: 0xfd6d3df8b06f0a2a) }
        static var checklist: String { Localization.translate(key: "RichTextEditor.Checklist", hash: 0x376180dcef00405d) }
        static var copy: String { Localization.translate(key: "RichTextEditor.Copy", hash: 0x944e12a4deef961d) }
        static var cut: String { Localization.translate(key: "RichTextEditor.Cut", hash: 0x293768a52cc17f45) }
        static var decreaseIndent: String { Localization.translate(key: "RichTextEditor.DecreaseIndent", hash: 0x77efa44a202ef2ea) }
        static var delete: String { Localization.translate(key: "RichTextEditor.Delete", hash: 0x281ead954f3267be) }
        static var deleteColumn: String { Localization.translate(key: "RichTextEditor.DeleteColumn", hash: 0xdad69363b6406b29) }
        static var deleteRow: String { Localization.translate(key: "RichTextEditor.DeleteRow", hash: 0x7c995288abc5be34) }
        static var edit: String { Localization.translate(key: "RichTextEditor.Edit", hash: 0xfff912173868cc65) }
        static var editFormula: String { Localization.translate(key: "RichTextEditor.EditFormula", hash: 0x44e49c8991202869) }
        static var format: String { Localization.translate(key: "RichTextEditor.Format", hash: 0x5be943afafa0bdc8) }
        static var formula: String { Localization.translate(key: "RichTextEditor.Formula", hash: 0xd8008e472cf1136c) }
        static var formulaPreviewPlaceholder: String { Localization.translate(key: "RichTextEditor.FormulaPreviewPlaceholder", hash: 0x2100919a292e991a) }
        static var heading: String { Localization.translate(key: "RichTextEditor.Heading", hash: 0xe4ccf66a142877f2) }
        static var highlight: String { Localization.translate(key: "RichTextEditor.Highlight", hash: 0x131300c37bfc9343) }
        static var increaseIndent: String { Localization.translate(key: "RichTextEditor.IncreaseIndent", hash: 0x0c9091fd53f18ba0) }
        static var insertAbove: String { Localization.translate(key: "RichTextEditor.InsertAbove", hash: 0xcab8cbb4be343bbb) }
        static var insertBelow: String { Localization.translate(key: "RichTextEditor.InsertBelow", hash: 0xa1d3d615b75146a9) }
        static var insertLeft: String { Localization.translate(key: "RichTextEditor.InsertLeft", hash: 0x742fa5019d1e2240) }
        static var insertRight: String { Localization.translate(key: "RichTextEditor.InsertRight", hash: 0xce61b7d427acf214) }
        static var insertTable: String { Localization.translate(key: "RichTextEditor.InsertTable", hash: 0xff061e7993006bc2) }
        static var invalidFormula: String { Localization.translate(key: "RichTextEditor.InvalidFormula", hash: 0x92705fc471901960) }
        static var latexSection: String { Localization.translate(key: "RichTextEditor.LatexSection", hash: 0x8285c5daaaf44e6d) }
        static var link: String { Localization.translate(key: "RichTextEditor.Link", hash: 0x7f78007858c8a701) }
        static var listNone: String { Localization.translate(key: "RichTextEditor.ListNone", hash: 0x3f773f774cf423c8) }
        static var menuButtonRow: String { Localization.translate(key: "RichTextEditor.MenuButtonRow", hash: 0xf577a4b8f1b498f5) }
        static var menuInlineButton: String { Localization.translate(key: "RichTextEditor.MenuInlineButton", hash: 0xf82317c761a6750a) }
        static var more: String { Localization.translate(key: "RichTextEditor.More", hash: 0x1a94325df021a29f) }
        static var numberedList: String { Localization.translate(key: "RichTextEditor.NumberedList", hash: 0xa92087f5f271cc8a) }
        static var paste: String { Localization.translate(key: "RichTextEditor.Paste", hash: 0x8680432b88e1037b) }
        static var remove: String { Localization.translate(key: "RichTextEditor.Remove", hash: 0x588a4090b207baec) }
        static var removeHighlight: String { Localization.translate(key: "RichTextEditor.RemoveHighlight", hash: 0x1c4f40e9fa98dd65) }
        static var replace: String { Localization.translate(key: "RichTextEditor.Replace", hash: 0xc383f69e95a73c90) }
        static var resultSection: String { Localization.translate(key: "RichTextEditor.ResultSection", hash: 0x062b2a9e47b79c80) }
        static var selectAll: String { Localization.translate(key: "RichTextEditor.SelectAll", hash: 0x20774e916c1bd995) }
        static var showAsCollage: String { Localization.translate(key: "RichTextEditor.ShowAsCollage", hash: 0x1411a96a4b4e42ff) }
        static var showAsSlider: String { Localization.translate(key: "RichTextEditor.ShowAsSlider", hash: 0xc82ac7c5a206f379) }
        static var tableBordersOff: String { Localization.translate(key: "RichTextEditor.Table.BordersOff", hash: 0x997864dad2bd91ff) }
        static var tableBordersOn: String { Localization.translate(key: "RichTextEditor.Table.BordersOn", hash: 0xcdda916f4f2587a9) }
        static var tableCompactOff: String { Localization.translate(key: "RichTextEditor.Table.CompactOff", hash: 0x8e6acb0cffe6cb32) }
        static var tableCompactOn: String { Localization.translate(key: "RichTextEditor.Table.CompactOn", hash: 0xb9a0a4df82f380c8) }
        static var text: String { Localization.translate(key: "RichTextEditor.Text", hash: 0x8e2478607bb60c91) }
        static var windowControllerAction: String { Localization.translate(key: "RichTextEditor.WindowController.Action", hash: 0xb4a12aced9adb5ec) }
        static var windowControllerActionCopyText: String { Localization.translate(key: "RichTextEditor.WindowController.ActionCopyText", hash: 0xa68ed979ecd7e0b5) }
        static var windowControllerActionURL: String { Localization.translate(key: "RichTextEditor.WindowController.ActionURL", hash: 0xcfdbffca5ba961b4) }
        static var windowControllerActionUserProfile: String { Localization.translate(key: "RichTextEditor.WindowController.ActionUserProfile", hash: 0x1d49088aaafd5b4b) }
        static var windowControllerChooseUser: String { Localization.translate(key: "RichTextEditor.WindowController.ChooseUser", hash: 0x31dc89376db7a312) }
        static var windowControllerCopyTextPlaceholder: String { Localization.translate(key: "RichTextEditor.WindowController.CopyTextPlaceholder", hash: 0x8985621df232174b) }
    }

    enum richTextEditorWindow {
        static var aiPremiumRequired: String { Localization.translate(key: "RichTextEditorWindow.AiPremiumRequired", hash: 0x201406d5330eb04d) }
        static var codeBlock: String { Localization.translate(key: "RichTextEditorWindow.CodeBlock", hash: 0xd2ed5a3080d950a7) }
        static var codeLanguage: String { Localization.translate(key: "RichTextEditorWindow.CodeLanguage", hash: 0x934fcf03512fc0aa) }
        static var edit: String { Localization.translate(key: "RichTextEditorWindow.Edit", hash: 0x90714eabca09f1a0) }
        static var editWithoutFormatting: String { Localization.translate(key: "RichTextEditorWindow.EditWithoutFormatting", hash: 0x828afa1bc1a4f578) }
        static var emptyMessage: String { Localization.translate(key: "RichTextEditorWindow.EmptyMessage", hash: 0xe48a5d4007201f89) }
        static var premiumToastEdit: String { Localization.translate(key: "RichTextEditorWindow.PremiumToastEdit", hash: 0x2db5d43999248429) }
        static var premiumToastSend: String { Localization.translate(key: "RichTextEditorWindow.PremiumToastSend", hash: 0xff89d73bb0605888) }
        static var pullQuote: String { Localization.translate(key: "RichTextEditorWindow.PullQuote", hash: 0x2e5e5706deaa4ea0) }
        static var removeFormatting: String { Localization.translate(key: "RichTextEditorWindow.RemoveFormatting", hash: 0xcc57d3944eb146ac) }
        static var richFormattingRequiresPremium: String { Localization.translate(key: "RichTextEditorWindow.RichFormattingRequiresPremium", hash: 0x629e2fca22d1a608) }
        static var send: String { Localization.translate(key: "RichTextEditorWindow.Send", hash: 0xce0079df874a6456) }
        static var sendWithoutFormatting: String { Localization.translate(key: "RichTextEditorWindow.SendWithoutFormatting", hash: 0xe14f6a9673152ecc) }
        static var setLanguage: String { Localization.translate(key: "RichTextEditorWindow.SetLanguage", hash: 0x56bd4e6983e0fe3a) }
    }

    enum savedMessages {
        static var tagsUnlock: String { Localization.translate(key: "SavedMessages.Tags.Unlock", hash: 0xca003aa74498aca5) }
    }

    enum secretTimer {
        static var off: String { Localization.translate(key: "SecretTimer.Off", hash: 0xb2afc2b89e897135) }
    }

    enum serviceMessage {
        static func desturctingPhoto(_ p1: String) -> String { Localization.translate(key: "ServiceMessage.DesturctingPhoto", hash: 0xc182aeb4da10df13, [p1]) }
        static func desturctingPhotoYou(_ p1: String) -> String { Localization.translate(key: "ServiceMessage.DesturctingPhoto.You", hash: 0x68d89efb7f13da64, [p1]) }
        static func desturctingVideo(_ p1: String) -> String { Localization.translate(key: "ServiceMessage.DesturctingVideo", hash: 0xaa404c5a28daea59, [p1]) }
        static func desturctingVideoYou(_ p1: String) -> String { Localization.translate(key: "ServiceMessage.DesturctingVideo.You", hash: 0x3e7f61942eb4deed, [p1]) }
        static var expiredPhoto: String { Localization.translate(key: "ServiceMessage.ExpiredPhoto", hash: 0xabc2f61ee7fa616f) }
        static var expiredVideo: String { Localization.translate(key: "ServiceMessage.ExpiredVideo", hash: 0x2eae4d17c50c864b) }
        static var expiredVideoMessage: String { Localization.translate(key: "ServiceMessage.ExpiredVideoMessage", hash: 0x66f68d694d209a0d) }
        static var expiredVoiceMessage: String { Localization.translate(key: "ServiceMessage.ExpiredVoiceMessage", hash: 0x07ae3bcfff5d6dd9) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum sharedMedia {
        static func fileCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.FileCount_other", pluralHashes: .init(zeroHolder: 0xe8ad6ba06fcce2a1, zero: 0xf9b5337f0c201441, one: 0xee16ae8387caab17, two: 0xf0108c571ab7bbbf, few: 0x9ae4c63a90f4fba3, many: 0x87f40e595f55891e, other: 0xb2b773b6468e95f4), [p1]) }
        static func gifCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.GifCount_other", pluralHashes: .init(zeroHolder: 0x95a98b69d3602e17, zero: 0x6ac382552c680f04, one: 0x2d0fc7ee890fd822, two: 0x040f7a1b062449e9, few: 0x81069fadedf7f40b, many: 0x1898b1074d3afc02, other: 0xd256379cd9b54c0e), [p1]) }
        static func linkCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.LinkCount_other", pluralHashes: .init(zeroHolder: 0xf746ac8a736cbcf7, zero: 0x506bd29ade785452, one: 0x265725b293d0f015, two: 0x7f2dc6c6c6129010, few: 0x12196431000861b5, many: 0x85a66e26ed84271f, other: 0x839e0b686b81a6b8), [p1]) }
        static func musicCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.MusicCount_other", pluralHashes: .init(zeroHolder: 0x0b6d4f9213f671c7, zero: 0xb0f6e025b8cc1818, one: 0xee8b9f4b768fb254, two: 0x7a4e598f64ce4bd4, few: 0xcd469f0aa41ea6cf, many: 0xd0073007754e44ee, other: 0xa8f0c21bfadded54), [p1]) }
        static func savedCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.SavedCount_other", pluralHashes: .init(zeroHolder: 0x0dbf4e79c6fad62e, zero: 0x511dd68c88f01b46, one: 0x494386f45b5cac5a, two: 0xfa84436362475030, few: 0x9b0002c462bf8d1e, many: 0x57c14df3d3fc7b4f, other: 0xd3ebe50957bdabfe), [p1]) }
        static func voiceCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.VoiceCount_other", pluralHashes: .init(zeroHolder: 0x303c514007397e64, zero: 0xdfe9217c056688c5, one: 0x292f710c755f0d8d, two: 0x44424f9b14c3367d, few: 0x2f3f517fc93b9bf8, many: 0x6ffef389a5e0f53a, other: 0x2741e91686f847e2), [p1]) }
    }

    enum shortcutsController {
        static var chatSearchMessages: String { Localization.translate(key: "ShortcutsController.Chat.SearchMessages", hash: 0x40d39b2fced3e4a1) }
    }

    enum slowMode {
        static var forwardCommentError: String { Localization.translate(key: "SlowMode.ForwardComment.Error", hash: 0xf728dbba32b1747a) }
        static var tooLongError: String { Localization.translate(key: "SlowMode.TooLong.Error", hash: 0x8ffdcc24658324c1) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static var listSpendTopupUnavailable: String { Localization.translate(key: "Star.List.SpendTopupUnavailable", hash: 0x10cacc1c058ca7da) }
        static func purchaseBalance(_ p1: String) -> String { Localization.translate(key: "Star.Purchase.Balance", hash: 0x5b6f3c6f1415720c, [p1]) }
        static func transactionAvailabilityOf(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Star.Transaction.Availability.Of", hash: 0x8c056ce94aa8c198, [p1, p2]) }
        static func transactionReleasedBy(_ p1: String) -> String { Localization.translate(key: "Star.Transaction.Released.By", hash: 0x75c3a60d43831cba, [p1]) }
    }

    enum starGift {
        static func auctionStartsIn(_ p1: String) -> String { Localization.translate(key: "StarGift.Auction.StartsIn", hash: 0xeb70c6b2df5dfe26, [p1]) }
    }

    enum stars {
        static var giftServiceInfo: String { Localization.translate(key: "Stars.Gift.ServiceInfo", hash: 0xcb7c56f89d4bc303) }
        static func starGiftTextConvertedIncoming(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Converted.Incoming", hash: 0x48965334765d2161, [p1]) }
        static func starGiftTextConvertedOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Converted.Outgoing", hash: 0x7e02f8365f811f94, [p1, p2]) }
        static func starGiftTextIncoming(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Incoming", hash: 0x9903dcaddebcd240, [p1]) }
        static func starGiftTextIncomingChannel(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Incoming.Channel", hash: 0x27a2b99d50481ece, [p1]) }
        static var starGiftTextKeptOnPageIncoming: String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Incoming", hash: 0xe01b345938bdde5c) }
        static func starGiftTextKeptOnPageOutgoing(_ p1: String) -> String { Localization.translate(key: "Stars.StarGift.Text.KeptOnPage.Outgoing", hash: 0x7c8d61bb22a7999d, [p1]) }
        static func starGiftTextOutgoing(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Stars.StarGift.Text.Outgoing", hash: 0xc093190ff87f94b4, [p1, p2]) }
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

    enum suggestPostPanel {
        static var textAnytime: String { Localization.translate(key: "SuggestPostPanel.Text.Anytime", hash: 0x69f0304f88794081) }
        static func textFreeAndDate(_ p1: String) -> String { Localization.translate(key: "SuggestPostPanel.Text.FreeAndDate", hash: 0xcb1f285a4b664299, [p1]) }
        static var textOfferPrice: String { Localization.translate(key: "SuggestPostPanel.Text.OfferPrice", hash: 0x7415720cac4ee892) }
        static func textPriceAndDate(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SuggestPostPanel.Text.PriceAndDate", hash: 0x48ff9f2eed9ac463, [p1, p2]) }
        static var titleEdit: String { Localization.translate(key: "SuggestPostPanel.Title.Edit", hash: 0x3a48b4156c3f27c6) }
        static var titleNew: String { Localization.translate(key: "SuggestPostPanel.Title.New", hash: 0xa54a8d8d6b407ab2) }
        static var titleSuggest: String { Localization.translate(key: "SuggestPostPanel.Title.Suggest", hash: 0xd47079097533fc8c) }
    }

    enum supergroup {
        static var deleteRestrictionBanUser: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser", hash: 0x7691f50721cef064) }
        static var deleteRestrictionBanUserMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser.Multi", hash: 0xb493e8fe4faa7671) }
        static var deleteRestrictionDeleteAllMessages: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages", hash: 0xeff648c2a0b16818) }
        static var deleteRestrictionDeleteAllMessagesMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages.Multi", hash: 0x9bdf3ebe8eb9b00e) }
        static var deleteRestrictionDeleteMessage: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteMessage", hash: 0xd2279f3437df8193) }
        static var deleteRestrictionDeleteMessageMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteMessage.Multi", hash: 0x532b4dee9dbfb088) }
        static func deleteRestrictionMultiTitle(_ p1: Int) -> String { Localization.translate(key: "Supergroup.DeleteRestriction.MultiTitle_other", pluralHashes: .init(zeroHolder: 0x6ce5c7099aa63e4c, zero: 0x52824dabcf0481cd, one: 0x9350350653272e0e, two: 0xda8242078713e2b6, few: 0x35e85394278253f3, many: 0x143e7cfb3b897b8f, other: 0xce4ac3f15e63461d), [p1]) }
        static var deleteRestrictionProceed: String { Localization.translate(key: "Supergroup.DeleteRestriction.Proceed", hash: 0xb064472ad842a85f) }
        static var deleteRestrictionReportSpam: String { Localization.translate(key: "Supergroup.DeleteRestriction.ReportSpam", hash: 0x8df4636fb1bc2b8b) }
        static var deleteRestrictionRestrictUser: String { Localization.translate(key: "Supergroup.DeleteRestriction.RestrictUser", hash: 0x0fdb86613f8f4b08) }
        static var deleteRestrictionRestrictUserMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.RestrictUser.Multi", hash: 0x9b60e6d6d8ac0e3f) }
        static var deleteRestrictionTitle: String { Localization.translate(key: "Supergroup.DeleteRestriction.Title", hash: 0xbccef01175f617fc) }
    }

    enum textUtils {
        static func joinedViaCommunity(_ p1: String) -> String { Localization.translate(key: "TextUtils.JoinedViaCommunity", hash: 0xc82fc1a13f973f3a, [p1]) }
        static var joinedViaCommunityYou: String { Localization.translate(key: "TextUtils.JoinedViaCommunityYou", hash: 0xf0ade0a61bc25751) }
        static var removedFromCommunity: String { Localization.translate(key: "TextUtils.RemovedFromCommunity", hash: 0x44066a196d83fe9c) }
    }

    enum textView {
        static var transformBold: String { Localization.translate(key: "TextView.Transform.Bold", hash: 0x25677ce2da826f08) }
        static var transformCode: String { Localization.translate(key: "TextView.Transform.Code", hash: 0xdcc1b95f0357505c) }
        static var transformItalic: String { Localization.translate(key: "TextView.Transform.Italic", hash: 0xae23dc044897d03c) }
        static var transformQuote: String { Localization.translate(key: "TextView.Transform.Quote", hash: 0xfc0cad4050c0e47d) }
        static var transformSpoiler: String { Localization.translate(key: "TextView.Transform.Spoiler", hash: 0xab4fe9d5d8f6e3b5) }
        static var transformStrikethrough: String { Localization.translate(key: "TextView.Transform.Strikethrough", hash: 0xf0bf75c228a09d84) }
        static var transformUnderline: String { Localization.translate(key: "TextView.Transform.Underline", hash: 0x012fe699176fd594) }
    }

    enum time {
        static var at: String { Localization.translate(key: "Time.at", hash: 0xca97664d66f9448d) }
        static var today: String { Localization.translate(key: "Time.today", hash: 0xac919a2e213e0d58) }
        static func todayAt(_ p1: String) -> String { Localization.translate(key: "Time.TodayAt", hash: 0xb34460f358c5804f, [p1]) }
        static var yesterday: String { Localization.translate(key: "Time.yesterday", hash: 0x919a68e7e6edee19) }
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

    enum touchBar {
        static var attach: String { Localization.translate(key: "TouchBar.Attach", hash: 0x2f7f086f2eb6c790) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceChat {
        static var chatStartNew: String { Localization.translate(key: "VoiceChat.Chat.StartNew", hash: 0x7e73c32d850a28f5) }
        static var chatStartNewOK: String { Localization.translate(key: "VoiceChat.Chat.StartNew.OK", hash: 0x81d0edd1c8a2972b) }
    }

    enum voiceOver {
        static var attachMedia: String { Localization.translate(key: "VoiceOver.AttachMedia", hash: 0x58db88fc18f1cecf) }
        static var botKeyboard: String { Localization.translate(key: "VoiceOver.BotKeyboard", hash: 0x33d6503c115c58c8) }
        static var chatAnimatedSticker: String { Localization.translate(key: "VoiceOver.Chat.AnimatedSticker", hash: 0x525f6ea7181a6567) }
        static func chatAnimatedStickerFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.AnimatedStickerFrom", hash: 0xe572f5c760482ac8, [p1]) }
        static var chatAnonymousPoll: String { Localization.translate(key: "VoiceOver.Chat.AnonymousPoll", hash: 0x35121198628dfbd2) }
        static func chatAnonymousPollFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.AnonymousPollFrom", hash: 0x5957552410640c9a, [p1]) }
        static func chatCaption(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.Caption", hash: 0x24f3cfad7c8f0bf9, [p1]) }
        static var chatContact: String { Localization.translate(key: "VoiceOver.Chat.Contact", hash: 0x38c6554f6bdf96a0) }
        static func chatContactFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.ContactFrom", hash: 0xd1151d54a46927fb, [p1]) }
        static func chatContactOrganization(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.ContactOrganization", hash: 0x26f7c89131813fdf, [p1]) }
        static var chatContactPhoneNumber: String { Localization.translate(key: "VoiceOver.Chat.ContactPhoneNumber", hash: 0x7db0cad8db43350f) }
        static func chatContactPhoneNumberCount(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.ContactPhoneNumberCount_other", pluralHashes: .init(zeroHolder: 0x31f8a5d89cd92a8c, zero: 0x077a9ca30c735ee3, one: 0xbd70bbb31f98fc49, two: 0xb74deb049ca48247, few: 0xb2213c2069bcf9e5, many: 0x641313966e02e803, other: 0x0798e944d264d9ef), [p1]) }
        static func chatDuration(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.Duration", hash: 0x4bfde18bbf020597, [p1]) }
        static var chatEditor: String { Localization.translate(key: "VoiceOver.Chat.Editor", hash: 0x75a394b48aec96cb) }
        static var chatFailed: String { Localization.translate(key: "VoiceOver.Chat.Failed", hash: 0x3d740a966ecfd7f3) }
        static var chatFile: String { Localization.translate(key: "VoiceOver.Chat.File", hash: 0x66bebe7bcfb9a4d5) }
        static func chatFileFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.FileFrom", hash: 0x224346dd9c71a145, [p1]) }
        static func chatForwardedFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.ForwardedFrom", hash: 0x8e87799da87857a0, [p1]) }
        static var chatForwardedFromYou: String { Localization.translate(key: "VoiceOver.Chat.ForwardedFromYou", hash: 0x01817606134b72bf) }
        static var chatMediaResults: String { Localization.translate(key: "VoiceOver.Chat.MediaResults", hash: 0x0505cb6bf212d69a) }
        static var chatMessage: String { Localization.translate(key: "VoiceOver.Chat.Message", hash: 0xd8f3d522fdb1224f) }
        static var chatMusic: String { Localization.translate(key: "VoiceOver.Chat.Music", hash: 0x6e34d52aac58ee77) }
        static func chatMusicFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.MusicFrom", hash: 0xd2fda39868bc7505, [p1]) }
        static func chatMusicTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "VoiceOver.Chat.MusicTitle", hash: 0xa29274fde7c46969, [p1, p2]) }
        static var chatNotPlayedByRecipient: String { Localization.translate(key: "VoiceOver.Chat.NotPlayedByRecipient", hash: 0xa96da8ce9b9a5d4e) }
        static var chatNotPlayedByRecipients: String { Localization.translate(key: "VoiceOver.Chat.NotPlayedByRecipients", hash: 0x1029ef664bbb9740) }
        static var chatOpenHint: String { Localization.translate(key: "VoiceOver.Chat.OpenHint", hash: 0x9d8afe21270b5afb) }
        static var chatOptionSelected: String { Localization.translate(key: "VoiceOver.Chat.OptionSelected", hash: 0xacd95581f35047e2) }
        static var chatPagePreview: String { Localization.translate(key: "VoiceOver.Chat.PagePreview", hash: 0x1a7648aedf7f2b8e) }
        static var chatPhoto: String { Localization.translate(key: "VoiceOver.Chat.Photo", hash: 0x9e8110938a3d9c98) }
        static func chatPhotoFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.PhotoFrom", hash: 0x5b0c4ae32622f959, [p1]) }
        static var chatPlayHint: String { Localization.translate(key: "VoiceOver.Chat.PlayHint", hash: 0x240295fe3194c147) }
        static var chatPlayedByRecipient: String { Localization.translate(key: "VoiceOver.Chat.PlayedByRecipient", hash: 0xf96fdc93ef9924e6) }
        static var chatPlayedByRecipients: String { Localization.translate(key: "VoiceOver.Chat.PlayedByRecipients", hash: 0x37c680fbf175339e) }
        static var chatPoll: String { Localization.translate(key: "VoiceOver.Chat.Poll", hash: 0xccd905c2b9d5e50e) }
        static var chatPollFinalResults: String { Localization.translate(key: "VoiceOver.Chat.PollFinalResults", hash: 0x312819441c532137) }
        static func chatPollFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.PollFrom", hash: 0xf435d228a3fb1d3e, [p1]) }
        static var chatPollNoVotes: String { Localization.translate(key: "VoiceOver.Chat.PollNoVotes", hash: 0x5b60e4f71720a0d9) }
        static func chatPollOptionCount(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.PollOptionCount_other", pluralHashes: .init(zeroHolder: 0xb6b2562e061fec06, zero: 0x781f3141b518b2a4, one: 0xb90f57b1b541b255, two: 0xafd5d2fcb641cd97, few: 0xb69cd806ecd93c08, many: 0xa41c3a1d86fd449b, other: 0x25103899b3b5147a), [p1]) }
        static var chatPollVotes: String { Localization.translate(key: "VoiceOver.Chat.PollVotes", hash: 0x23a62c88c0f21873) }
        static func chatPollVotesOther(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.PollVotes_other", pluralHashes: .init(zeroHolder: 0x81e277c13dc52225, zero: 0x3d80e6bcd4a04efa, one: 0x26fa9d1fe1aeeb03, two: 0xcbf6a35f9648b13f, few: 0xae3c62216e0c820c, many: 0xf066c64de3a21588, other: 0xae822b2b5edc6fe0), [p1]) }
        static var chatRecord: String { Localization.translate(key: "VoiceOver.Chat.Record", hash: 0xc1517cf237119e3b) }
        static var chatRecordModeHint: String { Localization.translate(key: "VoiceOver.Chat.RecordModeHint", hash: 0x7ce66cf52c844ecc) }
        static var chatRecordModeVideoMessage: String { Localization.translate(key: "VoiceOver.Chat.RecordModeVideoMessage", hash: 0xe664a3f96fdc761f) }
        static var chatRecordModeVoiceMessage: String { Localization.translate(key: "VoiceOver.Chat.RecordModeVoiceMessage", hash: 0xe61eff5716edf5b7) }
        static var chatReply: String { Localization.translate(key: "VoiceOver.Chat.Reply", hash: 0xfca02e2c0cafd3d2) }
        static func chatReplyFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.ReplyFrom", hash: 0x455535614f37ae73, [p1]) }
        static var chatReplyToYourMessage: String { Localization.translate(key: "VoiceOver.Chat.ReplyToYourMessage", hash: 0xfe4fffdf3de4fc2e) }
        static func chatReplyingToMessage(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.ReplyingToMessage", hash: 0xe165ebf16c6836d0, [p1]) }
        static var chatSearchByMember: String { Localization.translate(key: "VoiceOver.Chat.SearchByMember", hash: 0xea7f9f6b6820f4b8) }
        static var chatSeenByRecipient: String { Localization.translate(key: "VoiceOver.Chat.SeenByRecipient", hash: 0x4e2a617d516925f6) }
        static var chatSeenByRecipients: String { Localization.translate(key: "VoiceOver.Chat.SeenByRecipients", hash: 0x23c9a0032ebe4ce8) }
        static var chatSelected: String { Localization.translate(key: "VoiceOver.Chat.Selected", hash: 0x73a4b4a718492b2d) }
        static var chatSendAs: String { Localization.translate(key: "VoiceOver.Chat.SendAs", hash: 0xdaf1b85d1384d74a) }
        static var chatSending: String { Localization.translate(key: "VoiceOver.Chat.Sending", hash: 0xe58002dab5ab1943) }
        static func chatSize(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.Size", hash: 0xf45a35f84e37bd85, [p1]) }
        static var chatStakeAmounts: String { Localization.translate(key: "VoiceOver.Chat.StakeAmounts", hash: 0x3e939f6857cb6fea) }
        static var chatSticker: String { Localization.translate(key: "VoiceOver.Chat.Sticker", hash: 0x005883c3086f8297) }
        static func chatStickerFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.StickerFrom", hash: 0x3fb9cd7fc1f80cde, [p1]) }
        static var chatStop: String { Localization.translate(key: "VoiceOver.Chat.Stop", hash: 0x5f8a69b8f9e7d6e0) }
        static var chatSwitchTopicsView: String { Localization.translate(key: "VoiceOver.Chat.SwitchTopicsView", hash: 0xdfa084eacf4a179c) }
        static func chatTitle(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.Title", hash: 0xfe9e85b8d91811a2, [p1]) }
        static var chatTranscriptionHide: String { Localization.translate(key: "VoiceOver.Chat.Transcription.Hide", hash: 0xc031cb67f94280af) }
        static var chatTranscriptionTranscribe: String { Localization.translate(key: "VoiceOver.Chat.Transcription.Transcribe", hash: 0xd0671aa2cdf9c168) }
        static var chatTranscriptionTranscribePremium: String { Localization.translate(key: "VoiceOver.Chat.Transcription.TranscribePremium", hash: 0x117ab5e70eb4acd7) }
        static var chatUnknown: String { Localization.translate(key: "VoiceOver.Chat.Unknown", hash: 0x522e7d44ac850c86) }
        static func chatUnreadMessages(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.UnreadMessages_other", pluralHashes: .init(zeroHolder: 0x233fff467b67265f, zero: 0x50fd96e3f2617ee4, one: 0xd1177e06ad7973b8, two: 0x1d6523fba919eb18, few: 0x714c6c8bb71e1f50, many: 0xb7733770d3c09c0d, other: 0x1641f2e260c902c8), [p1]) }
        static func chatUnreadMessagesOne(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Chat.UnreadMessages_one", hash: 0xd1177e06ad7973b8, [p1]) }
        static var chatVideo: String { Localization.translate(key: "VoiceOver.Chat.Video", hash: 0x7495e664f55a86a6) }
        static func chatVideoFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.VideoFrom", hash: 0x5fc10fe7d4f49c26, [p1]) }
        static var chatVideoMessage: String { Localization.translate(key: "VoiceOver.Chat.VideoMessage", hash: 0x4e4993f79603fd5c) }
        static func chatVideoMessageFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.VideoMessageFrom", hash: 0x2bcf05fcb5f969d4, [p1]) }
        static var chatVoiceMessage: String { Localization.translate(key: "VoiceOver.Chat.VoiceMessage", hash: 0x398e3b75ced5fca1) }
        static func chatVoiceMessageFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.VoiceMessageFrom", hash: 0x403073b4a1f9da18, [p1]) }
        static var chatYourAnimatedSticker: String { Localization.translate(key: "VoiceOver.Chat.YourAnimatedSticker", hash: 0x10da54e522184f31) }
        static var chatYourAnonymousPoll: String { Localization.translate(key: "VoiceOver.Chat.YourAnonymousPoll", hash: 0x04da3991858b90f6) }
        static var chatYourContact: String { Localization.translate(key: "VoiceOver.Chat.YourContact", hash: 0x051295a3bedb7f4b) }
        static var chatYourFile: String { Localization.translate(key: "VoiceOver.Chat.YourFile", hash: 0x6c2bbb79dbc4c3de) }
        static var chatYourMessage: String { Localization.translate(key: "VoiceOver.Chat.YourMessage", hash: 0x5aa59d78bdf68557) }
        static var chatYourMusic: String { Localization.translate(key: "VoiceOver.Chat.YourMusic", hash: 0x28b3985e917e1211) }
        static var chatYourPhoto: String { Localization.translate(key: "VoiceOver.Chat.YourPhoto", hash: 0x219fe5de40fe68da) }
        static var chatYourPoll: String { Localization.translate(key: "VoiceOver.Chat.YourPoll", hash: 0x3e237cd64ae8d3ae) }
        static var chatYourSticker: String { Localization.translate(key: "VoiceOver.Chat.YourSticker", hash: 0x1f677c5a50b91d6a) }
        static var chatYourVideo: String { Localization.translate(key: "VoiceOver.Chat.YourVideo", hash: 0xc5bd97b88ad93cab) }
        static var chatYourVideoMessage: String { Localization.translate(key: "VoiceOver.Chat.YourVideoMessage", hash: 0x0f7690e71fe7ada1) }
        static var chatYourVoiceMessage: String { Localization.translate(key: "VoiceOver.Chat.YourVoiceMessage", hash: 0x67f948af22a87f32) }
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonBotMenu: String { Localization.translate(key: "VoiceOver.Common.BotMenu", hash: 0x4d752d45b25f2550) }
        static var commonCalendar: String { Localization.translate(key: "VoiceOver.Common.Calendar", hash: 0x1c2708415f26395b) }
        static var commonCall: String { Localization.translate(key: "VoiceOver.Common.Call", hash: 0x96280bd1f9411082) }
        static var commonCancel: String { Localization.translate(key: "VoiceOver.Common.Cancel", hash: 0x80d05453abbc7f4d) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonCollapse: String { Localization.translate(key: "VoiceOver.Common.Collapse", hash: 0xf755e16f47b11028) }
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
        static var commonCurrency: String { Localization.translate(key: "VoiceOver.Common.Currency", hash: 0x75ce945803404534) }
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var commonDone: String { Localization.translate(key: "VoiceOver.Common.Done", hash: 0x1e5c550b4fcd195b) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonExpand: String { Localization.translate(key: "VoiceOver.Common.Expand", hash: 0xe03d74a2edd97911) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonFile: String { Localization.translate(key: "VoiceOver.Common.File", hash: 0x9918581b0ebd50e4) }
        static var commonGift: String { Localization.translate(key: "VoiceOver.Common.Gift", hash: 0x24df779dbcbe762a) }
        static var commonInfo: String { Localization.translate(key: "VoiceOver.Common.Info", hash: 0xa0a7947335b909fa) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonLocation: String { Localization.translate(key: "VoiceOver.Common.Location", hash: 0xac6aef8d5fba7039) }
        static var commonMentions: String { Localization.translate(key: "VoiceOver.Common.Mentions", hash: 0x3c18ab6b90e3be26) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonMusic: String { Localization.translate(key: "VoiceOver.Common.Music", hash: 0xe1c35924079ff4b0) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonNotSelected: String { Localization.translate(key: "VoiceOver.Common.NotSelected", hash: 0x268cc34a021ce27c) }
        static var commonOptions: String { Localization.translate(key: "VoiceOver.Common.Options", hash: 0xe98848e19e09cbd9) }
        static var commonPause: String { Localization.translate(key: "VoiceOver.Common.Pause", hash: 0x7d79834c965487b8) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonPinned: String { Localization.translate(key: "VoiceOver.Common.Pinned", hash: 0x202552adf3522fa7) }
        static var commonPlay: String { Localization.translate(key: "VoiceOver.Common.Play", hash: 0x18fafe915ff1e13a) }
        static var commonPlaybackPosition: String { Localization.translate(key: "VoiceOver.Common.PlaybackPosition", hash: 0x8e12d421c098b79d) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonScrollToBottom: String { Localization.translate(key: "VoiceOver.Common.ScrollToBottom", hash: 0xa8dd7f71d53f9124) }
        static var commonScrollUp: String { Localization.translate(key: "VoiceOver.Common.ScrollUp", hash: 0x810187cf7a8feb8c) }
        static var commonSearch: String { Localization.translate(key: "VoiceOver.Common.Search", hash: 0x84f706b2a146648e) }
        static var commonSelect: String { Localization.translate(key: "VoiceOver.Common.Select", hash: 0xcbf0d0cb93fe14de) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonSettings: String { Localization.translate(key: "VoiceOver.Common.Settings", hash: 0x80dde176c354be0f) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
        static var commonSticker: String { Localization.translate(key: "VoiceOver.Common.Sticker", hash: 0x061db21fe4377450) }
        static var commonStories: String { Localization.translate(key: "VoiceOver.Common.Stories", hash: 0xa65a1dc21dbeab92) }
        static var commonTranslate: String { Localization.translate(key: "VoiceOver.Common.Translate", hash: 0x36b920aeccdb2652) }
        static var commonUnreadReactions: String { Localization.translate(key: "VoiceOver.Common.UnreadReactions", hash: 0x6029c8f07e2ee1c3) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
        static var commonVoiceMessage: String { Localization.translate(key: "VoiceOver.Common.VoiceMessage", hash: 0x2b00799f801419c1) }
        static var discardPreparedContent: String { Localization.translate(key: "VoiceOver.DiscardPreparedContent", hash: 0x6d3e3a219be0235b) }
        static var messageContextDelete: String { Localization.translate(key: "VoiceOver.MessageContextDelete", hash: 0xb94074d3e36a05ac) }
        static var messageContextForward: String { Localization.translate(key: "VoiceOver.MessageContextForward", hash: 0xf1fcb743df0972f4) }
        static var messageContextOpenMessageMenu: String { Localization.translate(key: "VoiceOver.MessageContextOpenMessageMenu", hash: 0xc62bd8c0e57dba35) }
        static var messageContextReply: String { Localization.translate(key: "VoiceOver.MessageContextReply", hash: 0xf5ade79e63ec4084) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
        static var messageSelectionButtonTag: String { Localization.translate(key: "VoiceOver.MessageSelectionButtonTag", hash: 0xf8cdac1cd4fdee4a) }
        static var richEditorAICompose: String { Localization.translate(key: "VoiceOver.RichEditor.AICompose", hash: 0x2a895c76ed0560e8) }
        static var richEditorButtonPreview: String { Localization.translate(key: "VoiceOver.RichEditor.ButtonPreview", hash: 0x5cb28635b95739a2) }
        static var richEditorFormulaResult: String { Localization.translate(key: "VoiceOver.RichEditor.FormulaResult", hash: 0x0f671a2465d8d52b) }
        static var richEditorList: String { Localization.translate(key: "VoiceOver.RichEditor.List", hash: 0xda8969856c46e94f) }
        static var scheduledMessages: String { Localization.translate(key: "VoiceOver.ScheduledMessages", hash: 0x78a508a16135c82b) }
        static var selfDestructTimerOff: String { Localization.translate(key: "VoiceOver.SelfDestructTimerOff", hash: 0xc8af06a0ecd36114) }
        static func selfDestructTimerOn(_ p1: String) -> String { Localization.translate(key: "VoiceOver.SelfDestructTimerOn", hash: 0xc2d72dd619150f8e, [p1]) }
        static var silentPostOff: String { Localization.translate(key: "VoiceOver.SilentPostOff", hash: 0x0546e1ed0f80f4f5) }
        static var silentPostOn: String { Localization.translate(key: "VoiceOver.SilentPostOn", hash: 0x202eae7c12c261ca) }
        static var stickers: String { Localization.translate(key: "VoiceOver.Stickers", hash: 0xf12728c65bdfc639) }
        static var suggestPost: String { Localization.translate(key: "VoiceOver.SuggestPost", hash: 0xf1819c6166c853a4) }
    }

    enum webApp {
        static func attachDoenstExist(_ p1: String) -> String { Localization.translate(key: "WebApp.Attach.DoenstExist", hash: 0xd42132a7e529eca8, [p1]) }
        static func attachSuccess(_ p1: String) -> String { Localization.translate(key: "WebApp.Attach.Success", hash: 0xb753071b9fff5c9e, [p1]) }
    }

    enum webBot {
        static func accountDesclaimerDesc(_ p1: String) -> String { Localization.translate(key: "WebBot.Account.Desclaimer.Desc", hash: 0x347be7233789709b, [p1]) }
        static var accountDisclaimerOK: String { Localization.translate(key: "WebBot.Account.Disclaimer.OK", hash: 0xe5828380ee5a4a28) }
        static var accountDisclaimerText: String { Localization.translate(key: "WebBot.Account.Disclaimer.Text", hash: 0x47a32b088ba29b4b) }
        static var accountDisclaimerThird: String { Localization.translate(key: "WebBot.Account.Disclaimer.Third", hash: 0x4140d86d37ba44d6) }
        static var accountDisclaimerTitle: String { Localization.translate(key: "WebBot.Account.Disclaimer.Title", hash: 0xa73a28f1a9191287) }
    }

    enum welcomeMessage {
        static var emptyText: String { Localization.translate(key: "WelcomeMessage.Empty.Text", hash: 0xf109473d6e6b2ded) }
        static var emptyTitle: String { Localization.translate(key: "WelcomeMessage.Empty.Title", hash: 0xfbc24df43024dd80) }
        static var inputPlaceholder: String { Localization.translate(key: "WelcomeMessage.InputPlaceholder", hash: 0xd1503eefb67bfb88) }
        static func limitReached(_ p1: Int) -> String { Localization.translate(key: "WelcomeMessage.LimitReached", hash: 0xb6eaa1d00dd23ac7, [p1]) }
        static func onlyVisibleTo(_ p1: String) -> String { Localization.translate(key: "WelcomeMessage.OnlyVisibleTo", hash: 0x5bfe813f427698af, [p1]) }
        static var onlyVisibleToYou: String { Localization.translate(key: "WelcomeMessage.OnlyVisibleToYou", hash: 0xc1e29e620310a9bf) }
    }

    enum wp {
        static var layoutViewBotInvitation: String { Localization.translate(key: "WP.Layout.ViewBotInvitation", hash: 0x24c90e06cf7c0955) }
    }
}
