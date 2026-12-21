import Foundation
import Localization

enum L {
    enum affiliateProgram {
        static var durationLifetime: String { Localization.translate(key: "AffiliateProgram.DurationLifetime", hash: 0xdb41228ff2a03cc1) }
        static var off: String { Localization.translate(key: "AffiliateProgram.Off", hash: 0x1ccb7c728b77a132) }
    }

    enum agent {
        static var pickerControllerReasoningEffort: String { Localization.translate(key: "Agent.PickerController.ReasoningEffort", hash: 0x39eb590c94f311d3) }
    }

    enum alert {
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
    }

    enum botInfo {
        static var launchInfo: String { Localization.translate(key: "BotInfo.LaunchInfo", hash: 0x83f664197ea0db21) }
        static var launchInfoPrivacyUrl: String { Localization.translate(key: "BotInfo.LaunchInfo.PrivacyUrl", hash: 0xf0d9bc0b41174250) }
        static func launchInfoUser(_ p1: String) -> String { Localization.translate(key: "BotInfo.LaunchInfo.User", hash: 0x60547dcc7d8157e4, [p1]) }
        static var openApp: String { Localization.translate(key: "BotInfo.OpenApp", hash: 0xf6a61b008aa9a00a) }
    }

    enum channel {
        static var addBotAsAdmin: String { Localization.translate(key: "Channel.AddBotAsAdmin", hash: 0x8cf7708e77e55fc0) }
        static var addBotErrorHaveRights: String { Localization.translate(key: "Channel.AddBotErrorHaveRights", hash: 0xd78d1f5d72e9d34c) }
    }

    enum channelInfo {
        static var fakeWarning: String { Localization.translate(key: "ChannelInfo.FakeWarning", hash: 0xa32ad45c3b2409c4) }
        static var scamWarning: String { Localization.translate(key: "ChannelInfo.ScamWarning", hash: 0xf852e133a5936de0) }
    }

    enum chat {
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
        static func confirmDeleteForEveryone(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteForEveryone_other", pluralHashes: .init(zeroHolder: 0xa8e47343f27cc811, zero: 0x7d1a3e07ce4553e0, one: 0x4b698cc537827604, two: 0x75dd9a832ec2e2ae, few: 0xea3298222d5774f9, many: 0xc348b45ef6e8d381, other: 0x28846a02e84740b7), [p1]) }
        static func confirmDeleteMessages1(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteMessages1_other", pluralHashes: .init(zeroHolder: 0x011951d0daf1b122, zero: 0x6a1c448527568b4c, one: 0xc3c4787ea9e246c1, two: 0x090cad0794ea4001, few: 0x0affa1b0f0413d29, many: 0x24a6237651fa9a45, other: 0xab52720fc3cbc063), [p1]) }
        static var confirmDeleteMessagesForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteMessagesForEveryone", hash: 0x5ea76f7ad6fc0a8a) }
        static var confirmDeleteScopeForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteScope.ForEveryone", hash: 0xd0704555fb66f9cc) }
        static var confirmDeleteScopeForMe: String { Localization.translate(key: "Chat.Confirm.DeleteScope.ForMe", hash: 0x6395f13f24918e11) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
        static func secretChatPremiumRequired(_ p1: String) -> String { Localization.translate(key: "Chat.SecretChat.PremiumRequired", hash: 0xf4b17afc61b597fd, [p1]) }
    }

    enum communityInfo {
        static var community: String { Localization.translate(key: "CommunityInfo.Community", hash: 0x0667c70b2b732c80) }
        static func communityWithChats(_ p1: Int) -> String { Localization.translate(key: "CommunityInfo.CommunityWithChats_other", pluralHashes: .init(zeroHolder: 0x48d3229feb26b5bc, zero: 0xea57182fcad924e9, one: 0xb2ca3a4d74fdff50, two: 0x389b7a85679cc0d0, few: 0x7a039a97027eb212, many: 0x990d15f80a38048d, other: 0xc6e381853e8c879a), [p1]) }
    }

    enum confirm {
        static func addBotToGroup(_ p1: String) -> String { Localization.translate(key: "Confirm.AddBotToGroup", hash: 0xa771a2f4652096fc, [p1]) }
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum groupInfo {
        static var addGroupToCommunity: String { Localization.translate(key: "GroupInfo.AddGroupToCommunity", hash: 0xe70a46d1b8a588f3) }
        static var fakeWarning: String { Localization.translate(key: "GroupInfo.FakeWarning", hash: 0x0c327442ad7afeb5) }
        static var remove: String { Localization.translate(key: "GroupInfo.Remove", hash: 0x7ed9e927bc003970) }
        static var removeGroupFromCommunity: String { Localization.translate(key: "GroupInfo.RemoveGroupFromCommunity", hash: 0x75e30ce78f81d995) }
        static var removeGroupFromCommunityConfirm: String { Localization.translate(key: "GroupInfo.RemoveGroupFromCommunityConfirm", hash: 0xc441aaa3acecb2be) }
        static var scamWarning: String { Localization.translate(key: "GroupInfo.ScamWarning", hash: 0xec2bbf8e1e93ffa6) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum inAppLinks {
        static var confirmOpenExternalHeader: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.Header", hash: 0x2eaf1370d813de4b) }
        static func confirmOpenExternalNew(_ p1: String) -> String { Localization.translate(key: "InAppLinks.Confirm.OpenExternalNew", hash: 0x156b5863556d75c8, [p1]) }
        static var confirmOpenExternalOK: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.OK", hash: 0xbd07a9a13acda299) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedWidgets: String { Localization.translate(key: "Lockdown.Blocked.Widgets", hash: 0x7ff0c1beb0899b59) }
        static var confirmLoadWidgetBotInfo: String { Localization.translate(key: "Lockdown.Confirm.LoadWidgetBotInfo", hash: 0xa8ab049e303132d3) }
        static var widgetRowItemLoadWidget: String { Localization.translate(key: "Lockdown.WidgetRowItem.LoadWidget", hash: 0x344f029cc2edcac2) }
        static var widgetRowItemLoadWidgetTitle: String { Localization.translate(key: "Lockdown.WidgetRowItem.LoadWidgetTitle", hash: 0x4450fa2d599bae94) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum newContact {
        static var phoneHidden: String { Localization.translate(key: "NewContact.Phone.Hidden", hash: 0x824f3b9d77832a7c) }
    }

    enum peer {
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
    }

    enum peerInfo {
        static var about: String { Localization.translate(key: "PeerInfo.about", hash: 0x0c13563f409f47f2) }
        static var addContact: String { Localization.translate(key: "PeerInfo.AddContact", hash: 0x0db7304988396fa7) }
        static var addMember: String { Localization.translate(key: "PeerInfo.AddMember", hash: 0x395434fa9de35fe2) }
        static var administrators: String { Localization.translate(key: "PeerInfo.Administrators", hash: 0x92515fe47fd7ccdd) }
        static var anonymousPhone: String { Localization.translate(key: "PeerInfo.AnonymousPhone", hash: 0x9794f1e45c2b38dd) }
        static var bio: String { Localization.translate(key: "PeerInfo.bio", hash: 0xf3a60914dc08bf4e) }
        static var birthday: String { Localization.translate(key: "PeerInfo.birthday", hash: 0x92f5c7f277388715) }
        static var blockUser: String { Localization.translate(key: "PeerInfo.BlockUser", hash: 0x14bed85752394735) }
        static var botAddTo: String { Localization.translate(key: "PeerInfo.BotAddTo", hash: 0x171291120ae17f36) }
        static var botAddToInfo: String { Localization.translate(key: "PeerInfo.BotAddTo.Info", hash: 0x7e4ccb6867167e8c) }
        static var botAffiliate: String { Localization.translate(key: "PeerInfo.BotAffiliate", hash: 0xab1a3484122270bd) }
        static var botEditBalance: String { Localization.translate(key: "PeerInfo.BotEdit.Balance", hash: 0x5a6b87e8a127f384) }
        static var botEditStarsBalanceNew: String { Localization.translate(key: "PeerInfo.BotEdit.StarsBalance_New", hash: 0xf4f9f12eaab7d246) }
        static func botEditStarsCount(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.BotEdit.StarsCount_other", pluralHashes: .init(zeroHolder: 0xa0f807a1f3144dc8, zero: 0xf562f6fb890e3e20, one: 0xd21c7381c1933418, two: 0x2aa6560ca64b655b, few: 0xd1e0cb29efa97452, many: 0xbfd56f9edf689ddd, other: 0xd47be6c210beb9e3), [p1]) }
        static var botEditTonBalance: String { Localization.translate(key: "PeerInfo.BotEdit.TonBalance", hash: 0x0d10ee3e4b9b0eb0) }
        static var botPermissionsGeo: String { Localization.translate(key: "PeerInfo.BotPermissions.Geo", hash: 0x5e24878a718dc92a) }
        static var botPermissionsHeader: String { Localization.translate(key: "PeerInfo.BotPermissions.Header", hash: 0x641693a6c39d3dfd) }
        static var botPermissionsStatus: String { Localization.translate(key: "PeerInfo.BotPermissions.Status", hash: 0xe13021f3926596a9) }
        static var businessLocation: String { Localization.translate(key: "PeerInfo.Business.Location", hash: 0xea6330f0c6ea8d16) }
        static var confirmAdd: String { Localization.translate(key: "PeerInfo.Confirm.Add", hash: 0xc91ae2a10d5d4134) }
        static func confirmAddMember(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMember", hash: 0x13fcef4ece8c5f9b, [p1]) }
        static func confirmAddMembers1(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMembers1_other", pluralHashes: .init(zeroHolder: 0x999aea324aa3a044, zero: 0x4a9a101c27b8c5ba, one: 0x0ef2dc8644343cbd, two: 0xacf036c3dec63bd9, few: 0xce6e687164bce8dc, many: 0x6975e32caf26181e, other: 0xb2d64c1d94bdf7d6), [p1]) }
        static var confirmDeleteContact: String { Localization.translate(key: "PeerInfo.Confirm.DeleteContact", hash: 0x41091452c92ff23d) }
        static var confirmSecretChatHeader: String { Localization.translate(key: "PeerInfo.Confirm.SecretChat.Header", hash: 0x374feb354ceb8d6a) }
        static var confirmSecretChatOK: String { Localization.translate(key: "PeerInfo.Confirm.SecretChat.OK", hash: 0x6d53d6bbcfe3dbbe) }
        static func confirmStartSecretChat(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.StartSecretChat", hash: 0x0a94a177e88739b4, [p1]) }
        static var encryptionKey: String { Localization.translate(key: "PeerInfo.EncryptionKey", hash: 0xc821c14c07ab11ce) }
        static var fake: String { Localization.translate(key: "PeerInfo.fake", hash: 0xe402128faeb01e3c) }
        static var fakeWarning: String { Localization.translate(key: "PeerInfo.FakeWarning", hash: 0x28deeed0ffb39950) }
        static var info: String { Localization.translate(key: "PeerInfo.info", hash: 0x03c89ac94840f60f) }
        static var notesCopy: String { Localization.translate(key: "PeerInfo.NotesCopy", hash: 0x3c07c6622a7ee402) }
        static var notesDescription: String { Localization.translate(key: "PeerInfo.NotesDescription", hash: 0x206fff5e0332d0f9) }
        static var notesLabel: String { Localization.translate(key: "PeerInfo.NotesLabel", hash: 0x689e83720651bf76) }
        static var personalChannelTitle: String { Localization.translate(key: "PeerInfo.PersonalChannel.Title", hash: 0xc8e5576c6977d7f0) }
        static var phone: String { Localization.translate(key: "PeerInfo.Phone", hash: 0x1e7859deaaeded37) }
        static var recentActions: String { Localization.translate(key: "PeerInfo.RecentActions", hash: 0xbb2acdc34b84885e) }
        static var removeChannelCommunity: String { Localization.translate(key: "PeerInfo.RemoveChannelCommunity", hash: 0x7d6f821c73ba3954) }
        static var removeChannelConfirm: String { Localization.translate(key: "PeerInfo.RemoveChannelConfirm", hash: 0x06326c4ffb791ffb) }
        static var removedUsers: String { Localization.translate(key: "PeerInfo.RemovedUsers", hash: 0xeaab587566881be8) }
        static var reportReaction: String { Localization.translate(key: "PeerInfo.ReportReaction", hash: 0x24a49840d9b43c24) }
        static var restartBot: String { Localization.translate(key: "PeerInfo.RestartBot", hash: 0x89cffc84391ebdc3) }
        static var scam: String { Localization.translate(key: "PeerInfo.scam", hash: 0x7c644f4d07434e5a) }
        static var scamWarning: String { Localization.translate(key: "PeerInfo.ScamWarning", hash: 0x16254ceceedd5eae) }
        static var sharedMedia: String { Localization.translate(key: "PeerInfo.SharedMedia", hash: 0x9dc1a1ba0b060d0c) }
        static var sharelink: String { Localization.translate(key: "PeerInfo.sharelink", hash: 0x12ce06069c77283b) }
        static var statAndBoosts: String { Localization.translate(key: "PeerInfo.StatAndBoosts", hash: 0x27da1be9bfafa854) }
        static var stopBot: String { Localization.translate(key: "PeerInfo.StopBot", hash: 0xad567aa237f29287) }
        static var subscribers: String { Localization.translate(key: "PeerInfo.Subscribers", hash: 0xcbd96088177ac2e0) }
        static var unblockUser: String { Localization.translate(key: "PeerInfo.UnblockUser", hash: 0xb410a534081cdc3f) }
        static func unofficialClientText(_ p1: String) -> String { Localization.translate(key: "PeerInfo.UnofficialClient.Text", hash: 0xa1e4d5f516c4bacc, [p1]) }
        static var verificationInfoChannel: String { Localization.translate(key: "PeerInfo.VerificationInfo.Channel", hash: 0x6edfa28dbeae5529) }
        static var verificationInfoGroup: String { Localization.translate(key: "PeerInfo.VerificationInfo.Group", hash: 0xfa4967e780413ff5) }
        static var verifyAccounts: String { Localization.translate(key: "PeerInfo.VerifyAccounts", hash: 0x7d0c64e0218d94e4) }
    }

    enum report {
        static func complicatedPeerTitle(_ p1: String) -> String { Localization.translate(key: "Report.Complicated.Peer.Title", hash: 0xb4e0882c79e7ea53, [p1]) }
    }

    enum selectPeers {
        static var titleSearchMembers: String { Localization.translate(key: "SelectPeers.Title.SearchMembers", hash: 0xd8090c2198fed639) }
        static var titleSelectGroupOrChannel: String { Localization.translate(key: "SelectPeers.Title.SelectGroupOrChannel", hash: 0x42ff6bf080f04bff) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum supergroup {
        static var deleteRestrictionBanUser: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser", hash: 0x7691f50721cef064) }
        static var deleteRestrictionDeleteAllMessages: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages", hash: 0xeff648c2a0b16818) }
        static var deleteRestrictionDeleteMessage: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteMessage", hash: 0xd2279f3437df8193) }
        static var deleteRestrictionReportSpam: String { Localization.translate(key: "Supergroup.DeleteRestriction.ReportSpam", hash: 0x8df4636fb1bc2b8b) }
        static var deleteRestrictionTitle: String { Localization.translate(key: "Supergroup.DeleteRestriction.Title", hash: 0xbccef01175f617fc) }
    }

    enum text {
        static var copy: String { Localization.translate(key: "Text.Copy", hash: 0x20da3902280f6905) }
        static var copyLabelAbout: String { Localization.translate(key: "Text.CopyLabel_About", hash: 0xea6612deac26fd68) }
        static var copyLabelBio: String { Localization.translate(key: "Text.CopyLabel_Bio", hash: 0xfd8aeebe111ca482) }
        static var copyLabelPhoneNumber: String { Localization.translate(key: "Text.CopyLabel_PhoneNumber", hash: 0xbfc6e63c115ca980) }
        static var copyLabelShareLink: String { Localization.translate(key: "Text.CopyLabel_ShareLink", hash: 0xe78b71eca3e6109e) }
        static var copyText: String { Localization.translate(key: "Text.CopyText", hash: 0x965b32076d873ab7) }
    }

    enum timer {
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum userInfo {
        static var addBotToCommunity: String { Localization.translate(key: "UserInfo.AddBotToCommunity", hash: 0x91be079fbb7450a0) }
        static var addBotToCommunityInfo: String { Localization.translate(key: "UserInfo.AddBotToCommunityInfo", hash: 0xffcdc99d51b0d257) }
        static var entriesAddAPIKey: String { Localization.translate(key: "UserInfo.Entries.AddAPIKey", hash: 0x573dfee8b03b5334) }
        static var entriesChatbotSetup: String { Localization.translate(key: "UserInfo.Entries.ChatbotSetup", hash: 0xd1dcef7b72fbcc93) }
        static var entriesCurrentBotOwner: String { Localization.translate(key: "UserInfo.Entries.CurrentBotOwner", hash: 0x282ac02606bae305) }
        static var entriesInviteToBot: String { Localization.translate(key: "UserInfo.Entries.InviteToBot", hash: 0xfc2bf72c6ae57864) }
        static var entriesInvitedBy: String { Localization.translate(key: "UserInfo.Entries.InvitedBy", hash: 0xd7b59dd03f00ffc3) }
        static var entriesUnavailable: String { Localization.translate(key: "UserInfo.Entries.Unavailable", hash: 0xd9c2f96627b2532c) }
        static var managedBotCreatedBy: String { Localization.translate(key: "UserInfo.ManagedBotCreatedBy", hash: 0x9db24175af518a8e) }
        static var removeBotFromCommunity: String { Localization.translate(key: "UserInfo.RemoveBotFromCommunity", hash: 0x613a82cc0d6b1e2d) }
        static var removeBotFromCommunityButton: String { Localization.translate(key: "UserInfo.RemoveBotFromCommunityButton", hash: 0xfbcc2195950edad5) }
        static func resetPhotoConfirm(_ p1: String) -> String { Localization.translate(key: "UserInfo.ResetPhoto.Confirm", hash: 0xc91d3238d7e75846, [p1]) }
        static var resetPhotoConfirmOK: String { Localization.translate(key: "UserInfo.ResetPhoto.Confirm.OK", hash: 0xdec11b3aa08636ac) }
        static func setPhotoInfo(_ p1: String) -> String { Localization.translate(key: "UserInfo.SetPhoto.Info", hash: 0x8b76a101fc0367b6, [p1]) }
    }

    enum videoAvatar {
        static var chooseDescChannel: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Channel", hash: 0x3dd31c089f981f98) }
        static var chooseDescGroup: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Group", hash: 0xea25b87d3e1299e4) }
    }
}
