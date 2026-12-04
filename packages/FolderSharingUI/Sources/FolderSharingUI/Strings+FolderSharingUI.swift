import Foundation
import Localization

enum L {
    enum alert {
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum chatList {
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
        static var filterConfirmRemoveHeader: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Header", hash: 0xfb833e698058c013) }
        static var filterConfirmRemoveOK: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.OK", hash: 0x7ffecbcc320bcf06) }
        static var filterConfirmRemoveText: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Text", hash: 0x55760f8e6e7bdf21) }
        static var filterInviteLinkDelete: String { Localization.translate(key: "ChatList.Filter.InviteLink.Delete", hash: 0x9bee5dbd56ceb51a) }
        static var filterInviteLinkDeleteConfirm: String { Localization.translate(key: "ChatList.Filter.InviteLink.Delete.Confirm", hash: 0x5d787bcef66425f0) }
        static func filterInviteLinkDesc(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.InviteLink.Desc_other", pluralHashes: .init(zeroHolder: 0x44b496fb8d642566, zero: 0xa977a1d8b41102ad, one: 0xfc5d1ff09df34b59, two: 0x02c4e1adbf03046e, few: 0x111196d5f10b96f1, many: 0x1f6c65659e479caf, other: 0xc8f88bf18d0a4f8a), [p1]) }
        static var filterInviteLinkHeader: String { Localization.translate(key: "ChatList.Filter.InviteLink.header", hash: 0x6d6e92d38d668814) }
        static var filterInviteLinkInfo: String { Localization.translate(key: "ChatList.Filter.InviteLink.Info", hash: 0xeb588515f4dd866d) }
    }

    enum chatMessage {
        static var folderExpired: String { Localization.translate(key: "ChatMessage.Folder.Expired", hash: 0xe9be5d96b7fbf6f2) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum manageLinks {
        static var contextCopy: String { Localization.translate(key: "ManageLinks.Context.Copy", hash: 0xbe4c63820adea048) }
        static var contextShare: String { Localization.translate(key: "ManageLinks.Context.Share", hash: 0x8c1be7914a31b1e0) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peer {
        static var statusChannel: String { Localization.translate(key: "Peer.Status.channel", hash: 0xadae555405160567) }
        static var statusForum: String { Localization.translate(key: "Peer.Status.forum", hash: 0x1fb8a2e2a39bba00) }
        static var statusGroup: String { Localization.translate(key: "Peer.Status.group", hash: 0x91ac907c01486bac) }
        static func statusMember(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Member_other", pluralHashes: .init(zeroHolder: 0x4e0c89800fd4169b, zero: 0x6eb098fbe0a7be4a, one: 0x7486ce378d6dc15c, two: 0x388c5d3ea2598cfc, few: 0xfca0c9f78d108f47, many: 0x58dcfb977a561624, other: 0x5f16edc4826ee504), [p1]) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum shareFolder {
        static var contextDelete: String { Localization.translate(key: "ShareFolder.Context.Delete", hash: 0xa32855f424114f30) }
        static var contextNameLink: String { Localization.translate(key: "ShareFolder.Context.NameLink", hash: 0x82ceab94543658ea) }
        static var deselectAll: String { Localization.translate(key: "ShareFolder.DeselectAll", hash: 0xd094c8047be18795) }
        static var discardOk: String { Localization.translate(key: "ShareFolder.Discard.Ok", hash: 0x3f6c27ca5084e830) }
        static var discardText: String { Localization.translate(key: "ShareFolder.Discard.Text", hash: 0xab79ad01cc83747e) }
        static var doneDone: String { Localization.translate(key: "ShareFolder.Done.Done", hash: 0xb0c82584de18a9d3) }
        static var headerEmptyInfo: String { Localization.translate(key: "ShareFolder.Header.Empty.Info", hash: 0xae94737fa379ae67) }
        static var headerEmptyTitle: String { Localization.translate(key: "ShareFolder.Header.Empty.Title", hash: 0x173ae6eb0949f3db) }
        static var headerInfo: String { Localization.translate(key: "ShareFolder.Header.Info", hash: 0x2dfddc62e809f54d) }
        static func headerTitle(_ p1: Int) -> String { Localization.translate(key: "ShareFolder.Header.Title_other", pluralHashes: .init(zeroHolder: 0xd076d777a3bfc6cf, zero: 0x10df9b2cdfdb5fe7, one: 0x6810144da5b0ece3, two: 0x1a1ae596ff4cd4bc, few: 0xdd9298cb21697043, many: 0x8524a4e6fce0e3b5, other: 0x71e5f1370f3835ad), [p1]) }
        static var inviteLinkTitle: String { Localization.translate(key: "ShareFolder.InviteLink.Title", hash: 0xb53335551605550e) }
        static var selectAll: String { Localization.translate(key: "ShareFolder.SelectAll", hash: 0x1c7227cfda3addb7) }
        static var statusAllowed: String { Localization.translate(key: "ShareFolder.Status.Allowed", hash: 0xffcb5190d63c8efa) }
        static var statusDisallowedAlertBot: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Alert.Bot", hash: 0xceb44e5685a59677) }
        static var statusDisallowedAlertChannel: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Alert.Channel", hash: 0x1f57edcd4ae9d03e) }
        static var statusDisallowedAlertGroup: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Alert.Group", hash: 0x025799b5058ad09d) }
        static var statusDisallowedAlertNoLonger: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Alert.NoLonger", hash: 0x66188f66a2ea772c) }
        static var statusDisallowedAlertPrivateChats: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Alert.PrivateChats", hash: 0x4c129c3a63d116b4) }
        static var statusDisallowedBot: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Bot", hash: 0x42d8916e680b803a) }
        static var statusDisallowedNoLonger: String { Localization.translate(key: "ShareFolder.Status.Disallowed.NoLonger", hash: 0x42a1cab6c92d09d2) }
        static var statusDisallowedOthers: String { Localization.translate(key: "ShareFolder.Status.Disallowed.Others", hash: 0xc91c694db68d2335) }
        static var statusDisallowedPrivateChats: String { Localization.translate(key: "ShareFolder.Status.Disallowed.PrivateChats", hash: 0x17f936cb28b33311) }
        static var title: String { Localization.translate(key: "ShareFolder.Title", hash: 0x88e8ebc194009521) }
        static func titleText(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "ShareFolder.Title.Text_other", pluralHashes: .init(zeroHolder: 0x5a7882bcc5c9362a, zero: 0x230b0e6d53a28cc1, one: 0xe1b802514e9b3514, two: 0x4a9e385fad8a3b5d, few: 0x73eb8720a4b0e9ce, many: 0x688c5a2a21bb44ca, other: 0xb78ada3970e95f03), [p1, p2]) }
        static var titleTextEmpty: String { Localization.translate(key: "ShareFolder.Title.Text.Empty", hash: 0xe28576cef38b5d77) }
        static func unresolvedPeerId(_ value: String) -> String { Localization.translate(key: "ShareFolder.UnresolvedPeerId", [value]) }
        static func unresolvedPeers(_ value: String) -> String { Localization.translate(key: "ShareFolder.UnresolvedPeers", [value]) }
    }

    enum sharedFolder {
        static var alertAlreadyMemberChannel: String { Localization.translate(key: "SharedFolder.Alert.AlreadyMember.Channel", hash: 0x33ac5cf17fd3ec91) }
        static var alertAlreadyMemberGroup: String { Localization.translate(key: "SharedFolder.Alert.AlreadyMember.Group", hash: 0x15e78ced109d4324) }
        static var confirmDelete: String { Localization.translate(key: "SharedFolder.Confirm.Delete", hash: 0x287ba7da8ea626cd) }
        static var confirmDeleteText: String { Localization.translate(key: "SharedFolder.Confirm.Delete.Text", hash: 0x22d4d47232f32df2) }
        static var createLink: String { Localization.translate(key: "SharedFolder.CreateLink", hash: 0x64937f1df655310e) }
        static var deselectAll: String { Localization.translate(key: "SharedFolder.DeselectAll", hash: 0x558da13b349e4346) }
        static var errorSomeUserTooMany: String { Localization.translate(key: "SharedFolder.Error.SomeUserTooMany", hash: 0xa83dbb433aa1d407) }
        static func listHeaderAlready(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.ListHeader.Already_other", pluralHashes: .init(zeroHolder: 0x5035737bc3ebafd8, zero: 0x738d72382ff240d6, one: 0xb6ca033163794257, two: 0x15dedf5c09b77d42, few: 0x90b99dd3ad9f873e, many: 0xfbb5f0309edfc244, other: 0x544961f3a8115ac5), [p1]) }
        static func listHeaderChatsToJoin(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.ListHeader.ChatsToJoin_other", pluralHashes: .init(zeroHolder: 0xf93dd7a2b426ca72, zero: 0x31d083c6f772ed52, one: 0xa46a38a884ac998b, two: 0x776c7ef91d56b086, few: 0x9e64b2f49e6bca96, many: 0x5e85ea2d3cccd29c, other: 0xa61abb951aa7aeff), [p1]) }
        static func listHeaderQuit(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.ListHeader.Quit_other", pluralHashes: .init(zeroHolder: 0x85d0d2af2cada1f3, zero: 0x1821a9b28f9d59a7, one: 0x9d145a77127eabf7, two: 0xa8252b16fdab122f, few: 0xef62cf5909a6b2dc, many: 0xc5c1f182ea805d31, other: 0xab8ff54950fd80ca), [p1]) }
        static func listHeaderUpdates(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.ListHeader.Updates_other", pluralHashes: .init(zeroHolder: 0x9cb0c27695590d78, zero: 0x53a10340da01faec, one: 0xbca88269242e784d, two: 0xbc8d750de18cd0a4, few: 0x3ed4b7ffb78b29e9, many: 0x76de63356ea96ee5, other: 0xb255e89734fbe718), [p1]) }
        static var selectAll: String { Localization.translate(key: "SharedFolder.SelectAll", hash: 0x573af29e44f3a87e) }
        static func statusAddChats(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "SharedFolder.Status.AddChats_other", pluralHashes: .init(zeroHolder: 0x1c9680c208a14dfe, zero: 0x9d5ad7dd2c3ea6cd, one: 0xa1a20b9e3276bb63, two: 0x82c540e743faa28d, few: 0x2bae54fd10c12097, many: 0x16ac5a8f420f6211, other: 0xc2e80984ecef1bb3), [p1, p2]) }
        static var statusAddChatsZeroValueHolder: String { Localization.translate(key: "SharedFolder.Status.AddChats_ZeroValueHolder", hash: 0x1c9680c208a14dfe) }
        static var statusAddNew: String { Localization.translate(key: "SharedFolder.Status.AddNew", hash: 0x85d74c6aa1e838a5) }
        static var statusFullyAdded: String { Localization.translate(key: "SharedFolder.Status.FullyAdded", hash: 0x2eb1df79d94f8833) }
        static var statusLinks: String { Localization.translate(key: "SharedFolder.Status.Links", hash: 0xab91efd55e863477) }
        static func statusRemove(_ p1: String) -> String { Localization.translate(key: "SharedFolder.Status.Remove", hash: 0x51b3fac7a2f52ea7, [p1]) }
        static func titleAddChats(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.Title.AddChats_other", pluralHashes: .init(zeroHolder: 0xde2ac1a2da7cda39, zero: 0xf936fef8f1f713ea, one: 0x9e30a833abbc7339, two: 0xab163a8479af9f83, few: 0xf501c9dfc4c0437f, many: 0xf1978a2fe7820954, other: 0x82cb1a35494bdc39), [p1]) }
        static var titleAddFolder: String { Localization.translate(key: "SharedFolder.Title.AddFolder", hash: 0x2926a2c00df8df8d) }
        static var titleAllChats: String { Localization.translate(key: "SharedFolder.Title.AllChats", hash: 0x404a843b88dbce77) }
        static var titlePersonal: String { Localization.translate(key: "SharedFolder.Title.Personal", hash: 0xfc226dbe43c9d626) }
        static func tooltipAddedText(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.Tooltip.Added.Text_other", pluralHashes: .init(zeroHolder: 0xb852e233ca211071, zero: 0x635c5e0e3d7ca39c, one: 0x1ad66297ff8ffd76, two: 0x539c6958f3902921, few: 0x6b224ba17c20fecd, many: 0x98a74085767695b7, other: 0x2af90dd4dd081e44), [p1]) }
        static func tooltipAddedTitle(_ p1: String) -> String { Localization.translate(key: "SharedFolder.Tooltip.Added.Title", hash: 0x6f4d0db8256403c9, [p1]) }
        static func tooltipUpdatedText(_ p1: Int) -> String { Localization.translate(key: "SharedFolder.Tooltip.Updated.Text_other", pluralHashes: .init(zeroHolder: 0xe621c194ef5762f2, zero: 0x8bd78756c0788f8f, one: 0x616f29feff1e249a, two: 0x084b32cbe41b2c4f, few: 0xe4c373b17ad16aac, many: 0x1d17154fa6fb95a5, other: 0xe0d41ce56d29969b), [p1]) }
        static func tooltipUpdatedTitle(_ p1: String) -> String { Localization.translate(key: "SharedFolder.Tooltip.Updated.Title", hash: 0x0b14b93e38266f78, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonLink: String { Localization.translate(key: "VoiceOver.Common.Link", hash: 0xad989f861b3b07ce) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
    }
}
