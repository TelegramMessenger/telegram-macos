import Foundation
import Localization

enum L {
    enum admins {
        static var groupAdmins: String { Localization.translate(key: "Admins.GroupAdmins", hash: 0x06bde308653de4a3) }
    }

    enum bot {
        static var invitePickerAlreadyStarted: String { Localization.translate(key: "Bot.InvitePicker.AlreadyStarted", hash: 0xdf64ea638f120f02) }
        static var invitePickerChooseDifferentPeople: String { Localization.translate(key: "Bot.InvitePicker.ChooseDifferentPeople", hash: 0x0d237fb852e7ac66) }
        static var invitePickerInvitationSent: String { Localization.translate(key: "Bot.InvitePicker.InvitationSent", hash: 0x18dc16176a942276) }
        static var invitePickerInvite: String { Localization.translate(key: "Bot.InvitePicker.Invite", hash: 0x7fb662c57a91829c) }
        static var invitePickerOnlyOwner: String { Localization.translate(key: "Bot.InvitePicker.OnlyOwner", hash: 0x8828d5a4e274932a) }
        static var invitePickerPrivacyRestricted: String { Localization.translate(key: "Bot.InvitePicker.PrivacyRestricted", hash: 0xa01b00bb845c3590) }
        static var invitePickerRateLimited: String { Localization.translate(key: "Bot.InvitePicker.RateLimited", hash: 0x611951797f31c95d) }
        static func invitePickerRecipientLimit(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Bot.InvitePicker.RecipientLimit_other", pluralHashes: .init(zeroHolder: 0xef8c41acef6f64d7, zero: 0xa1fee0c24d3aad8d, one: 0x2c3128bfd526652e, two: 0x05180121b3981f5e, few: 0x552d10fc33da8dcd, many: 0x91419f1442aa3c46, other: 0x55e06cd85cc3aac9), [p1, p2]) }
        static var invitePickerSendFailed: String { Localization.translate(key: "Bot.InvitePicker.SendFailed", hash: 0x6b2515c7f3150e54) }
        static var invitePickerTitle: String { Localization.translate(key: "Bot.InvitePicker.Title", hash: 0xcb1a56d5c5710b2e) }
        static func invitePickerTooManyUsers(_ p1: Int) -> String { Localization.translate(key: "Bot.InvitePicker.TooManyUsers_other", pluralHashes: .init(zeroHolder: 0xe8c945678e108e63, zero: 0x242f6b6541968cce, one: 0xab533077c98be3c8, two: 0x2456ec1f27a9830d, few: 0xae846c198b750d86, many: 0xe17f535a32f49cd9, other: 0x533ac621a48ae8f2), [p1]) }
    }

    enum channel {
        static var selectPeersContacts: String { Localization.translate(key: "Channel.SelectPeers.Contacts", hash: 0x38c5b6241087fc9f) }
        static var selectPeersGlobal: String { Localization.translate(key: "Channel.SelectPeers.Global", hash: 0xe16ac22902432087) }
    }

    enum choosePeer {
        static func requirementsChannelAdminRights(_ p1: String) -> String { Localization.translate(key: "ChoosePeer.Requirements.Channel.AdminRights", hash: 0x98bfbf8856eef5a4, [p1]) }
        static var requirementsChannelCreate: String { Localization.translate(key: "ChoosePeer.Requirements.Channel.Create", hash: 0x3185b8bea485d443) }
        static var requirementsChannelOwner: String { Localization.translate(key: "ChoosePeer.Requirements.Channel.Owner", hash: 0xf50edcf0ea4bea8b) }
        static var requirementsChannelPrivate: String { Localization.translate(key: "ChoosePeer.Requirements.Channel.Private", hash: 0xa2e4da3eec08f73e) }
        static var requirementsChannelPublic: String { Localization.translate(key: "ChoosePeer.Requirements.Channel.Public", hash: 0x02b64f5722b2920e) }
        static func requirementsGroupAdminRights(_ p1: String) -> String { Localization.translate(key: "ChoosePeer.Requirements.Group.AdminRights", hash: 0xf2e3f18b8ac6fba2, [p1]) }
        static var requirementsGroupCreate: String { Localization.translate(key: "ChoosePeer.Requirements.Group.Create", hash: 0xea43f0e29426681a) }
        static var requirementsGroupForum: String { Localization.translate(key: "ChoosePeer.Requirements.Group.Forum", hash: 0x98a2d1550587b7a2) }
        static var requirementsGroupNonForum: String { Localization.translate(key: "ChoosePeer.Requirements.Group.NonForum", hash: 0x4bdcac580c01ea3c) }
        static var requirementsGroupOwner: String { Localization.translate(key: "ChoosePeer.Requirements.Group.Owner", hash: 0x46f350003d0d6398) }
        static var requirementsGroupPrivate: String { Localization.translate(key: "ChoosePeer.Requirements.Group.Private", hash: 0xa6ef80fb69a038f2) }
        static var requirementsGroupPublic: String { Localization.translate(key: "ChoosePeer.Requirements.Group.Public", hash: 0x7ace3bc4b2986134) }
        static var requirementsTitle: String { Localization.translate(key: "ChoosePeer.Requirements.Title", hash: 0x0203682929a200d7) }
        static var requirementsUserNonPremium: String { Localization.translate(key: "ChoosePeer.Requirements.User.NonPremium", hash: 0x93ec061b304636f2) }
        static var requirementsUserPremium: String { Localization.translate(key: "ChoosePeer.Requirements.User.Premium", hash: 0x1f1eaa5027d189c2) }
        static var titleBot: String { Localization.translate(key: "ChoosePeer.Title.Bot", hash: 0x85fe4a1be4328e15) }
        static var titleBotMultiple: String { Localization.translate(key: "ChoosePeer.Title.Bot.Multiple", hash: 0x5f77316d07e7eb88) }
        static var titleChannel: String { Localization.translate(key: "ChoosePeer.Title.Channel", hash: 0x33bb2fa2dded380f) }
        static var titleGroup: String { Localization.translate(key: "ChoosePeer.Title.Group", hash: 0xe8050f68be2b1ede) }
        static var titleUser: String { Localization.translate(key: "ChoosePeer.Title.User", hash: 0x07b7ae0b86dc322e) }
        static var titleUserMultiple: String { Localization.translate(key: "ChoosePeer.Title.User.Multiple", hash: 0x7f4385d8cff5acb6) }
    }

    enum compose {
        static var createGroupLimitError: String { Localization.translate(key: "Compose.CreateGroup.LimitError", hash: 0x930fb9a88d3acfa6) }
        static var next: String { Localization.translate(key: "Compose.Next", hash: 0xf59e4197b21ff16e) }
        static var selectGroupUsersPlaceholder: String { Localization.translate(key: "Compose.SelectGroupUsers.Placeholder", hash: 0x1735a9ba258f4735) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
        static var statusLongTimeAgo: String { Localization.translate(key: "Peer.Status.longTimeAgo", hash: 0x810e87b2664c3049) }
    }

    enum peerSelect {
        static var inviteViaLink: String { Localization.translate(key: "PeerSelect.InviteViaLink", hash: 0xc01b3a945e076362) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum privacySettings {
        static func groupMembersCount(_ p1: Int) -> String { Localization.translate(key: "PrivacySettings.GroupMembersCount_other", pluralHashes: .init(zeroHolder: 0x1acac634ca81d4c1, zero: 0x7c568c6892a3dd16, one: 0x35aa1b68af36d357, two: 0x6a220cc6f61d3c52, few: 0xa84817ccf255ee69, many: 0x8cdbcfb3619e6511, other: 0xc2f53b20c0a5afa9), [p1]) }
    }

    enum search {
        static var separatorGlobalPeers: String { Localization.translate(key: "Search.Separator.GlobalPeers", hash: 0x9ff99575b7511bc4) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum selectPeers {
        static var chats: String { Localization.translate(key: "SelectPeers.Chats", hash: 0x986c9fe6b5e25cf6) }
        static var contacts: String { Localization.translate(key: "SelectPeers.Contacts", hash: 0xac2cda8af6a6cf80) }
        static var frequent: String { Localization.translate(key: "SelectPeers.Frequent", hash: 0x7ee9449ebc8fa7cf) }
        static func limitReached(_ p1: String) -> String { Localization.translate(key: "SelectPeers.LimitReached", hash: 0xe7475ea9b884f106, [p1]) }
        static var titleSelectChat: String { Localization.translate(key: "SelectPeers.Title.SelectChat", hash: 0xb2e7d657397e4a08) }
        static var userTypes: String { Localization.translate(key: "SelectPeers.UserTypes", hash: 0xdc56a4da84572e28) }
    }

    enum selectPeersController {
        static var inviting: String { Localization.translate(key: "SelectPeersController.Inviting", hash: 0x48767ec85ce22e13) }
    }

    enum stats {
        static var groupMembersTitle: String { Localization.translate(key: "Stats.GroupMembersTitle", hash: 0x6017c97a2ae9f516) }
    }

    enum telegram {
        static var selectPeersController: String { Localization.translate(key: "Telegram.SelectPeersController", hash: 0x90d68414df830f28) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
    }
}
