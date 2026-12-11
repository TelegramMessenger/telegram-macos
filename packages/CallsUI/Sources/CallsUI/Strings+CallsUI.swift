import Foundation
import Localization

enum L {
    enum call {
        static var cameraError: String { Localization.translate(key: "Call.Camera.Error", hash: 0xcbb8cf597f74c4a0) }
        static var confirmDiscardCallHeader: String { Localization.translate(key: "Call.Confirm.Discard.Call.Header", hash: 0xf761d40e96ae8bfc) }
        static func confirmDiscardCallToCallText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Call.Confirm.Discard.Call.ToCall.Text", hash: 0x9ca4ca8d4f2a52eb, [p1, p2]) }
        static func confirmDiscardCallToVoiceText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Call.Confirm.Discard.Call.ToVoice.Text", hash: 0xa3432d3f3f83ad98, [p1, p2]) }
        static var confirmDiscardVoiceHeader: String { Localization.translate(key: "Call.Confirm.Discard.Voice.Header", hash: 0xecf4379eab83195b) }
        static func confirmDiscardVoiceToCallText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Call.Confirm.Discard.Voice.ToCall.Text", hash: 0x364cc520efc6a029, [p1, p2]) }
        static func confirmDiscardVoiceToVoiceText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Call.Confirm.Discard.Voice.ToVoice.Text", hash: 0xe76af7606179c1bf, [p1, p2]) }
        static var groupCall: String { Localization.translate(key: "Call.GroupCall", hash: 0xd917f4e3a65dd55f) }
        static var mute: String { Localization.translate(key: "Call.Mute", hash: 0xd0bde0a36f71be98) }
        static func participantVersionOutdatedError(_ p1: String) -> String { Localization.translate(key: "Call.ParticipantVersionOutdatedError", hash: 0xfef96d3100ae9b1f, [p1]) }
        static func privacyErrorMessage(_ p1: String) -> String { Localization.translate(key: "Call.PrivacyErrorMessage", hash: 0xa00d2c91abecd688, [p1]) }
        static var ratingModalNotNow: String { Localization.translate(key: "Call.RatingModal.NotNow", hash: 0x6983473c3807e5b6) }
        static var ratingModalText: String { Localization.translate(key: "Call.RatingModal.Text", hash: 0xf536abf765222acf) }
        static var recentIncoming: String { Localization.translate(key: "Call.Recent.Incoming", hash: 0xbc6a992a974b1a3e) }
        static var recentMissed: String { Localization.translate(key: "Call.Recent.Missed", hash: 0x66e0e5d14dc4da60) }
        static var recentOutgoing: String { Localization.translate(key: "Call.Recent.Outgoing", hash: 0xb639b94e1a57c45e) }
        static var sameDeviceError: String { Localization.translate(key: "Call.SameDevice.Error", hash: 0x2f7f511ad06f55a5) }
        static var screenError: String { Localization.translate(key: "Call.Screen.Error", hash: 0x86111ce7b1ec92fc) }
        static func shortMinutes(_ p1: Int) -> String { Localization.translate(key: "Call.ShortMinutes_other", pluralHashes: .init(zeroHolder: 0xba86a87ec3e378dc, zero: 0x26257755dad39c3a, one: 0x7b4d2fc7fa5a67f8, two: 0x30ad049dfdde29c2, few: 0xe653b317dc876fc8, many: 0x49aac44562e3249e, other: 0xb9b6e4ddec3bef34), [p1]) }
        static func shortSeconds(_ p1: Int) -> String { Localization.translate(key: "Call.ShortSeconds_other", pluralHashes: .init(zeroHolder: 0x500c10938185fbe9, zero: 0x547ac9158e06761b, one: 0x4dc9cffbd7ede888, two: 0xcfb16aab2abd022c, few: 0x6e4bcdeac86efd99, many: 0x73da5f64fba5fe40, other: 0x34ba9d21e511447d), [p1]) }
        static var statusGroupCall: String { Localization.translate(key: "Call.Status.GroupCall", hash: 0x01c7937b51bf36d3) }
        static var undefinedError: String { Localization.translate(key: "Call.UndefinedError", hash: 0x77418691c1cb38c6) }
    }

    enum callFeedback {
        static var addComment: String { Localization.translate(key: "CallFeedback.AddComment", hash: 0x2a54e590ba345694) }
        static var includeLogs: String { Localization.translate(key: "CallFeedback.IncludeLogs", hash: 0x1caf645e83d58e2c) }
        static var includeLogsInfo: String { Localization.translate(key: "CallFeedback.IncludeLogsInfo", hash: 0x9fa544272efe345e) }
        static var reasonDistortedSpeech: String { Localization.translate(key: "CallFeedback.ReasonDistortedSpeech", hash: 0x91b8d8ca25a77d13) }
        static var reasonDropped: String { Localization.translate(key: "CallFeedback.ReasonDropped", hash: 0xb367e50a4422b63e) }
        static var reasonEcho: String { Localization.translate(key: "CallFeedback.ReasonEcho", hash: 0x562cbce82fe84eff) }
        static var reasonInterruption: String { Localization.translate(key: "CallFeedback.ReasonInterruption", hash: 0x2567d6622b92788a) }
        static var reasonNoise: String { Localization.translate(key: "CallFeedback.ReasonNoise", hash: 0x09596da3041f2010) }
        static var reasonSilentLocal: String { Localization.translate(key: "CallFeedback.ReasonSilentLocal", hash: 0x34d12d72b9cdcff5) }
        static var reasonSilentRemote: String { Localization.translate(key: "CallFeedback.ReasonSilentRemote", hash: 0x7474a5b1384b2c8d) }
        static var title: String { Localization.translate(key: "CallFeedback.Title", hash: 0x6072bf6d61729d3d) }
        static var videoReasonDistorted: String { Localization.translate(key: "CallFeedback.VideoReasonDistorted", hash: 0x22ef20368e7bf7a5) }
        static var videoReasonLowQuality: String { Localization.translate(key: "CallFeedback.VideoReasonLowQuality", hash: 0xfabecac6a9b42e6a) }
        static var whatWentWrong: String { Localization.translate(key: "CallFeedback.WhatWentWrong", hash: 0xe807f83feee9f1b2) }
    }

    enum callSettings {
        static var cameraTitle: String { Localization.translate(key: "CallSettings.Camera.Title", hash: 0x04f1704afe2d136e) }
        static var deviceDefault: String { Localization.translate(key: "CallSettings.Device.Default", hash: 0xfc8a9d09accc31e7) }
        static var inputLevel: String { Localization.translate(key: "CallSettings.InputLevel", hash: 0x2a0f6a216f03c8e7) }
        static var inputText: String { Localization.translate(key: "CallSettings.Input.Text", hash: 0x2d219d6d14b76c2e) }
        static var inputTitle: String { Localization.translate(key: "CallSettings.Input.Title", hash: 0x3a0f9589c9a45c7a) }
        static var title: String { Localization.translate(key: "CallSettings.Title", hash: 0x20681bd5637ee1bc) }
    }

    enum channel {
        static var revokeLink: String { Localization.translate(key: "Channel.RevokeLink", hash: 0x61e3b099a71e7c8e) }
    }

    enum chat {
        static var channelBadge: String { Localization.translate(key: "Chat.ChannelBadge", hash: 0x2005c15c2d90dce8) }
        static func headerVoiceChatStartsIn(_ p1: String) -> String { Localization.translate(key: "Chat.Header.VoiceChat.StartsIn", hash: 0x6f32f486cf1f84a8, [p1]) }
        static var voiceChatJoinLinkOK: String { Localization.translate(key: "Chat.VoiceChat.JoinLink.OK", hash: 0x2374a7c56945dd98) }
        static func voiceChatJoinLinkParticipants(_ p1: Int) -> String { Localization.translate(key: "Chat.VoiceChat.JoinLink.Participants_other", pluralHashes: .init(zeroHolder: 0x271f3eeef2c4fcf3, zero: 0xce3be16bde2d6a67, one: 0x92377e1ef86e2d89, two: 0xc4be4d4b57d33d00, few: 0x270816b55c41b49f, many: 0x8dca5e15b57073f5, other: 0xfc0d31745056588b), [p1]) }
        static var voiceChatJoinLinkTitle: String { Localization.translate(key: "Chat.VoiceChat.JoinLink.Title", hash: 0xa39d30d9ee3b15c7) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum displayMeAs {
        static var alone: String { Localization.translate(key: "DisplayMeAs.Alone", hash: 0xad79d10dfe1e29aa) }
        static var aloneDesc: String { Localization.translate(key: "DisplayMeAs.Alone.Desc", hash: 0x225e876053e086fd) }
        static func continueAs(_ p1: String) -> String { Localization.translate(key: "DisplayMeAs.ContinueAs", hash: 0x715f5c4c50000626, [p1]) }
        static var modernStart: String { Localization.translate(key: "DisplayMeAs.Modern.Start", hash: 0xbba4b46fec04f2b7) }
        static var personalAccount: String { Localization.translate(key: "DisplayMeAs.PersonalAccount", hash: 0xb6a2c024be6dc300) }
        static var scheduled: String { Localization.translate(key: "DisplayMeAs.Scheduled", hash: 0xdcaf1ef0f30537b5) }
        static func scheduledDesc(_ p1: String) -> String { Localization.translate(key: "DisplayMeAs.Scheduled.Desc", hash: 0x2861101434c4871a, [p1]) }
        static var text: String { Localization.translate(key: "DisplayMeAs.Text", hash: 0x149a2a6e388d7f2a) }
        static var textGroup: String { Localization.translate(key: "DisplayMeAs.Text.Group", hash: 0x3c530b1b5c92c1c4) }
        static var title: String { Localization.translate(key: "DisplayMeAs.Title", hash: 0x205ed871d54580b4) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
    }

    enum giftLink {
        static var rowDate: String { Localization.translate(key: "GiftLink.Row.Date", hash: 0x484020e4842b6504) }
    }

    enum groupCall {
        static var inviteLinkBasic: String { Localization.translate(key: "GroupCall.InviteLink.Basic", hash: 0x3a105e3c8b8f5111) }
        static var inviteLinkRevoked: String { Localization.translate(key: "GroupCall.InviteLink.Revoked", hash: 0x5d9dd243f065c8cb) }
        static var inviteLinkShare: String { Localization.translate(key: "GroupCall.InviteLink.Share", hash: 0x91bd03b4c4798480) }
        static var inviteLinkTitle: String { Localization.translate(key: "GroupCall.InviteLink.Title", hash: 0x53c4ccd0af749187) }
        static var inviteLinksBeFirst: String { Localization.translate(key: "GroupCall.InviteLinks.BeFirst", hash: 0x6856faafa209f40d) }
        static var inviteLinksCopyLink: String { Localization.translate(key: "GroupCall.InviteLinks.CopyLink", hash: 0x43612fa5e08318d2) }
        static var inviteLinksInvited: String { Localization.translate(key: "GroupCall.InviteLinks.Invited", hash: 0xa3fa51d8369fc574) }
        static var inviteLinksShareLink: String { Localization.translate(key: "GroupCall.InviteLinks.ShareLink", hash: 0xd834491265a9521e) }
        static var inviteNotAvailable: String { Localization.translate(key: "GroupCall.Invite.NotAvailable", hash: 0x780e0c295e6cd093) }
        static func joinDouble(_ p1: String, _ p2: String) -> String { Localization.translate(key: "GroupCall.Join.Double", hash: 0xd154e1409bed686d, [p1, p2]) }
        static func joinMultiple(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "GroupCall.Join.Multiple", hash: 0x32a68a00f8af2dd6, [p1, p2, p3]) }
        static func joinMultipleOthers(_ p1: Int) -> String { Localization.translate(key: "GroupCall.Join.Multiple.Others_other", pluralHashes: .init(zeroHolder: 0x0ee94b865575c32c, zero: 0xb71b1322839da1c5, one: 0xf10ffc54964ebf48, two: 0x3b95888ac2452154, few: 0x404adbfcae8f7326, many: 0xf5d0934c7ebad9e0, other: 0x1b14778c4a21eb22), [p1]) }
        static var joinNone: String { Localization.translate(key: "GroupCall.Join.None", hash: 0xece3860a7bfaab3f) }
        static func joinSingle(_ p1: String) -> String { Localization.translate(key: "GroupCall.Join.Single", hash: 0xefc82139e3ddb762, [p1]) }
        static var joinTitle: String { Localization.translate(key: "GroupCall.Join.Title", hash: 0x3b92110a1fd1de5d) }
        static var titleViewLiveCaptions: String { Localization.translate(key: "GroupCall.TitleView.LiveCaptions", hash: 0xdad68d5665373b79) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var send: String { Localization.translate(key: "Modal.Send", hash: 0xdd61767489acc34f) }
        static var yes: String { Localization.translate(key: "Modal.Yes", hash: 0xadcb56e3dab8a06a) }
    }

    enum passcode {
        static var or: String { Localization.translate(key: "Passcode.Or", hash: 0x16e80ffb22210cd0) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var reportStory: String { Localization.translate(key: "Peer.ReportStory", hash: 0xee11e438f93230e7) }
    }

    enum recentCalls {
        static var delete: String { Localization.translate(key: "RecentCalls.Delete", hash: 0x32c4b41a8313a166) }
        static var deleteCalls: String { Localization.translate(key: "RecentCalls.DeleteCalls", hash: 0xcfbeb4bc2364c8db) }
        static func deleteForMeAnd(_ p1: String) -> String { Localization.translate(key: "RecentCalls.DeleteForMeAnd", hash: 0x79999fcd41010bec, [p1]) }
        static var deleteHeader: String { Localization.translate(key: "RecentCalls.DeleteHeader", hash: 0x82711fb9c6945178) }
        static var empty: String { Localization.translate(key: "RecentCalls.Empty", hash: 0x472f85b2e6fa4f27) }
        static var newCall: String { Localization.translate(key: "RecentCalls.NewCall", hash: 0x67ee5ce7294e5e50) }
        static var newCallLink: String { Localization.translate(key: "RecentCalls.NewCallLink", hash: 0x788a07e4146faa4a) }
        static var newCallOK: String { Localization.translate(key: "RecentCalls.NewCall.OK", hash: 0x810e3068e8278078) }
        static var recentCalls: String { Localization.translate(key: "RecentCalls.RecentCalls", hash: 0xfc099c4e781cb720) }
    }

    enum requestAcces {
        static var errorConirmSettings: String { Localization.translate(key: "RequestAcces.Error.Conirm.Settings", hash: 0x5275074c351b6b24) }
        static var errorHaveNotAccessCall: String { Localization.translate(key: "RequestAcces.Error.HaveNotAccess.Call", hash: 0xd17e5d5514140331) }
    }

    enum scheduleController {
        static var at: String { Localization.translate(key: "ScheduleController.at", hash: 0xd0b39e4936c0fac2) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum stats {
        static func showMore(_ p1: Int) -> String { Localization.translate(key: "Stats.ShowMore_other", pluralHashes: .init(zeroHolder: 0xd7420be30009edac, zero: 0x1db5ad7ef556eaa3, one: 0x505683b3bc1de875, two: 0x12494df9691ba15c, few: 0x488ec1cf54809b0e, many: 0xcbbf1088906f660a, other: 0xafc04e20db3d6057), [p1]) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum uiControlActions {
        static var telegramIsLockedWithAPasscode: String { Localization.translate(key: "UIControlActions.TelegramIsLockedWithAPasscode", hash: 0xeedf31c1ca7c44ca) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
        static var you: String { Localization.translate(key: "You", hash: 0x108b5930b6deaf12) }
    }

    enum voiceChat {
        static var inviteChannelsTitle: String { Localization.translate(key: "VoiceChat.Invite.Channels.Title", hash: 0xe588616da6bc3f35) }
        static func joinAsChannel(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.JoinAs.Channel_other", pluralHashes: .init(zeroHolder: 0x88c27852345eda22, zero: 0x7f93d3b3b8a10ac0, one: 0x309741ee453303ad, two: 0x404baf0dac66061e, few: 0x8386026c2a8b74c6, many: 0xe95668c284f17423, other: 0x06947e2584efd5bd), [p1]) }
        static func joinAsGroup(_ p1: Int) -> String { Localization.translate(key: "VoiceChat.JoinAs.Group_other", pluralHashes: .init(zeroHolder: 0xe25b26cb64f5005f, zero: 0xc283373d733df21b, one: 0x77c25266e74fe9f3, two: 0x3c87b31e151d594d, few: 0x4bfbc1b073bead8f, many: 0x5029929dbfae72b0, other: 0x7d57d1628156547e), [p1]) }
        static var screenShareUnavailable: String { Localization.translate(key: "VoiceChat.ScreenShare.Unavailable", hash: 0x5096697010e36eec) }
        static var settingsOutput: String { Localization.translate(key: "VoiceChat.Settings.Output", hash: 0xce0b6e31c825eee4) }
        static var settingsOutputDevice: String { Localization.translate(key: "VoiceChat.Settings.Output.Device", hash: 0xb2f69ccb8f38f373) }
        static var videoShareUnavailable: String { Localization.translate(key: "VoiceChat.VideoShare.Unavailable", hash: 0xbe8516a68add88a3) }
        static var videoVideoSource: String { Localization.translate(key: "VoiceChat.Video.VideoSource", hash: 0x496c12669549a85d) }
    }

    enum voiceOver {
        static func callsRatingStars(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Calls.RatingStars_other", pluralHashes: .init(zeroHolder: 0xbc38efed87fc25da, zero: 0xe830751a38a3dd84, one: 0xb15958f1a1d920a8, two: 0xebaa07ec2b9adf9a, few: 0x0c95207d9dd555e5, many: 0x4ca64f89992bd403, other: 0xae4377fcb33e1a4c), [p1]) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonDate: String { Localization.translate(key: "VoiceOver.Common.Date", hash: 0xf16034e0079e29d9) }
        static var commonEndCall: String { Localization.translate(key: "VoiceOver.Common.EndCall", hash: 0x050e2e3fe8cd7be2) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static func commonPageOf(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "VoiceOver.Common.PageOf", hash: 0x7e072d437008ff2a, [p1, p2]) }
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
    }
}
