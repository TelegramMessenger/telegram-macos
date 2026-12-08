import Foundation
import Localization

enum L {
    enum channel {
        static var addBotAsAdmin: String { Localization.translate(key: "Channel.AddBotAsAdmin", hash: 0x8cf7708e77e55fc0) }
        static var addBotErrorHaveRights: String { Localization.translate(key: "Channel.AddBotErrorHaveRights", hash: 0xd78d1f5d72e9d34c) }
        static var banForever: String { Localization.translate(key: "Channel.BanForever", hash: 0x6b0d6160c18d96b2) }
        static var banUserPermissionAddMembers: String { Localization.translate(key: "Channel.BanUser.PermissionAddMembers", hash: 0x5d6df50ad86b69b2) }
        static var banUserPermissionChangeGroupInfo: String { Localization.translate(key: "Channel.BanUser.PermissionChangeGroupInfo", hash: 0x658dcef7452deec9) }
        static var banUserPermissionEmbedLinks: String { Localization.translate(key: "Channel.BanUser.PermissionEmbedLinks", hash: 0x5de70b7f4914175f) }
        static var banUserPermissionSendMedia: String { Localization.translate(key: "Channel.BanUser.PermissionSendMedia", hash: 0x09c0bd1bb5ac00fc) }
        static var banUserPermissionSendMessages: String { Localization.translate(key: "Channel.BanUser.PermissionSendMessages", hash: 0x89290ba79272222e) }
        static var banUserPermissionSendPolls: String { Localization.translate(key: "Channel.BanUser.PermissionSendPolls", hash: 0x238c92f05e25ec04) }
        static var banUserPermissionSendStickersAndGifs: String { Localization.translate(key: "Channel.BanUser.PermissionSendStickersAndGifs", hash: 0x99301e3a8659bc7a) }
        static func blacklistBlockedBy(_ p1: String) -> String { Localization.translate(key: "Channel.Blacklist.BlockedBy", hash: 0xc5c0ae9b8adc07df, [p1]) }
        static var blacklistContextAddToGroup: String { Localization.translate(key: "Channel.Blacklist.Context.AddToGroup", hash: 0x8748afd699c4f582) }
        static var blacklistContextRemove: String { Localization.translate(key: "Channel.Blacklist.Context.Remove", hash: 0x4b30219539e57fb5) }
        static var blacklistDemoteAdminError: String { Localization.translate(key: "Channel.Blacklist.DemoteAdminError", hash: 0x7147dd277466047a) }
        static var blacklistDescChannel: String { Localization.translate(key: "Channel.Blacklist.DescChannel", hash: 0x3c321293b94dd1d2) }
        static var blacklistDescGroup: String { Localization.translate(key: "Channel.Blacklist.DescGroup", hash: 0xb1111a37479d4eb6) }
        static var blacklistRemoveUser: String { Localization.translate(key: "Channel.Blacklist.RemoveUser", hash: 0x15fa3b7d20e26e5e) }
        static func blacklistRestrictedBy(_ p1: String) -> String { Localization.translate(key: "Channel.Blacklist.RestrictedBy", hash: 0x691b30a3a5e3bff7, [p1]) }
        static var blacklistSelectNewUserTitle: String { Localization.translate(key: "Channel.Blacklist.SelectNewUserTitle", hash: 0xe83148fe6c908bbc) }
        static var editAdminPermissionCreateTopics: String { Localization.translate(key: "Channel.EditAdmin.Permission.CreateTopics", hash: 0x8810d9fb0022eff5) }
        static var editAdminPermissionPinMessages: String { Localization.translate(key: "Channel.EditAdmin.Permission.PinMessages", hash: 0x0065324b0e899d57) }
        static var editAdminPermissionSendFiles: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendFiles", hash: 0xeaeeecbfb95c309f) }
        static var editAdminPermissionSendInstantVideo: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendInstantVideo", hash: 0x112401862adcdbf6) }
        static var editAdminPermissionSendMusic: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendMusic", hash: 0xaeb583ee320f4983) }
        static var editAdminPermissionSendPhotos: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendPhotos", hash: 0x2d074cd5f6c3cdc2) }
        static var editAdminPermissionSendVideos: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendVideos", hash: 0xb116c27f79f4fe40) }
        static var editAdminPermissionSendVoice: String { Localization.translate(key: "Channel.EditAdmin.Permission.SendVoice", hash: 0xf692ab6d80cb9720) }
        static var exceptionDisabledOptionChannel: String { Localization.translate(key: "Channel.Exception.DisabledOption.Channel", hash: 0x72ce976b24ef90f8) }
        static var exceptionDisabledOptionGroup: String { Localization.translate(key: "Channel.Exception.DisabledOption.Group", hash: 0x3e0e063aa4411d7b) }
        static var memberEditTag: String { Localization.translate(key: "Channel.Member.EditTag", hash: 0xca7ba0331d563ee4) }
        static var permissionsSlowModeHeader: String { Localization.translate(key: "Channel.Permissions.SlowMode.Header", hash: 0x18a836167ac18899) }
        static var permissionsSlowModeTextOff: String { Localization.translate(key: "Channel.Permissions.SlowMode.Text.Off", hash: 0xd3bacc716326c3b9) }
        static func permissionsSlowModeTextSelected(_ p1: String) -> String { Localization.translate(key: "Channel.Permissions.SlowMode.Text.Selected", hash: 0x75e7803c411bfc3d, [p1]) }
        static var permissionsSlowModeTimeout10s: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.10s", hash: 0x5917477c3401555f) }
        static var permissionsSlowModeTimeout15m: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.15m", hash: 0xabdc75b044c173b2) }
        static var permissionsSlowModeTimeout1h: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.1h", hash: 0x18d87e392caf8ee0) }
        static var permissionsSlowModeTimeout1m: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.1m", hash: 0xccdd74b311d59d21) }
        static var permissionsSlowModeTimeout30s: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.30s", hash: 0xceca191305d018a5) }
        static var permissionsSlowModeTimeout5m: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.5m", hash: 0xad838237245e7e17) }
        static var permissionsSlowModeTimeoutOff: String { Localization.translate(key: "Channel.Permissions.SlowMode.Timeout.Off", hash: 0xd886ad8b0f8543e4) }
    }

    enum channelBlacklist {
        static var blocked: String { Localization.translate(key: "ChannelBlacklist.Blocked", hash: 0x5a0eefecb6ef62b9) }
        static var emptyDescrpition: String { Localization.translate(key: "ChannelBlacklist.EmptyDescrpition", hash: 0x8705195e31e9b125) }
    }

    enum channelBlocklist {
        static var communityEmptyDescription: String { Localization.translate(key: "ChannelBlocklist.CommunityEmptyDescription", hash: 0x3d8a29edebcd19b0) }
    }

    enum channelMembers {
        static var addMembers: String { Localization.translate(key: "ChannelMembers.AddMembers", hash: 0x4c493c900e897138) }
        static var addSubscribers: String { Localization.translate(key: "ChannelMembers.AddSubscribers", hash: 0xa823648e73833f7d) }
        static var contacts: String { Localization.translate(key: "ChannelMembers.Contacts", hash: 0xf4dca25bd1ed4744) }
        static var groupContacts: String { Localization.translate(key: "ChannelMembers.Group.Contacts", hash: 0x6a55b2ed92b58531) }
        static var groupHideMembers: String { Localization.translate(key: "ChannelMembers.Group.HideMembers", hash: 0x71e3b248de292522) }
        static var groupHideMembersInfo: String { Localization.translate(key: "ChannelMembers.Group.HideMembers.Info", hash: 0xa72a7d977ab76555) }
        static var groupOtherMembers: String { Localization.translate(key: "ChannelMembers.Group.OtherMembers", hash: 0xd578ed764d34d9f0) }
        static var membersListDesc: String { Localization.translate(key: "ChannelMembers.MembersListDesc", hash: 0x0e61ae74433052da) }
        static var otherMembers: String { Localization.translate(key: "ChannelMembers.OtherMembers", hash: 0xf9c1c5bcab1d6bd2) }
        static var selectTitle: String { Localization.translate(key: "ChannelMembers.Select.Title", hash: 0xd6f3a0d18850b68f) }
    }

    enum channelParticipant {
        static var addTag: String { Localization.translate(key: "ChannelParticipant.AddTag", hash: 0xbf21eb94bd73aa30) }
        static var controllerPermissionsUnverified: String { Localization.translate(key: "ChannelParticipant.Controller.PermissionsUnverified", hash: 0x8d87d0f87e9e4ae7) }
        static var editTag: String { Localization.translate(key: "ChannelParticipant.EditTag", hash: 0xfd96f917ceed795f) }
        static var member: String { Localization.translate(key: "ChannelParticipant.Member", hash: 0xa5e11ef989ca1823) }
        static var previewMessage: String { Localization.translate(key: "ChannelParticipant.PreviewMessage", hash: 0x1b2b30df8a448898) }
        static func tagDescOther(_ p1: String) -> String { Localization.translate(key: "ChannelParticipant.TagDescOther", hash: 0xc193e83389ba208c, [p1]) }
        static var tagDescSelf: String { Localization.translate(key: "ChannelParticipant.TagDescSelf", hash: 0x61d923a13caa5ab4) }
        static var tagUpdateError: String { Localization.translate(key: "ChannelParticipant.TagUpdateError", hash: 0x939a901df3b767e4) }
        static var tagUpdated: String { Localization.translate(key: "ChannelParticipant.TagUpdated", hash: 0xa9e09b15e31b9001) }
    }

    enum channelPermission {
        static var paidMessagesChargeStars: String { Localization.translate(key: "ChannelPermission.PaidMessages.ChargeStars", hash: 0xc8869683c6fe39e6) }
        static var paidMessagesChargeStarsInfo: String { Localization.translate(key: "ChannelPermission.PaidMessages.ChargeStars.Info", hash: 0x77830f8143afc2e5) }
        static var paidMessagesSetupHeader: String { Localization.translate(key: "ChannelPermission.PaidMessages.Setup.Header", hash: 0xf0b1867509a42bb7) }
        static func paidMessagesSetupInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChannelPermission.PaidMessages.Setup.Info", hash: 0x5883dbd7bc1d0ecd, [p1, p2]) }
        static var restrictBoosters: String { Localization.translate(key: "ChannelPermission.RestrictBoosters", hash: 0x39ebc98d0c2dcc1c) }
        static var restrictBoostersActive: String { Localization.translate(key: "ChannelPermission.RestrictBoosters.Active", hash: 0xaa1c333af4cd7b36) }
        static var restrictBoostersNonActive: String { Localization.translate(key: "ChannelPermission.RestrictBoosters.NonActive", hash: 0x8f2a8d88bf3f9487) }
    }

    enum channelPermissions {
        static var editOwnTags: String { Localization.translate(key: "ChannelPermissions.EditOwnTags", hash: 0xa1dd44b8ba235b3d) }
        static var noEditTags: String { Localization.translate(key: "ChannelPermissions.NoEditTags", hash: 0x5981d9659dcde23b) }
        static var noReactions: String { Localization.translate(key: "ChannelPermissions.NoReactions", hash: 0x2db09eabb79c3778) }
        static var sendReactions: String { Localization.translate(key: "ChannelPermissions.SendReactions", hash: 0xbe96c8b71e18093d) }
    }

    enum chat {
        static var adminBadge: String { Localization.translate(key: "Chat.AdminBadge", hash: 0xdc7b23bbb578b1d6) }
        static var contextBan: String { Localization.translate(key: "Chat.Context.Ban", hash: 0x32683f86f9553cfe) }
        static var contextPeerOpenInfo: String { Localization.translate(key: "Chat.Context.Peer.OpenInfo", hash: 0x79ed272cbd95c5c0) }
        static var contextRestrict: String { Localization.translate(key: "Chat.Context.Restrict", hash: 0xf5259cc172dd290b) }
        static var ownerBadge: String { Localization.translate(key: "Chat.OwnerBadge", hash: 0x7aab114b4d98863f) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum groupInfo {
        static var permissionsAddException: String { Localization.translate(key: "GroupInfo.Permissions.AddException", hash: 0xc1a91a020c410f8e) }
        static var permissionsBroadcastConvert: String { Localization.translate(key: "GroupInfo.Permissions.BroadcastConvert", hash: 0x86bca84c70c30c53) }
        static func permissionsBroadcastConvertInfo(_ p1: String) -> String { Localization.translate(key: "GroupInfo.Permissions.BroadcastConvertInfo", hash: 0x9eead021d8907be8, [p1]) }
        static var permissionsBroadcastTitle: String { Localization.translate(key: "GroupInfo.Permissions.BroadcastTitle", hash: 0xa8068186ae1df932) }
        static var permissionsExceptions: String { Localization.translate(key: "GroupInfo.Permissions.Exceptions", hash: 0xa6ac6fbefab3cd1a) }
        static var permissionsRemoved: String { Localization.translate(key: "GroupInfo.Permissions.Removed", hash: 0x5c6bc823078c12a0) }
        static var permissionsSectionTitle: String { Localization.translate(key: "GroupInfo.Permissions.SectionTitle", hash: 0xbd21ba6212942792) }
    }

    enum groupPermission {
        static func addedInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "GroupPermission.AddedInfo", hash: 0xaadc8dc5710e5be7, [p1, p2]) }
        static var delete: String { Localization.translate(key: "GroupPermission.Delete", hash: 0x5ddbc6cc6407b616) }
        static var duration: String { Localization.translate(key: "GroupPermission.Duration", hash: 0x0e791d7fe2ef00a9) }
        static var noAddMembers: String { Localization.translate(key: "GroupPermission.NoAddMembers", hash: 0x2ffd81b3ead366f6) }
        static var noChangeInfo: String { Localization.translate(key: "GroupPermission.NoChangeInfo", hash: 0x64e637adc848c81d) }
        static var noFiles: String { Localization.translate(key: "GroupPermission.NoFiles", hash: 0x5eb7a1eea59b9545) }
        static var noMusic: String { Localization.translate(key: "GroupPermission.NoMusic", hash: 0x0da6f06d72257c95) }
        static var noPhotos: String { Localization.translate(key: "GroupPermission.NoPhotos", hash: 0xf5d838dcd00de225) }
        static var noPinMessages: String { Localization.translate(key: "GroupPermission.NoPinMessages", hash: 0xefde095ce881dadb) }
        static var noSendGifs: String { Localization.translate(key: "GroupPermission.NoSendGifs", hash: 0x2f9c37bb53163a5f) }
        static var noSendLinks: String { Localization.translate(key: "GroupPermission.NoSendLinks", hash: 0x7e293f2946b25678) }
        static var noSendMedia: String { Localization.translate(key: "GroupPermission.NoSendMedia", hash: 0xcd8bc16cb117001c) }
        static var noSendMessages: String { Localization.translate(key: "GroupPermission.NoSendMessages", hash: 0xa9965d1e63edac2a) }
        static var noSendPolls: String { Localization.translate(key: "GroupPermission.NoSendPolls", hash: 0x2165e56518ff40a3) }
        static var noTopics: String { Localization.translate(key: "GroupPermission.NoTopics", hash: 0xa0cc4ae5e8b60d5a) }
        static var noVideoMessages: String { Localization.translate(key: "GroupPermission.NoVideoMessages", hash: 0x240de9eaad43eb9b) }
        static var noVideos: String { Localization.translate(key: "GroupPermission.NoVideos", hash: 0x8f2cf543745a6f4a) }
        static var noVoiceMessages: String { Localization.translate(key: "GroupPermission.NoVoiceMessages", hash: 0x23395466fa946a7c) }
        static var notAvailableInPublicGroups: String { Localization.translate(key: "GroupPermission.NotAvailableInPublicGroups", hash: 0xd4c40d469dcdc2c9) }
        static var sectionTitle: String { Localization.translate(key: "GroupPermission.SectionTitle", hash: 0x2cc3dbdb7cf94b8a) }
        static var title: String { Localization.translate(key: "GroupPermission.Title", hash: 0x27c40305f0ccbebe) }
    }

    enum modal {
        static var apply: String { Localization.translate(key: "Modal.Apply", hash: 0x4199643410e9b0cb) }
    }

    enum peer {
        static var statusRecently: String { Localization.translate(key: "Peer.Status.recently", hash: 0x99e4acbdcaf99bdc) }
    }

    enum peerInfo {
        static var botStatusHasAccess: String { Localization.translate(key: "PeerInfo.BotStatus.HasAccess", hash: 0x3f89c4533f6d5939) }
        static var botStatusHasNoAccess: String { Localization.translate(key: "PeerInfo.BotStatus.HasNoAccess", hash: 0xf1b6e2d268046a41) }
        static var members: String { Localization.translate(key: "PeerInfo.Members", hash: 0x93f6b71e1e5b9521) }
        static var removedUsers: String { Localization.translate(key: "PeerInfo.RemovedUsers", hash: 0xeaab587566881be8) }
        static var subscribers: String { Localization.translate(key: "PeerInfo.Subscribers", hash: 0xcbd96088177ac2e0) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum selectPeers {
        static var titleSearchMembers: String { Localization.translate(key: "SelectPeers.Title.SearchMembers", hash: 0xd8090c2198fed639) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum telegram {
        static var channelPermissionsController: String { Localization.translate(key: "Telegram.ChannelPermissionsController", hash: 0x60645711b1b56f8a) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static var forever: String { Localization.translate(key: "Timer.Forever", hash: 0xb123237329e5ae6f) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonChecked: String { Localization.translate(key: "VoiceOver.Common.Checked", hash: 0x3e67ca1a2cea33ac) }
        static var commonToggle: String { Localization.translate(key: "VoiceOver.Common.Toggle", hash: 0xe9f3406d279264e7) }
        static var commonUnchecked: String { Localization.translate(key: "VoiceOver.Common.Unchecked", hash: 0xca71d874b9d39d77) }
        static var permissionsBoostsRequired: String { Localization.translate(key: "VoiceOver.Permissions.BoostsRequired", hash: 0xfbc8c7de5ebde217) }
    }
}
