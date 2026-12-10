import Foundation
import Localization

enum L {
    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
        static var openMiniApp: String { Localization.translate(key: "ChatList.OpenMiniApp", hash: 0x7bc444a029b189c3) }
    }

    enum communities {
        static var addToExisting: String { Localization.translate(key: "Communities.AddToExisting", hash: 0xd50f44b0ec830b83) }
        static var adminRequired: String { Localization.translate(key: "Communities.AdminRequired", hash: 0xdd14d3b73c31744c) }
        static var cantChangeLater: String { Localization.translate(key: "Communities.CantChangeLater", hash: 0x4ad57ff521c1d7e0) }
        static var chatVisibility: String { Localization.translate(key: "Communities.ChatVisibility", hash: 0x3e92750385ab90c6) }
        static func chats(_ p1: Int) -> String { Localization.translate(key: "Communities.Chats_other", pluralHashes: .init(zeroHolder: 0xb2d8e7b67924089e, zero: 0x2a278a9aa420e828, one: 0x65ccd99a7cd8c525, two: 0x9a3894c110e9ec4d, few: 0x8e4d180770f62e3a, many: 0xb9ccdde54098ae0e, other: 0x044c51c7ccfd9a42), [p1]) }
        static var communityName: String { Localization.translate(key: "Communities.CommunityName", hash: 0xd973aa8d72b7f209) }
        static var create: String { Localization.translate(key: "Communities.Create", hash: 0x54e62795f93dbf25) }
        static var createCommunity: String { Localization.translate(key: "Communities.CreateCommunity", hash: 0x88de3a21f8f2b89d) }
        static var hidden: String { Localization.translate(key: "Communities.Hidden", hash: 0x5cb02a4c72b7fd43) }
        static var hiddenInfo: String { Localization.translate(key: "Communities.HiddenInfo", hash: 0x1256fee26a78dcc0) }
        static func members(_ p1: Int) -> String { Localization.translate(key: "Communities.Members_other", pluralHashes: .init(zeroHolder: 0x3baf39d1db97a3a8, zero: 0xfd921a5bb3515d52, one: 0x09191cddb8946172, two: 0xad34d9f2a31ad743, few: 0xbd3795b56d02d36e, many: 0xf6509f62e73d9929, other: 0xd2637e136b0faddf), [p1]) }
        static var newCommunity: String { Localization.translate(key: "Communities.NewCommunity", hash: 0x6cdba5d226771a15) }
        static var somethingWentWrong: String { Localization.translate(key: "Communities.SomethingWentWrong", hash: 0xb8bd240d96baa5bb) }
        static var subtitleBot: String { Localization.translate(key: "Communities.SubtitleBot", hash: 0x0e3492873dee0188) }
        static var subtitleChannel: String { Localization.translate(key: "Communities.SubtitleChannel", hash: 0x0a060ba97038df58) }
        static var subtitleGroup: String { Localization.translate(key: "Communities.SubtitleGroup", hash: 0xbb94089646d20688) }
        static var title: String { Localization.translate(key: "Communities.Title", hash: 0x38d258b8b362c4df) }
        static var visible: String { Localization.translate(key: "Communities.Visible", hash: 0xec76e1f5a0ab5727) }
        static var visibleInfo: String { Localization.translate(key: "Communities.VisibleInfo", hash: 0x8a1fe49feee95857) }
    }

    enum community {
        static var group: String { Localization.translate(key: "Community.Group", hash: 0xb9c41dbfe77e0360) }
        static var inviteOnlyInfo: String { Localization.translate(key: "Community.InviteOnlyInfo", hash: 0x22d76d3544685d4d) }
        static func members(_ p1: Int) -> String { Localization.translate(key: "Community.Members_other", pluralHashes: .init(zeroHolder: 0x00663dd88a4afc72, zero: 0x1f5c5e443defdaf8, one: 0x72faf675bf11d188, two: 0xd85a38cf011709a3, few: 0xbb1871ad428331e4, many: 0x9086c48d18d8eb99, other: 0x4ac72b43c08b2d7c), [p1]) }
        static var messageGroupOwner: String { Localization.translate(key: "Community.MessageGroupOwner", hash: 0x1ac0895526eb3ec0) }
    }

    enum communityAdd {
        static var chatVisibility: String { Localization.translate(key: "CommunityAdd.ChatVisibility", hash: 0xf38febc9c736d8e6) }
        static var confirm: String { Localization.translate(key: "CommunityAdd.Confirm", hash: 0xe1a61dead9f866b7) }
        static var errorGeneric: String { Localization.translate(key: "CommunityAdd.ErrorGeneric", hash: 0x448fbc678efc5dfe) }
        static var hidden: String { Localization.translate(key: "CommunityAdd.Hidden", hash: 0x7fe6fc56d79e8308) }
        static var hiddenInfo: String { Localization.translate(key: "CommunityAdd.HiddenInfo", hash: 0xf11287bf09909241) }
        static func members(_ p1: Int) -> String { Localization.translate(key: "CommunityAdd.Members_other", pluralHashes: .init(zeroHolder: 0x722543b45d012d25, zero: 0x08fd31f20c3222cc, one: 0xaaa4562039dafbe6, two: 0xb9078d59113d83fc, few: 0x2f3135203dc30d85, many: 0x1d25d8573de5e64e, other: 0x673eaa5fc3cee37a), [p1]) }
        static var title: String { Localization.translate(key: "CommunityAdd.Title", hash: 0xc42ffa1186bf9ea3) }
        static var visibilityFooter: String { Localization.translate(key: "CommunityAdd.VisibilityFooter", hash: 0xb6d6bda223ecd5be) }
        static var visible: String { Localization.translate(key: "CommunityAdd.Visible", hash: 0x401f8d610aab9e62) }
        static var visibleInfo: String { Localization.translate(key: "CommunityAdd.VisibleInfo", hash: 0xc0080e7cfbbe492c) }
    }

    enum communityAdmin {
        static var addAdmin: String { Localization.translate(key: "CommunityAdmin.AddAdmin", hash: 0xdb15659e97f07a7c) }
        static var banMembers: String { Localization.translate(key: "CommunityAdmin.BanMembers", hash: 0x633c35bf55c05f84) }
        static var dismiss: String { Localization.translate(key: "CommunityAdmin.Dismiss", hash: 0x608a713fd6d21547) }
        static var dismissConfirm: String { Localization.translate(key: "CommunityAdmin.DismissConfirm", hash: 0xbbcfd7097eea4fad) }
        static var editGroupList: String { Localization.translate(key: "CommunityAdmin.EditGroupList", hash: 0x8788c9f33f41b9a9) }
        static var editName: String { Localization.translate(key: "CommunityAdmin.EditName", hash: 0xd36905dd39abc9e3) }
        static var permissionsHeader: String { Localization.translate(key: "CommunityAdmin.PermissionsHeader", hash: 0x25fa5cfc5db92075) }
        static var save: String { Localization.translate(key: "CommunityAdmin.Save", hash: 0x81d06fadd91f3bb2) }
    }

    enum communityAdmins {
        static var addAdmin: String { Localization.translate(key: "CommunityAdmins.AddAdmin", hash: 0xf751aee51ae149f6) }
        static var header: String { Localization.translate(key: "CommunityAdmins.Header", hash: 0x7f67b3adad84f4dc) }
        static var loading: String { Localization.translate(key: "CommunityAdmins.Loading", hash: 0x0c8e2da3347b6137) }
        static var statusAdmin: String { Localization.translate(key: "CommunityAdmins.StatusAdmin", hash: 0x56a5dfb6115ead6c) }
        static var statusCreator: String { Localization.translate(key: "CommunityAdmins.StatusCreator", hash: 0xefdcb04beec22f04) }
        static func statusPromotedBy(_ p1: String) -> String { Localization.translate(key: "CommunityAdmins.StatusPromotedBy", hash: 0x090760f927af5f46, [p1]) }
        static var title: String { Localization.translate(key: "CommunityAdmins.Title", hash: 0xd4bee9ee21dde71d) }
    }

    enum communityEdit {
        static var addAChatToCommunity: String { Localization.translate(key: "CommunityEdit.AddAChatToCommunity", hash: 0x7c9badcc56a37a8c) }
        static var addChatToCommunity: String { Localization.translate(key: "CommunityEdit.AddChatToCommunity", hash: 0xb953b889a939f1bc) }
        static var administrators: String { Localization.translate(key: "CommunityEdit.Administrators", hash: 0xfd13671ebba06921) }
        static var allMembers: String { Localization.translate(key: "CommunityEdit.AllMembers", hash: 0xfc4cbbe829cadc78) }
        static var allMembersDescription: String { Localization.translate(key: "CommunityEdit.AllMembersDescription", hash: 0x7f83709036c09567) }
        static var changePhoto: String { Localization.translate(key: "CommunityEdit.ChangePhoto", hash: 0x9bccaccdb436c4ef) }
        static func chatsCount(_ p1: Int) -> String { Localization.translate(key: "CommunityEdit.ChatsCount_other", pluralHashes: .init(zeroHolder: 0x9e737a7335801124, zero: 0xcb798915fbba409b, one: 0xb88a546e1563c3ff, two: 0xc0cfd7f255889ca7, few: 0xb143ce28ca069b27, many: 0x803c957c9ea39415, other: 0x721238854036264f), [p1]) }
        static var communityName: String { Localization.translate(key: "CommunityEdit.CommunityName", hash: 0x5ad02abcdaaeedc5) }
        static var delete: String { Localization.translate(key: "CommunityEdit.Delete", hash: 0x960f21f83ecf873a) }
        static var deleteCommunity: String { Localization.translate(key: "CommunityEdit.DeleteCommunity", hash: 0xfaa2755c340cb423) }
        static var deleteCommunityConfirm: String { Localization.translate(key: "CommunityEdit.DeleteCommunityConfirm", hash: 0x74e794c6965b28ae) }
        static var hidden: String { Localization.translate(key: "CommunityEdit.Hidden", hash: 0x2a55ff81e1d978bf) }
        static func membersCount(_ p1: Int) -> String { Localization.translate(key: "CommunityEdit.MembersCount_other", pluralHashes: .init(zeroHolder: 0xecc9032bad07223e, zero: 0xff71115a13d25b93, one: 0x35989f0e6cae354a, two: 0xf3808db68cf4a2ea, few: 0x6b4d3c4b7909b3f6, many: 0x11adf0351c3e37db, other: 0x274fa9b42e58b108), [p1]) }
        static var onlyAdmins: String { Localization.translate(key: "CommunityEdit.OnlyAdmins", hash: 0xe751be349a57a90b) }
        static var onlyAdminsDescription: String { Localization.translate(key: "CommunityEdit.OnlyAdminsDescription", hash: 0xff5f3ae3a937c98d) }
        static var pendingRequests: String { Localization.translate(key: "CommunityEdit.PendingRequests", hash: 0x01505088c4387c03) }
        static var remove: String { Localization.translate(key: "CommunityEdit.Remove", hash: 0x955f0327fbfdd180) }
        static var removeChatConfirm: String { Localization.translate(key: "CommunityEdit.RemoveChatConfirm", hash: 0x666bb31bd43bc986) }
        static var removeFromCommunity: String { Localization.translate(key: "CommunityEdit.RemoveFromCommunity", hash: 0x870834edeee482f8) }
        static var removedUsers: String { Localization.translate(key: "CommunityEdit.RemovedUsers", hash: 0x8a33faa93595c980) }
        static var setPhoto: String { Localization.translate(key: "CommunityEdit.SetPhoto", hash: 0xb7adf1f69e689d12) }
        static var somethingWentWrong: String { Localization.translate(key: "CommunityEdit.SomethingWentWrong", hash: 0x5f4a2de89184db68) }
        static var title: String { Localization.translate(key: "CommunityEdit.Title", hash: 0xd4cfcb2bb2e45030) }
        static var updatingPhoto: String { Localization.translate(key: "CommunityEdit.UpdatingPhoto", hash: 0x230df4428b66310a) }
        static var whoCanAddChats: String { Localization.translate(key: "CommunityEdit.WhoCanAddChats", hash: 0x238297afb460b224) }
    }

    enum communityRequests {
        static var add: String { Localization.translate(key: "CommunityRequests.Add", hash: 0xf7d745fda342927f) }
        static var addAll: String { Localization.translate(key: "CommunityRequests.AddAll", hash: 0x6b2328a19a7e1270) }
        static var addAllConfirm: String { Localization.translate(key: "CommunityRequests.AddAllConfirm", hash: 0x15d6fbf8f1b0620d) }
        static var approvalInfo: String { Localization.translate(key: "CommunityRequests.ApprovalInfo", hash: 0xe90af3e1b2bdc6c5) }
        static var decline: String { Localization.translate(key: "CommunityRequests.Decline", hash: 0xef03b892a8e0fab4) }
        static var declineAllConfirm: String { Localization.translate(key: "CommunityRequests.DeclineAllConfirm", hash: 0xd323c96204af7149) }
        static var empty: String { Localization.translate(key: "CommunityRequests.Empty", hash: 0x405ecdae64e46ebb) }
        static var loading: String { Localization.translate(key: "CommunityRequests.Loading", hash: 0xb89900ff0f2edefa) }
        static func membersCount(_ p1: Int) -> String { Localization.translate(key: "CommunityRequests.MembersCount_other", pluralHashes: .init(zeroHolder: 0xf9fa6f86a72d576f, zero: 0x30b49be1d181477c, one: 0xc489b39d01b2338c, two: 0x0bfa0781660bf178, few: 0x5baff0aea7f8bd78, many: 0x5b69685b1acf7a92, other: 0xb26fcd412d637613), [p1]) }
        static var pendingRequests: String { Localization.translate(key: "CommunityRequests.PendingRequests", hash: 0xe349a4fde829853f) }
        static var someone: String { Localization.translate(key: "CommunityRequests.Someone", hash: 0x1a9a7914de5b3e3b) }
        static func suggestedHeader(_ p1: Int) -> String { Localization.translate(key: "CommunityRequests.SuggestedHeader_other", pluralHashes: .init(zeroHolder: 0x9b0e920baa2aaa9a, zero: 0xc5f3c827f5e2842e, one: 0xe0846cd349e62ec0, two: 0x6b2cd03c6b2ec625, few: 0x8068ba604f0e65f9, many: 0x9fc6057cd194b6f5, other: 0xed36a56438feb3d0), [p1]) }
        static var suggestsGroupSuffix: String { Localization.translate(key: "CommunityRequests.SuggestsGroupSuffix", hash: 0x4a932ee3b9a007f4) }
        static var unknown: String { Localization.translate(key: "CommunityRequests.Unknown", hash: 0x1354128aa817b801) }
        static var visibleOnlyToMembers: String { Localization.translate(key: "CommunityRequests.VisibleOnlyToMembers", hash: 0xe2e77cbf1503c669) }
        static var visibleOnlyToMembersSuffix: String { Localization.translate(key: "CommunityRequests.VisibleOnlyToMembersSuffix", hash: 0x6b0df13b05871b27) }
    }

    enum communityView {
        static var addChatToCommunity: String { Localization.translate(key: "CommunityView.AddChatToCommunity", hash: 0x2d94623771b147b8) }
        static var editCommunity: String { Localization.translate(key: "CommunityView.EditCommunity", hash: 0xbc2d1a7a3ec413ca) }
        static var hideChat: String { Localization.translate(key: "CommunityView.HideChat", hash: 0x35af31635b9d6e45) }
        static func members(_ p1: Int) -> String { Localization.translate(key: "CommunityView.Members_other", pluralHashes: .init(zeroHolder: 0x0c0340bb510fe234, zero: 0x8dffd75b29b13c5c, one: 0x0555bff9e6968625, two: 0x7d1e3e39c703a2fb, few: 0x721e376857d46da5, many: 0x740cc4cfbd6057ce, other: 0x777476694e6c89eb), [p1]) }
        static var mute: String { Localization.translate(key: "CommunityView.Mute", hash: 0x11dbf81617976fe6) }
        static var pendingRequests: String { Localization.translate(key: "CommunityView.PendingRequests", hash: 0x8251d6335b17a2d5) }
        static var remove: String { Localization.translate(key: "CommunityView.Remove", hash: 0x6d4376536c090957) }
        static var removeChatConfirm: String { Localization.translate(key: "CommunityView.RemoveChatConfirm", hash: 0x03012de797aa6d65) }
        static var removeFromCommunity: String { Localization.translate(key: "CommunityView.RemoveFromCommunity", hash: 0x9d44c0f47cac278c) }
        static var showAsOneChat: String { Localization.translate(key: "CommunityView.ShowAsOneChat", hash: 0x828d977c427d9f81) }
        static var showAsOneChatInfo: String { Localization.translate(key: "CommunityView.ShowAsOneChatInfo", hash: 0x1c36459ddffbe92b) }
        static var showChat: String { Localization.translate(key: "CommunityView.ShowChat", hash: 0x640abb85e987a055) }
        static var somethingWentWrong: String { Localization.translate(key: "CommunityView.SomethingWentWrong", hash: 0xae857ef634c9719b) }
        static var title: String { Localization.translate(key: "CommunityView.Title", hash: 0x461c3c38385af13f) }
        static var unmute: String { Localization.translate(key: "CommunityView.Unmute", hash: 0xeba1b967a432281d) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum voiceOver {
        static var commonMuted: String { Localization.translate(key: "VoiceOver.Common.Muted", hash: 0x457fce1c11392ee8) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
    }
}
