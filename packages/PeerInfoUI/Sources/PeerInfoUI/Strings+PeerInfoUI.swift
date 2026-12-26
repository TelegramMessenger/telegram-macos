import Foundation
import Localization

enum L {
    enum agent {
        static var pickerControllerReasoningEffort: String { Localization.translate(key: "Agent.PickerController.ReasoningEffort", hash: 0x39eb590c94f311d3) }
    }

    enum alert {
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
    }

    enum botInfo {
        static var openApp: String { Localization.translate(key: "BotInfo.OpenApp", hash: 0xf6a61b008aa9a00a) }
    }

    enum channel {
        static var addBotAsAdmin: String { Localization.translate(key: "Channel.AddBotAsAdmin", hash: 0x8cf7708e77e55fc0) }
        static var addBotErrorHaveRights: String { Localization.translate(key: "Channel.AddBotErrorHaveRights", hash: 0xd78d1f5d72e9d34c) }
    }

    enum chat {
        static func confirmDeleteMessages1(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteMessages1_other", pluralHashes: .init(zeroHolder: 0x011951d0daf1b122, zero: 0x6a1c448527568b4c, one: 0xc3c4787ea9e246c1, two: 0x090cad0794ea4001, few: 0x0affa1b0f0413d29, many: 0x24a6237651fa9a45, other: 0xab52720fc3cbc063), [p1]) }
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

    enum groupInfo {
        static var remove: String { Localization.translate(key: "GroupInfo.Remove", hash: 0x7ed9e927bc003970) }
        static var removeGroupFromCommunity: String { Localization.translate(key: "GroupInfo.RemoveGroupFromCommunity", hash: 0x75e30ce78f81d995) }
        static var removeGroupFromCommunityConfirm: String { Localization.translate(key: "GroupInfo.RemoveGroupFromCommunityConfirm", hash: 0xc441aaa3acecb2be) }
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

    enum peer {
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
    }

    enum peerInfo {
        static var addMember: String { Localization.translate(key: "PeerInfo.AddMember", hash: 0x395434fa9de35fe2) }
        static var businessLocation: String { Localization.translate(key: "PeerInfo.Business.Location", hash: 0xea6330f0c6ea8d16) }
        static var confirmAdd: String { Localization.translate(key: "PeerInfo.Confirm.Add", hash: 0xc91ae2a10d5d4134) }
        static func confirmAddMember(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMember", hash: 0x13fcef4ece8c5f9b, [p1]) }
        static func confirmAddMembers1(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMembers1_other", pluralHashes: .init(zeroHolder: 0x999aea324aa3a044, zero: 0x4a9a101c27b8c5ba, one: 0x0ef2dc8644343cbd, two: 0xacf036c3dec63bd9, few: 0xce6e687164bce8dc, many: 0x6975e32caf26181e, other: 0xb2d64c1d94bdf7d6), [p1]) }
        static var confirmDeleteContact: String { Localization.translate(key: "PeerInfo.Confirm.DeleteContact", hash: 0x41091452c92ff23d) }
        static var confirmSecretChatHeader: String { Localization.translate(key: "PeerInfo.Confirm.SecretChat.Header", hash: 0x374feb354ceb8d6a) }
        static var confirmSecretChatOK: String { Localization.translate(key: "PeerInfo.Confirm.SecretChat.OK", hash: 0x6d53d6bbcfe3dbbe) }
        static func confirmStartSecretChat(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Confirm.StartSecretChat", hash: 0x0a94a177e88739b4, [p1]) }
        static var personalChannelTitle: String { Localization.translate(key: "PeerInfo.PersonalChannel.Title", hash: 0xc8e5576c6977d7f0) }
        static var removeChannelCommunity: String { Localization.translate(key: "PeerInfo.RemoveChannelCommunity", hash: 0x7d6f821c73ba3954) }
        static var removeChannelConfirm: String { Localization.translate(key: "PeerInfo.RemoveChannelConfirm", hash: 0x06326c4ffb791ffb) }
        static var sharedMedia: String { Localization.translate(key: "PeerInfo.SharedMedia", hash: 0x9dc1a1ba0b060d0c) }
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
        static var deleteRestrictionBanUserMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser.Multi", hash: 0xb493e8fe4faa7671) }
        static var deleteRestrictionDeleteAllMessages: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages", hash: 0xeff648c2a0b16818) }
        static var deleteRestrictionDeleteAllMessagesMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages.Multi", hash: 0x9bdf3ebe8eb9b00e) }
        static var deleteRestrictionDeleteMessage: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteMessage", hash: 0xd2279f3437df8193) }
        static var deleteRestrictionDeleteMessageMulti: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteMessage.Multi", hash: 0x532b4dee9dbfb088) }
        static var deleteRestrictionReportSpam: String { Localization.translate(key: "Supergroup.DeleteRestriction.ReportSpam", hash: 0x8df4636fb1bc2b8b) }
        static var deleteRestrictionTitle: String { Localization.translate(key: "Supergroup.DeleteRestriction.Title", hash: 0xbccef01175f617fc) }
    }

    enum text {
        static var copyText: String { Localization.translate(key: "Text.CopyText", hash: 0x965b32076d873ab7) }
    }

    enum userInfo {
        static var removeBotFromCommunity: String { Localization.translate(key: "UserInfo.RemoveBotFromCommunity", hash: 0x613a82cc0d6b1e2d) }
        static func resetPhotoConfirm(_ p1: String) -> String { Localization.translate(key: "UserInfo.ResetPhoto.Confirm", hash: 0xc91d3238d7e75846, [p1]) }
        static var resetPhotoConfirmOK: String { Localization.translate(key: "UserInfo.ResetPhoto.Confirm.OK", hash: 0xdec11b3aa08636ac) }
        static func setPhotoInfo(_ p1: String) -> String { Localization.translate(key: "UserInfo.SetPhoto.Info", hash: 0x8b76a101fc0367b6, [p1]) }
    }

    enum videoAvatar {
        static var chooseDescChannel: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Channel", hash: 0x3dd31c089f981f98) }
        static var chooseDescGroup: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Group", hash: 0xea25b87d3e1299e4) }
    }
}
