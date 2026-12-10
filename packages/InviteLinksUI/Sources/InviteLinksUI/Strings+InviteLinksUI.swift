import Foundation
import Localization

enum L {
    enum channel {
        static var revokeLinkConfirmHeader: String { Localization.translate(key: "Channel.RevokeLink.Confirm.Header", hash: 0xeb7aa0ae2be26de0) }
        static var revokeLinkConfirmOK: String { Localization.translate(key: "Channel.RevokeLink.Confirm.OK", hash: 0xdab00708be4cc279) }
        static var revokeLinkConfirmText: String { Localization.translate(key: "Channel.RevokeLink.Confirm.Text", hash: 0x531fb2a2b0f76be8) }
    }

    enum channelVisibility {
        static var loading: String { Localization.translate(key: "ChannelVisibility.Loading", hash: 0x182941fab3e4c7fb) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
        static var menuSearch: String { Localization.translate(key: "Context.Menu.Search", hash: 0x3862edfd22edbf02) }
    }

    enum editInvitation {
        static var enterNumber: String { Localization.translate(key: "EditInvitation.EnterNumber", hash: 0x723eb2014b8d9485) }
        static var expiryDate: String { Localization.translate(key: "EditInvitation.ExpiryDate", hash: 0x9b3346c98942592e) }
        static var expiryDesc: String { Localization.translate(key: "EditInvitation.ExpiryDesc", hash: 0xee701608874a7015) }
        static var limitDesc: String { Localization.translate(key: "EditInvitation.LimitDesc", hash: 0xd53e137f35384b7d) }
        static var limitedByCount: String { Localization.translate(key: "EditInvitation.LimitedByCount", hash: 0xa5cf229028e1d1fa) }
        static var limitedByPeriod: String { Localization.translate(key: "EditInvitation.LimitedByPeriod", hash: 0x87faf4a3cfc2cdf0) }
        static var never: String { Localization.translate(key: "EditInvitation.Never", hash: 0x29019274edad5f9b) }
        static var newTitle: String { Localization.translate(key: "EditInvitation.NewTitle", hash: 0x3e193acead929f01) }
        static var numberOfUsers: String { Localization.translate(key: "EditInvitation.NumberOfUsers", hash: 0xc57697cc7f393852) }
        static var okCreate: String { Localization.translate(key: "EditInvitation.OK.Create", hash: 0x9e3c74cbafb67d93) }
        static var requestApproval: String { Localization.translate(key: "EditInvitation.RequestApproval", hash: 0x2ef14568df27f1a1) }
        static var requestApprovalChannelOff: String { Localization.translate(key: "EditInvitation.RequestApproval.Channel.Off", hash: 0xc3ed1a519cca158f) }
        static var requestApprovalChannelOn: String { Localization.translate(key: "EditInvitation.RequestApproval.Channel.On", hash: 0x79a3609af487bd4a) }
        static var save: String { Localization.translate(key: "EditInvitation.Save", hash: 0x230dfc150a449d74) }
        static var titleDesc: String { Localization.translate(key: "EditInvitation.TitleDesc", hash: 0x2ced9cd67247aa41) }
        static var titlePlaceholder: String { Localization.translate(key: "EditInvitation.TitlePlaceholder", hash: 0xfa7cde45cacb77b3) }
        static var unlimited: String { Localization.translate(key: "EditInvitation.Unlimited", hash: 0x1ce2ce2901f8c416) }
    }

    enum exportedInvitation {
        static var contextCopy: String { Localization.translate(key: "ExportedInvitation.Context.Copy", hash: 0xfa2cd3da61702d77) }
        static var contextOpenProfile: String { Localization.translate(key: "ExportedInvitation.Context.OpenProfile", hash: 0x52b5bab25cbc280d) }
        static var done: String { Localization.translate(key: "ExportedInvitation.Done", hash: 0x6d97b41647d1ae63) }
        static var joinedViaFolder: String { Localization.translate(key: "ExportedInvitation.JoinedViaFolder", hash: 0x1c812009db4624cb) }
        static var linkCreatedBy: String { Localization.translate(key: "ExportedInvitation.LinkCreatedBy", hash: 0x36be67276177ac15) }
        static func peopleJoined(_ p1: Int) -> String { Localization.translate(key: "ExportedInvitation.PeopleJoined_other", pluralHashes: .init(zeroHolder: 0x3590cde183a98d47, zero: 0x72b4d18db87a3830, one: 0x2203e53e1500a31b, two: 0xc9171dd6b1fbeace, few: 0x0dd2bd08ec53078a, many: 0x06e5858edd478788, other: 0xf473fd03b84f823c), [p1]) }
        static func peopleRequested(_ p1: Int) -> String { Localization.translate(key: "ExportedInvitation.PeopleRequested_other", pluralHashes: .init(zeroHolder: 0xf07ee432ae838774, zero: 0xa4f7b8bcbc3bf061, one: 0xe1b6724aa778b74d, two: 0xd09df0309793df3b, few: 0x1ca9e20de57776a5, many: 0x5cbf527c94f0a509, other: 0xa1d16d0acf345f14), [p1]) }
        static var title: String { Localization.translate(key: "ExportedInvitation.Title", hash: 0xe89ca9da6a6fab42) }
    }

    enum group {
        static var usersTooMuchError: String { Localization.translate(key: "Group.UsersTooMuchError", hash: 0x8972468b5ac8404c) }
    }

    enum groupInvation {
        static var channelDescription: String { Localization.translate(key: "GroupInvation.ChannelDescription", hash: 0xe00d7fb5a45ce522) }
        static var copyLink: String { Localization.translate(key: "GroupInvation.CopyLink", hash: 0xbf353f7215b77e98) }
        static var groupDescription: String { Localization.translate(key: "GroupInvation.GroupDescription", hash: 0x164949a47cc5bc70) }
        static var revoke: String { Localization.translate(key: "GroupInvation.Revoke", hash: 0x6a339d982162f6f0) }
        static var share: String { Localization.translate(key: "GroupInvation.Share", hash: 0x7bb593d58bae08de) }
    }

    enum inviteFailed {
        static var premiumAction: String { Localization.translate(key: "InviteFailed.Premium.Action", hash: 0xd8e178eb209e3e2c) }
        static func premiumTextMultiple(_ p1: String) -> String { Localization.translate(key: "InviteFailed.Premium.Text.Multiple", hash: 0xd5b0eb3055924040, [p1]) }
        static func premiumTextMultipleAnd(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "InviteFailed.Premium.Text.MultipleAnd_other", pluralHashes: .init(zeroHolder: 0x5a4dfa8caf5544ae, zero: 0x41f3fc37f0f67dc7, one: 0x1bc8389b55e6e410, two: 0x64bd060514515cf4, few: 0xc76a665a98a4e561, many: 0x8715f3eec677530b, other: 0x1fa702bcbca4e67a), [p1, p2]) }
        static func premiumTextSingle(_ p1: String) -> String { Localization.translate(key: "InviteFailed.Premium.Text.Single", hash: 0xa1f188a0c70f04e5, [p1]) }
        static var premiumTitle: String { Localization.translate(key: "InviteFailed.Premium.Title", hash: 0xbc01022bb0d0403d) }
        static func textCantMultiple(_ p1: Int) -> String { Localization.translate(key: "InviteFailed.Text.Cant.Multiple_other", pluralHashes: .init(zeroHolder: 0x246f2633733b95c0, zero: 0x16d30462455a9bea, one: 0xeba20e92fed26a3c, two: 0x2b827695a734cd75, few: 0x3e0207b21ebd0a39, many: 0x7d519d63794c3fe1, other: 0x97d333ecf90c2bac), [p1]) }
        static func textCantSingle(_ p1: String) -> String { Localization.translate(key: "InviteFailed.Text.Cant.Single", hash: 0x45a37b21be9db79e, [p1]) }
        static func textMultiple(_ p1: Int) -> String { Localization.translate(key: "InviteFailed.Text.Multiple_other", pluralHashes: .init(zeroHolder: 0xcb835bb568bba423, zero: 0x3d5cf7b1ca82be5d, one: 0x6a07dc5e89c3f0d0, two: 0x782a45763066c810, few: 0x1af42a341f75af69, many: 0xb05daebc3d4eaa62, other: 0x7c6939aca2bec845), [p1]) }
        static func textSingle(_ p1: String) -> String { Localization.translate(key: "InviteFailed.Text.Single", hash: 0x31d1c3011932f4f7, [p1]) }
        static var title: String { Localization.translate(key: "InviteFailed.Title", hash: 0x6b6bea7bc02577a4) }
    }

    enum inviteLink {
        static func canJoin(_ p1: Int) -> String { Localization.translate(key: "InviteLink.CanJoin_other", pluralHashes: .init(zeroHolder: 0x758f4b61069afceb, zero: 0x8e7502ecc4ae386c, one: 0x1763de7c4db54a39, two: 0x295c962869400ea3, few: 0x6dfc2418b72ee70f, many: 0x058166aa399e6b34, other: 0x172eaddd13401fdd), [p1]) }
        static var createCopied: String { Localization.translate(key: "InviteLink.Create.Copied", hash: 0x999fb8b02d5d814e) }
        static func emptyJoinDesc(_ p1: Int) -> String { Localization.translate(key: "InviteLink.EmptyJoinDesc_other", pluralHashes: .init(zeroHolder: 0x09f41d9e67ce6362, zero: 0x43bc5d25f74c0670, one: 0x255b66dfa343f90d, two: 0x9210ac561e8f5d64, few: 0xbe47b8a46fa3348f, many: 0xb97e91af17fcbe7d, other: 0x38dcf2093d6cf643), [p1]) }
        static func joinedNew(_ p1: Int) -> String { Localization.translate(key: "InviteLink.JoinedNew_other", pluralHashes: .init(zeroHolder: 0x01a05f8bc0e12a5d, zero: 0x81daddd5d61ab742, one: 0x06c1063aec13d55e, two: 0xc1576098de677f12, few: 0x5956e02923318317, many: 0x9884031e6f40d3e0, other: 0xc0f1ce6778ebcbe4), [p1]) }
        static var joinedRevoked: String { Localization.translate(key: "InviteLink.JoinedRevoked", hash: 0xe2e5bab735d5b0f9) }
        static var qrCodeInfoChannel: String { Localization.translate(key: "InviteLink.QrCode.InfoChannel", hash: 0xc7cb0eabfc45afa8) }
        static var qrCodeInfoGroup: String { Localization.translate(key: "InviteLink.QrCode.InfoGroup", hash: 0x7c019d55fe0bd965) }
        static var qrCodeMenuCopyImage: String { Localization.translate(key: "InviteLink.QrCode.MenuCopyImage", hash: 0x220316ee6d80d318) }
        static var qrCodeMenuCopyLink: String { Localization.translate(key: "InviteLink.QrCode.MenuCopyLink", hash: 0xfaad41798a0024b7) }
        static var qrCodeMenuSaveImage: String { Localization.translate(key: "InviteLink.QrCode.MenuSaveImage", hash: 0xfa4384288d942e37) }
        static var qrCodeMenuShare: String { Localization.translate(key: "InviteLink.QrCode.MenuShare", hash: 0xb717dfa2ad3a45fc) }
        static var qrCodeShare: String { Localization.translate(key: "InviteLink.QrCode.Share", hash: 0xb42e658635582caf) }
        static var qrCodeTitle: String { Localization.translate(key: "InviteLink.QrCode.Title", hash: 0xb96518e6bc43b1c9) }
        static func remaining(_ p1: Int) -> String { Localization.translate(key: "InviteLink.Remaining_other", pluralHashes: .init(zeroHolder: 0xaa5b9193fb0616a9, zero: 0x20d6fb69236379a5, one: 0x3c5c38f6f59cf6ea, two: 0xc1539231226b029e, few: 0xc480fa3c48d104ec, many: 0xcf761499586a7dde, other: 0x7acbc7936e6798c7), [p1]) }
        static func requested(_ p1: Int) -> String { Localization.translate(key: "InviteLink.Requested_other", pluralHashes: .init(zeroHolder: 0xf4893267f9f7a007, zero: 0x43b1b9c09cf672ce, one: 0xbe5ee197f6c6bad1, two: 0x336dec600155ae9f, few: 0x014ed8553f268070, many: 0x1b24ae3e6069a768, other: 0x149d64544a05057d), [p1]) }
        static var stickerExpired: String { Localization.translate(key: "InviteLink.Sticker.Expired", hash: 0x9a8d309fc807b119) }
        static var stickerRevoked: String { Localization.translate(key: "InviteLink.Sticker.Revoked", hash: 0xa966f4bd745e8a89) }
        static func stickerTimeLeft(_ p1: String) -> String { Localization.translate(key: "InviteLink.Sticker.TimeLeft", hash: 0xffe42f220dd18482, [p1]) }
        static var subAmountPlaceholder: String { Localization.translate(key: "InviteLink.Sub.Amount.Placeholder", hash: 0x58f27c9851840ca2) }
        static var subFeeHeader: String { Localization.translate(key: "InviteLink.SubFee.Header", hash: 0xe49da9fc70894a0b) }
        static func subFeeMonthly(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "InviteLink.SubFee.Monthly", hash: 0xfc15c696b2fae80e, [p1, p2]) }
        static func subFeeRevenue(_ p1: String) -> String { Localization.translate(key: "InviteLink.SubFee.Revenue", hash: 0x38a0d044dbef878b, [p1]) }
        static var subInfo: String { Localization.translate(key: "InviteLink.Sub.Info", hash: 0xe49fb20a49682f00) }
        static var subInfoEditing: String { Localization.translate(key: "InviteLink.Sub.Info.Editing", hash: 0x481c66a15843ceae) }
        static var subReqApproval: String { Localization.translate(key: "InviteLink.Sub.ReqApproval", hash: 0xe06177d7ec70f276) }
        static var subText: String { Localization.translate(key: "InviteLink.Sub.Text", hash: 0x8603c6948bfb24f6) }
    }

    enum joinLink {
        static var floodError: String { Localization.translate(key: "JoinLink.FloodError", hash: 0x4c9cef38e4f83dd2) }
        static var join: String { Localization.translate(key: "JoinLink.Join", hash: 0x7a0d6ffed248fc9d) }
    }

    enum linkInvation {
        static var channelConfirmRevoke: String { Localization.translate(key: "LinkInvation.Channel.Confirm.Revoke", hash: 0xba41529637ecdc37) }
        static var confirmOk: String { Localization.translate(key: "LinkInvation.Confirm.Ok", hash: 0xdfb8c2f081df3696) }
        static var groupConfirmRevoke: String { Localization.translate(key: "LinkInvation.Group.Confirm.Revoke", hash: 0xc58c77588b668458) }
    }

    enum manageLinks {
        static var additionLinks: String { Localization.translate(key: "ManageLinks.AdditionLinks", hash: 0x8b7024324e8059d2) }
        static func adminPermanentDesc(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ManageLinks.Admin.Permanent.Desc", hash: 0x49ed70efd2d87229, [p1, p2]) }
        static var contextEdit: String { Localization.translate(key: "ManageLinks.Context.Edit", hash: 0x449abfd25f46d717) }
        static var contextQrCode: String { Localization.translate(key: "ManageLinks.Context.QrCode", hash: 0xc6f40813066a95bc) }
        static var contextRevoke: String { Localization.translate(key: "ManageLinks.Context.Revoke", hash: 0x3898f684c9a2b978) }
        static var contextShare: String { Localization.translate(key: "ManageLinks.Context.Share", hash: 0x8c1be7914a31b1e0) }
        static var createNew: String { Localization.translate(key: "ManageLinks.CreateNew", hash: 0xa8f3ea2ff67fe495) }
        static var deleteAll: String { Localization.translate(key: "ManageLinks.DeleteAll", hash: 0xeb1ca44c0515ec2d) }
        static var deleteAllConfirm: String { Localization.translate(key: "ManageLinks.DeleteAll.Confirm", hash: 0xb9b71023720d3f05) }
        static var emptyDesc: String { Localization.translate(key: "ManageLinks.EmptyDesc", hash: 0x100b8962006076d2) }
        static var headerChannelDesc: String { Localization.translate(key: "ManageLinks.Header.Channel.Desc", hash: 0x7522dbe9d28dd763) }
        static var headerGroupDesc: String { Localization.translate(key: "ManageLinks.Header.Group.Desc", hash: 0xfb582cc419489166) }
        static var inviteLink: String { Localization.translate(key: "ManageLinks.InviteLink", hash: 0x54f0ce2a3df71c5e) }
        static var otherAdmins: String { Localization.translate(key: "ManageLinks.OtherAdmins", hash: 0x13f8054cf99b60cf) }
        static var revokedLinks: String { Localization.translate(key: "ManageLinks.RevokedLinks", hash: 0xb56eddcc686f17f2) }
        static func titleCount(_ p1: Int) -> String { Localization.translate(key: "ManageLinks.TitleCount_other", pluralHashes: .init(zeroHolder: 0x5ec9f7dfd0b9f6ee, zero: 0x60f28d732a861308, one: 0x6acd10739ebcb52c, two: 0x212594c186f5a436, few: 0x81e7bd1db3165ecf, many: 0x2bafad1e6cbeb7ef, other: 0x5c752d8214a231a7), [p1]) }
        static var titleNew: String { Localization.translate(key: "ManageLinks.TitleNew", hash: 0x34963e10cb6cf231) }
    }

    enum mark {
        static var fake: String { Localization.translate(key: "Mark.Fake", hash: 0x61f5e5e9760154f9) }
        static var scam: String { Localization.translate(key: "Mark.Scam", hash: 0x06f29d7b9d029cb4) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var reportStory: String { Localization.translate(key: "Peer.ReportStory", hash: 0xee11e438f93230e7) }
        static func statusMember(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Member_other", pluralHashes: .init(zeroHolder: 0x4e0c89800fd4169b, zero: 0x6eb098fbe0a7be4a, one: 0x7486ce378d6dc15c, two: 0x388c5d3ea2598cfc, few: 0xfca0c9f78d108f47, many: 0x58dcfb977a561624, other: 0x5f16edc4826ee504), [p1]) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
    }

    enum premium {
        static var showStatusOr: String { Localization.translate(key: "Premium.ShowStatus.Or", hash: 0xd14952b04123780c) }
    }

    enum requestJoin {
        static var button: String { Localization.translate(key: "RequestJoin.Button", hash: 0x9c2772a3b308d876) }
        static var descChannel: String { Localization.translate(key: "RequestJoin.Desc.Channel", hash: 0x3259baa38485f073) }
        static var descGroup: String { Localization.translate(key: "RequestJoin.Desc.Group", hash: 0x009f0226a111a921) }
        static var listApproveAll: String { Localization.translate(key: "RequestJoin.List.Approve.All", hash: 0xfdcdc485d10b3b72) }
        static var listApproveChannel: String { Localization.translate(key: "RequestJoin.List.Approve.Channel", hash: 0x596c8174dcfae3a7) }
        static var listApproveDismiss: String { Localization.translate(key: "RequestJoin.List.Approve.Dismiss", hash: 0xcde4a2a4ed74edc9) }
        static var listApproveGroup: String { Localization.translate(key: "RequestJoin.List.Approve.Group", hash: 0x4315779528d86c96) }
        static var listDescription: String { Localization.translate(key: "RequestJoin.List.Description", hash: 0x3413321a3cc26363) }
        static var listDismissAll: String { Localization.translate(key: "RequestJoin.List.Dismiss.All", hash: 0x97ec16a6dd36a37f) }
        static var listEmpty1: String { Localization.translate(key: "RequestJoin.List.Empty1", hash: 0xb85f564e6a504e12) }
        static var listEmpty2Channel: String { Localization.translate(key: "RequestJoin.List.Empty2.Channel", hash: 0x18863ac8308f838f) }
        static var listEmpty2Group: String { Localization.translate(key: "RequestJoin.List.Empty2.Group", hash: 0x92662bb5423b19ea) }
        static func listListHeader(_ p1: Int) -> String { Localization.translate(key: "RequestJoin.List.ListHeader_other", pluralHashes: .init(zeroHolder: 0xeaeb45c944bb12a6, zero: 0x1103d7fab765fa3c, one: 0x4c697549ed57e5b1, two: 0xd639a386fd0546ae, few: 0x25f3155f252abaed, many: 0x6dee62b91f0cc265, other: 0x9aec0c73e792a8f2), [p1]) }
        static func listSearchEmpty(_ p1: String) -> String { Localization.translate(key: "RequestJoin.List.SearchEmpty", hash: 0x380c25550cde054d, [p1]) }
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
        static var listTitle: String { Localization.translate(key: "RequestJoin.List.Title", hash: 0x3971e14b818aae6b) }
        static func listTooltipApprovedChannel(_ p1: String) -> String { Localization.translate(key: "RequestJoin.List.Tooltip.Approved.Channel", hash: 0x42909c5482906c0d, [p1]) }
        static func listTooltipApprovedGroup(_ p1: String) -> String { Localization.translate(key: "RequestJoin.List.Tooltip.Approved.Group", hash: 0xc46c745595addce0, [p1]) }
        static var sent: String { Localization.translate(key: "RequestJoin.Sent", hash: 0x12647f045b67e76c) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum stars {
        static var subscriptionPeriodMonthly: String { Localization.translate(key: "Stars.Subscription.Period.Monthly", hash: 0x9514551dd48e6acb) }
    }

    enum telegram {
        static var linkInvationController: String { Localization.translate(key: "Telegram.LinkInvationController", hash: 0x22d4c58277c496ed) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonLink: String { Localization.translate(key: "VoiceOver.Common.Link", hash: 0xad989f861b3b07ce) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMembers: String { Localization.translate(key: "VoiceOver.Common.Members", hash: 0x02a9327f49a10a21) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonQRCode: String { Localization.translate(key: "VoiceOver.Common.QRCode", hash: 0x5414db2d26ba252c) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
    }
}
