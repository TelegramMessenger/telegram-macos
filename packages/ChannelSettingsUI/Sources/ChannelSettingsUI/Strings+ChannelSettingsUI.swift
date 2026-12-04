import Foundation
import Localization

enum L {
    enum channel {
        static var `private`: String { Localization.translate(key: "Channel.Private", hash: 0xa7af5febc8eb3ec0) }
        static var `public`: String { Localization.translate(key: "Channel.Public", hash: 0x4229841df1627397) }
        static func discussionGroupDefaultTitle(_ p1: String) -> String { Localization.translate(key: "Channel.DiscussionGroup.DefaultTitle", hash: 0xcfed1607b7087e97, [p1]) }
        static var errorDontHavePermissions: String { Localization.translate(key: "Channel.Error.DontHavePermissions", hash: 0x7480eaa7660288f8) }
        static var exportLinkAboutChannel: String { Localization.translate(key: "Channel.ExportLinkAboutChannel", hash: 0xedf80d67f1647a87) }
        static var exportLinkAboutGroup: String { Localization.translate(key: "Channel.ExportLinkAboutGroup", hash: 0x03c6df31c9451721) }
        static var privateAboutChannel: String { Localization.translate(key: "Channel.PrivateAboutChannel", hash: 0x2009ed421c565833) }
        static var privateAboutGroup: String { Localization.translate(key: "Channel.PrivateAboutGroup", hash: 0x0cdbee3f14380e26) }
        static var publicAboutChannel: String { Localization.translate(key: "Channel.PublicAboutChannel", hash: 0xdbcb3f84a4d601b1) }
        static var publicAboutGroup: String { Localization.translate(key: "Channel.PublicAboutGroup", hash: 0x76b73907aa0c794b) }
        static var publicNamesLimitError: String { Localization.translate(key: "Channel.PublicNamesLimitError", hash: 0x7f8a9cc42c86263d) }
        static var revokeLinkConfirmHeader: String { Localization.translate(key: "Channel.RevokeLink.Confirm.Header", hash: 0xeb7aa0ae2be26de0) }
        static var revokeLinkConfirmOK: String { Localization.translate(key: "Channel.RevokeLink.Confirm.OK", hash: 0xdab00708be4cc279) }
        static var revokeLinkConfirmText: String { Localization.translate(key: "Channel.RevokeLink.Confirm.Text", hash: 0x531fb2a2b0f76be8) }
        static var typeHeaderChannel: String { Localization.translate(key: "Channel.TypeHeaderChannel", hash: 0x76d5b3db5bff0b50) }
        static var typeHeaderGroup: String { Localization.translate(key: "Channel.TypeHeaderGroup", hash: 0xc7a84d34e1660240) }
        static var usernameAboutChannel: String { Localization.translate(key: "Channel.UsernameAboutChannel", hash: 0x4c463e1c9bae68c9) }
        static var usernameAboutGroup: String { Localization.translate(key: "Channel.UsernameAboutGroup", hash: 0xcdc26bc332932a79) }
        static var usernameListInfoChannel: String { Localization.translate(key: "Channel.Username.List.Info.Channel", hash: 0xc075ffcbe90ac3fd) }
        static var usernameListInfoGroup: String { Localization.translate(key: "Channel.Username.List.Info.Group", hash: 0xa141bbf0d450b276) }
        static var usernameListTitle: String { Localization.translate(key: "Channel.Username.List.Title", hash: 0xa6dd722d259517dc) }
        static var usernameUsernamePurchaseAvailable: String { Localization.translate(key: "Channel.Username.UsernamePurchaseAvailable", hash: 0x4b51c17dcdd582b3) }
    }

    enum channelMessages {
        static var header: String { Localization.translate(key: "ChannelMessages.Header", hash: 0x97c956421a794dbd) }
        static var paidFree: String { Localization.translate(key: "ChannelMessages.Paid.Free", hash: 0x0a8b8989f8689f18) }
        static var paidHeader: String { Localization.translate(key: "ChannelMessages.Paid.Header", hash: 0x435e9d52a966c022) }
        static func paidInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChannelMessages.Paid.Info", hash: 0x8bb05458d18ab76b, [p1, p2]) }
        static func paidInfoZero(_ p1: String) -> String { Localization.translate(key: "ChannelMessages.Paid.Info.Zero", hash: 0x4e04428a0e592f98, [p1]) }
        static var text: String { Localization.translate(key: "ChannelMessages.Text", hash: 0xb0aea91283377ea6) }
        static var title: String { Localization.translate(key: "ChannelMessages.Title", hash: 0xd3c463402ff663f8) }
    }

    enum channelReactions {
        static var add: String { Localization.translate(key: "ChannelReactions.Add", hash: 0x5936e4b50dc17abc) }
        static var addInfo: String { Localization.translate(key: "ChannelReactions.Add.Info", hash: 0xe475c94ad605632c) }
        static var enableReactions: String { Localization.translate(key: "ChannelReactions.EnableReactions", hash: 0x8f6a2b5e38d989a4) }
        static var enableReactionsInfo: String { Localization.translate(key: "ChannelReactions.EnableReactions.Info", hash: 0x5d63e1bdc0d5fb41) }
        static var enableStars: String { Localization.translate(key: "ChannelReactions.EnableStars", hash: 0x1aff52f59ca9ba20) }
        static var enableStarsInfo: String { Localization.translate(key: "ChannelReactions.EnableStars.Info", hash: 0xa5d16d04fe95bc3a) }
        static func levelRequired(_ p1: Int) -> String { Localization.translate(key: "ChannelReactions.LevelRequired", hash: 0x5075abba8b501669, [p1]) }
        static var maxCountInfo: String { Localization.translate(key: "ChannelReactions.MaxCount.Info", hash: 0x8d8b9d8140ba88e1) }
        static var maxCountTitle: String { Localization.translate(key: "ChannelReactions.MaxCount.Title", hash: 0x7d94529b885f0a3b) }
        static var ok: String { Localization.translate(key: "ChannelReactions.OK", hash: 0x6ce310178eec7d77) }
        static var placeholder: String { Localization.translate(key: "ChannelReactions.Placeholder", hash: 0xedd05ea472a35141) }
        static var success: String { Localization.translate(key: "ChannelReactions.Success", hash: 0x531a6b2beb046d51) }
        static var title: String { Localization.translate(key: "ChannelReactions.Title", hash: 0x4e01111067451783) }
    }

    enum channelVisibility {
        static var checking: String { Localization.translate(key: "ChannelVisibility.Checking", hash: 0x878119f801c51566) }
        static func confirmMakePrivateChannel(_ p1: String) -> String { Localization.translate(key: "ChannelVisibility.Confirm.MakePrivate.Channel", hash: 0x04c7f0ae7d739b4d, [p1]) }
        static func confirmMakePrivateGroup(_ p1: String) -> String { Localization.translate(key: "ChannelVisibility.Confirm.MakePrivate.Group", hash: 0xf0768a6921d4a47c, [p1]) }
        static var confirmRevoke: String { Localization.translate(key: "ChannelVisibility.Confirm.Revoke", hash: 0x9e1840b8297bfd72) }
        static var forwardingChannelInfo1: String { Localization.translate(key: "ChannelVisibility.Forwarding.ChannelInfo1", hash: 0xa8ea930b107df748) }
        static var forwardingChannelInfo1Restrict: String { Localization.translate(key: "ChannelVisibility.Forwarding.ChannelInfo1.Restrict", hash: 0xcb2503885ccb6205) }
        static var forwardingGroupInfo1: String { Localization.translate(key: "ChannelVisibility.Forwarding.GroupInfo1", hash: 0x62fdb6bb3ac9d16a) }
        static var forwardingGroupInfo1Restrict: String { Localization.translate(key: "ChannelVisibility.Forwarding.GroupInfo1.Restrict", hash: 0x5cda731d17bf23c3) }
        static var forwardingRestrict: String { Localization.translate(key: "ChannelVisibility.Forwarding.Restrict", hash: 0x0f325faf19d4c10a) }
        static var loading: String { Localization.translate(key: "ChannelVisibility.Loading", hash: 0x182941fab3e4c7fb) }
        static var messagesApprove: String { Localization.translate(key: "ChannelVisibility.Messages.Approve", hash: 0x508207c2a452cd0a) }
        static var messagesApproveInfo: String { Localization.translate(key: "ChannelVisibility.Messages.Approve.Info", hash: 0xb493873ae8485ee8) }
        static var messagesEveryone: String { Localization.translate(key: "ChannelVisibility.Messages.Everyone", hash: 0x89ad319b0dc08f67) }
        static var messagesMembers: String { Localization.translate(key: "ChannelVisibility.Messages.Members", hash: 0x2ec121b10e894d7d) }
        static var messagesWho: String { Localization.translate(key: "ChannelVisibility.Messages.Who", hash: 0x169e100668408d63) }
    }

    enum channelVisibiltiy {
        static var contextCopy: String { Localization.translate(key: "ChannelVisibiltiy.Context.Copy", hash: 0xd338830ad022cbe2) }
        static var contextRevoke: String { Localization.translate(key: "ChannelVisibiltiy.Context.Revoke", hash: 0x5bcc58b054b5b6b4) }
        static var manageLinks: String { Localization.translate(key: "ChannelVisibiltiy.ManageLinks", hash: 0x9f4da2a6f20fa369) }
        static var permanentLink: String { Localization.translate(key: "ChannelVisibiltiy.PermanentLink", hash: 0xc8e12a865d419882) }
    }

    enum discussion {
        static var setModalOK: String { Localization.translate(key: "Discussion.Set.Modal.OK", hash: 0xd22c36c0997058dd) }
    }

    enum discussionController {
        static var channelEmptyCreateGroup: String { Localization.translate(key: "DiscussionController.Channel.Empty.CreateGroup", hash: 0x38bd295b7d0926c7) }
        static var channelEmptyDescription: String { Localization.translate(key: "DiscussionController.Channel.Empty.Description", hash: 0xb0e7785ce4ef4588) }
        static var channelEmptyHeader1: String { Localization.translate(key: "DiscussionController.Channel.Empty.Header1", hash: 0x21e8ca2f97eded51) }
        static var channelSetDescription: String { Localization.translate(key: "DiscussionController.Channel.Set.Description", hash: 0x4689e9017b41b15e) }
        static func channelSetHeader1(_ p1: String) -> String { Localization.translate(key: "DiscussionController.Channel.Set.Header1", hash: 0x53132a3c4a7a147a, [p1]) }
        static var channelSetUnlinkGroup: String { Localization.translate(key: "DiscussionController.Channel.Set.UnlinkGroup", hash: 0x381d2b9be71108cb) }
        static var channelTitle: String { Localization.translate(key: "DiscussionController.Channel.Title", hash: 0xd7f70813ee0a0c14) }
        static var confrimUnlinkChannel: String { Localization.translate(key: "DiscussionController.Confrim.UnlinkChannel", hash: 0x5664f185954b7cdc) }
        static var confrimUnlinkGroup: String { Localization.translate(key: "DiscussionController.Confrim.UnlinkGroup", hash: 0x1306e732386e12c6) }
        static var errorOK: String { Localization.translate(key: "DiscussionController.Error.OK", hash: 0x80cd4042d076ad90) }
        static var errorPreHistory: String { Localization.translate(key: "DiscussionController.Error.PreHistory", hash: 0xdbc741465602cddf) }
        static var groupSetDescription: String { Localization.translate(key: "DiscussionController.Group.Set.Description", hash: 0xee5ab523f3b759b4) }
        static func groupSetHeader(_ p1: String) -> String { Localization.translate(key: "DiscussionController.Group.Set.Header", hash: 0x929e7984b5477115, [p1]) }
        static var groupSetUnlinkChannel: String { Localization.translate(key: "DiscussionController.Group.Set.UnlinkChannel", hash: 0x4d06e50557812e0c) }
        static var groupTitle: String { Localization.translate(key: "DiscussionController.Group.Title", hash: 0xc6d409b6720dfc0d) }
        static var groupUnsetDescription: String { Localization.translate(key: "DiscussionController.Group.Unset.Description", hash: 0x56e3862a312ec7be) }
        static var privateChannel: String { Localization.translate(key: "DiscussionController.PrivateChannel", hash: 0xc3e316dbb895457d) }
        static var privateGroup: String { Localization.translate(key: "DiscussionController.PrivateGroup", hash: 0x0bac17b513a75e93) }
    }

    enum error {
        static var usernameAlreadyTaken: String { Localization.translate(key: "Error.Username.AlreadyTaken", hash: 0x4bb9ed3f0deb1921) }
        static var usernameInvalid: String { Localization.translate(key: "Error.Username.Invalid", hash: 0x07c717ed69f718eb) }
        static var usernameMinimumLength: String { Localization.translate(key: "Error.Username.MinimumLength", hash: 0x103d9a1036bfd259) }
        static var usernameNumberStart: String { Localization.translate(key: "Error.Username.NumberStart", hash: 0xfffb4fdc5b746f31) }
        static var usernameUnderscopeEnd: String { Localization.translate(key: "Error.Username.UnderscopeEnd", hash: 0x4e98ed569acab0b5) }
        static var usernameUnderscopeStart: String { Localization.translate(key: "Error.Username.UnderscopeStart", hash: 0x9e8013c5d54447d5) }
    }

    enum group {
        static var emojiPackCreateInfo: String { Localization.translate(key: "Group.EmojiPack.CreateInfo", hash: 0xfc391ff4ca8c9e3c) }
        static var emojiPackHeader: String { Localization.translate(key: "Group.EmojiPack.Header", hash: 0xae2f97fe2bf7c52f) }
        static var emojiPackTitle: String { Localization.translate(key: "Group.EmojiPack.Title", hash: 0x55313c952ff46f95) }
    }

    enum groupStickers {
        static var chooseHeader: String { Localization.translate(key: "GroupStickers.ChooseHeader", hash: 0xd746bf980ca60609) }
        static var createDescription: String { Localization.translate(key: "GroupStickers.CreateDescription", hash: 0x6b84380f499d1b6b) }
        static var emptyDesc: String { Localization.translate(key: "GroupStickers.EmptyDesc", hash: 0xeb95162ed03232ed) }
        static var emptyDescEmoji: String { Localization.translate(key: "GroupStickers.EmptyDesc.Emoji", hash: 0x2c59e121ae7b041f) }
        static var emptyHeader: String { Localization.translate(key: "GroupStickers.EmptyHeader", hash: 0xd0c1083a8f92c588) }
        static var emptyHeaderEmoji: String { Localization.translate(key: "GroupStickers.EmptyHeader.Emoji", hash: 0xe8d0ccb1229df51d) }
    }

    enum inviteLink {
        static func joinedNew(_ p1: Int) -> String { Localization.translate(key: "InviteLink.JoinedNew_other", pluralHashes: .init(zeroHolder: 0x01a05f8bc0e12a5d, zero: 0x81daddd5d61ab742, one: 0x06c1063aec13d55e, two: 0xc1576098de677f12, few: 0x5956e02923318317, many: 0x9884031e6f40d3e0, other: 0xc0f1ce6778ebcbe4), [p1]) }
    }

    enum manageLinks {
        static var contextCopy: String { Localization.translate(key: "ManageLinks.Context.Copy", hash: 0xbe4c63820adea048) }
        static var contextShare: String { Localization.translate(key: "ManageLinks.Context.Share", hash: 0x8c1be7914a31b1e0) }
        static var emptyDesc: String { Localization.translate(key: "ManageLinks.EmptyDesc", hash: 0x100b8962006076d2) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum peerInfo {
        static var setGroupStickersSet: String { Localization.translate(key: "PeerInfo.SetGroupStickersSet", hash: 0x6b92f6f1d3e5aad9) }
    }

    enum premium {
        static var limitFree: String { Localization.translate(key: "Premium.Limit.Free", hash: 0xae41061f4a601bbf) }
        static var limitIncrease: String { Localization.translate(key: "Premium.Limit.Increase", hash: 0x2627e3ce2b36254b) }
        static var limitPremium: String { Localization.translate(key: "Premium.Limit.Premium", hash: 0xa6378c9675f3e598) }
        static func limitPublicLinkInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.PublicLink.Info", hash: 0x43c77eb5d29951fc, [p1]) }
        static var limitReached: String { Localization.translate(key: "Premium.Limit.Reached", hash: 0x01ef9bda2749fbaf) }
    }

    enum reaction {
        static var settingsAllow: String { Localization.translate(key: "Reaction.Settings.Allow", hash: 0x40ef064a2eeb973b) }
        static var settingsAllowChannelInfo: String { Localization.translate(key: "Reaction.Settings.Allow.Channel.Info", hash: 0xe3dcb3df032d7454) }
        static var settingsAllowGroupInfo: String { Localization.translate(key: "Reaction.Settings.Allow.Group.Info", hash: 0x4e9776fd2eabeaa5) }
        static var settingsGroupAll: String { Localization.translate(key: "Reaction.Settings.Group.All", hash: 0x71516ba028eb17bf) }
        static var settingsGroupNone: String { Localization.translate(key: "Reaction.Settings.Group.None", hash: 0x469cfa4588749211) }
        static var settingsGroupSome: String { Localization.translate(key: "Reaction.Settings.Group.Some", hash: 0x5e558ab54136f9b7) }
        static var settingsQuickInfo: String { Localization.translate(key: "Reaction.Settings.Quick.Info", hash: 0x86e3c7c0dc80b395) }
        static var settingsTitle: String { Localization.translate(key: "Reaction.Settings.Title", hash: 0x3e8689c3b2733039) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum stickers {
        static func setCount1(_ p1: Int) -> String { Localization.translate(key: "Stickers.Set.Count1_other", pluralHashes: .init(zeroHolder: 0xf14e03d64975bed3, zero: 0xa3aede7401185fb6, one: 0x4cf92f59118a9ade, two: 0xb5c4db7d37d28116, few: 0x0c3341695a3f2b5a, many: 0x933681a794665a75, other: 0xf2c5af6707c5e06e), [p1]) }
    }

    enum telegram {
        static var channelVisibilityControllerChannel: String { Localization.translate(key: "Telegram.ChannelVisibilityController.Channel", hash: 0x8cc163e634266cbc) }
        static var channelVisibilityControllerGroup: String { Localization.translate(key: "Telegram.ChannelVisibilityController.Group", hash: 0x81ae9071c718e048) }
        static var groupStickerSetController: String { Localization.translate(key: "Telegram.GroupStickerSetController", hash: 0x54b350cccb767097) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum username {
        static var active: String { Localization.translate(key: "Username.Active", hash: 0xf63059bebc40c162) }
        static var notActive: String { Localization.translate(key: "Username.NotActive", hash: 0x1fcb4751ae52cef1) }
    }

    enum usernameSettings {
        static func available(_ p1: String) -> String { Localization.translate(key: "UsernameSettings.available", hash: 0x65b250ee1083c9c7, [p1]) }
    }

    enum voiceOver {
        static var commonClear: String { Localization.translate(key: "VoiceOver.Common.Clear", hash: 0xfc9107667331cd1c) }
        static var commonLink: String { Localization.translate(key: "VoiceOver.Common.Link", hash: 0xad989f861b3b07ce) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonRemove: String { Localization.translate(key: "VoiceOver.Common.Remove", hash: 0x172e8d144f9c0052) }
    }

    enum welcomeMessage {
        static func limitReached(_ p1: Int) -> String { Localization.translate(key: "WelcomeMessage.LimitReached", hash: 0xb6eaa1d00dd23ac7, [p1]) }
    }
}
