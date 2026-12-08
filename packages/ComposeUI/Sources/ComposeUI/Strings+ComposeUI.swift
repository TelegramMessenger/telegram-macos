import Foundation
import Localization

enum L {
    enum channel {
        static var channelNameHolder: String { Localization.translate(key: "Channel.ChannelNameHolder", hash: 0xf65ce53ec17c5a5b) }
        static var create: String { Localization.translate(key: "Channel.Create", hash: 0x9372a25008ad2b2b) }
        static var descHeader: String { Localization.translate(key: "Channel.DescHeader", hash: 0x90dfdbe89aa2ea5f) }
        static var descriptionHolder: String { Localization.translate(key: "Channel.DescriptionHolder", hash: 0x0b81cd4d35b3dec0) }
        static var descriptionHolderDescrpiton: String { Localization.translate(key: "Channel.DescriptionHolderDescrpiton", hash: 0x9e8d4950e8363ba8) }
        static var errorAddTooMuch: String { Localization.translate(key: "Channel.ErrorAddTooMuch", hash: 0x0a7dfa39acfdd5cf) }
        static var introCreateChannel: String { Localization.translate(key: "Channel.Intro.CreateChannel", hash: 0x4b8b631425ad6e10) }
        static var introDescription: String { Localization.translate(key: "Channel.IntroDescription", hash: 0x61e0f84dd54b3a12) }
        static var introDescriptionHeader: String { Localization.translate(key: "Channel.IntroDescriptionHeader", hash: 0x9531bc7af68406f4) }
        static var nameHeader: String { Localization.translate(key: "Channel.NameHeader", hash: 0x44e8217aa1bf7d61) }
        static var newChannel: String { Localization.translate(key: "Channel.NewChannel", hash: 0x0414d230c2a5ac7d) }
        static var usernameUsernamePurchaseAvailable: String { Localization.translate(key: "Channel.Username.UsernamePurchaseAvailable", hash: 0x4b51c17dcdd582b3) }
    }

    enum channelVisibility {
        static var checking: String { Localization.translate(key: "ChannelVisibility.Checking", hash: 0x878119f801c51566) }
        static var confirmRevoke: String { Localization.translate(key: "ChannelVisibility.Confirm.Revoke", hash: 0x9e1840b8297bfd72) }
    }

    enum compose {
        static var create: String { Localization.translate(key: "Compose.Create", hash: 0x5cb0f92ad755df4b) }
        static var next: String { Localization.translate(key: "Compose.Next", hash: 0xf59e4197b21ff16e) }
        static var selectUsers: String { Localization.translate(key: "Compose.SelectUsers", hash: 0x448d52f332bec159) }
    }

    enum context {
        static var remove: String { Localization.translate(key: "Context.Remove", hash: 0xe402cd838d4d7b96) }
    }

    enum createBot {
        static var botNameHeader: String { Localization.translate(key: "CreateBot.BotNameHeader", hash: 0x05ff63c645444dba) }
        static var botNamePlaceholder: String { Localization.translate(key: "CreateBot.BotNamePlaceholder", hash: 0x3de41c2f9173d502) }
        static var botUsernameHeader: String { Localization.translate(key: "CreateBot.BotUsernameHeader", hash: 0x9379851ee4ba067f) }
        static var create: String { Localization.translate(key: "CreateBot.Create", hash: 0x0db7ab8aeb6e2433) }
        static func description(_ p1: String) -> String { Localization.translate(key: "CreateBot.Description", hash: 0x83b24a0549c1f5ce, [p1]) }
        static func limitReached(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "CreateBot.LimitReached", hash: 0x687f334fbd023188, [p1, p2]) }
        static func limitReachedPremium(_ p1: Int) -> String { Localization.translate(key: "CreateBot.LimitReachedPremium", hash: 0xec3a92cabb6e628e, [p1]) }
        static func modalControllerPremiumRequiredSubscribe(_ p1: String) -> String { Localization.translate(key: "CreateBot.ModalController.PremiumRequiredSubscribe", hash: 0x90c33349f3d5c81b, [p1]) }
        static var modalControllerUnsavedChangesDiscard: String { Localization.translate(key: "CreateBot.ModalController.UnsavedChangesDiscard", hash: 0xa6c4fc870e196a9e) }
        static var modalControllerUnsavedChangesHeader: String { Localization.translate(key: "CreateBot.ModalController.UnsavedChangesHeader", hash: 0x0e01d664c1bf08f6) }
        static var modalControllerUnsavedChangesInfo: String { Localization.translate(key: "CreateBot.ModalController.UnsavedChangesInfo", hash: 0x6141edcc69c152c1) }
        static func modalControllerUsernameTooLong(_ p1: Int) -> String { Localization.translate(key: "CreateBot.ModalController.UsernameTooLong_other", pluralHashes: .init(zeroHolder: 0xf36a9041656159a7, zero: 0x4382f966d5a75941, one: 0xdce18f2341518264, two: 0x8ac5358b8393f5b2, few: 0x2f17b7f03331f624, many: 0xd06ab2a05f509b08, other: 0x0777c097f2846c76), [p1]) }
        static func successInfo(_ p1: String) -> String { Localization.translate(key: "CreateBot.SuccessInfo", hash: 0x83ea29af78b4535c, [p1]) }
        static func successTitle(_ p1: String) -> String { Localization.translate(key: "CreateBot.SuccessTitle", hash: 0x00bb68bedacb70bc, [p1]) }
        static var title: String { Localization.translate(key: "CreateBot.Title", hash: 0xd7f8a8645184c34e) }
        static func usernameCount(_ p1: Int) -> String { Localization.translate(key: "CreateBot.Username.Count_other", pluralHashes: .init(zeroHolder: 0x9bb19c43ff66a6df, zero: 0x44e1a35cb82891a1, one: 0xddcc6ad9fd66d2ec, two: 0xf03c767d4b862d7d, few: 0x60bc3a6ea15d93a6, many: 0x4a47e9be268d922e, other: 0xf7af47b60287b9c7), [p1]) }
        static func usernameEndingsOr(_ p1: String, _ p2: String) -> String { Localization.translate(key: "CreateBot.Username.EndingsOr", hash: 0x2fd86c33aa93c5b8, [p1, p2]) }
        static var usernameHint: String { Localization.translate(key: "CreateBot.UsernameHint", hash: 0xfd345a252766e9b1) }
        static var usernamePremium: String { Localization.translate(key: "CreateBot.Username.Premium", hash: 0xef6da3e7e992d734) }
        static func usernamePremiumHint(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CreateBot.Username.PremiumHint", hash: 0x97d381aa65c5afc9, [p1, p2, p3]) }
        static var usernamePremiumLink: String { Localization.translate(key: "CreateBot.Username.PremiumLink", hash: 0xd5fdc3ea7fedad04) }
        static func usernamePremiumRequired(_ p1: String) -> String { Localization.translate(key: "CreateBot.Username.PremiumRequired", hash: 0x7507fa9b464d3fd4, [p1]) }
        static func usernameSuffixLimit(_ p1: String, _ p2: String) -> String { Localization.translate(key: "CreateBot.Username.SuffixLimit", hash: 0x0feb93baca2231fb, [p1, p2]) }
    }

    enum createChannel {
        static var forumError: String { Localization.translate(key: "CreateChannel.Forum.Error", hash: 0x0ebe57912f0a8462) }
        static var tooManyErrorTitle: String { Localization.translate(key: "CreateChannel.TooManyError.Title", hash: 0x2f90cf400162f186) }
        static var usernameError: String { Localization.translate(key: "CreateChannel.Username.Error", hash: 0xbbb73593be359bfd) }
    }

    enum createGroup {
        static var nameHolder: String { Localization.translate(key: "CreateGroup.NameHolder", hash: 0xecfc280b74fd07c9) }
        static var requiresUsernameHeader: String { Localization.translate(key: "CreateGroup.Requires.Username.Header", hash: 0x9610b7e378347b00) }
        static var requiresUsernameInfo: String { Localization.translate(key: "CreateGroup.Requires.Username.Info", hash: 0x1f899e563e938cf0) }
        static var requiresUsernamePlaceholder: String { Localization.translate(key: "CreateGroup.Requires.Username.Placeholder", hash: 0xdaeed39f5bd475dc) }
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
        static var newGroup: String { Localization.translate(key: "Group.NewGroup", hash: 0xd2ac5ceee08fb8bc) }
    }

    enum navigation {
        static var next: String { Localization.translate(key: "Navigation.Next", hash: 0xc0c0e8a8b69c8b4c) }
    }

    enum peer {
        static var createPeerContextRemovePhoto: String { Localization.translate(key: "Peer.CreatePeer.Context.RemovePhoto", hash: 0xdf5b19fbbcb62416) }
        static var createPeerContextUpdatePhoto: String { Localization.translate(key: "Peer.CreatePeer.Context.UpdatePhoto", hash: 0xe437eaef24ba99b5) }
    }

    enum peerInfo {
        static var addMember: String { Localization.translate(key: "PeerInfo.AddMember", hash: 0x395434fa9de35fe2) }
        static var forum: String { Localization.translate(key: "PeerInfo.Forum", hash: 0x33ed14c703ced18e) }
        static var forumInfo: String { Localization.translate(key: "PeerInfo.Forum.Info", hash: 0xbf5f4f26d848d1c1) }
    }

    enum premium {
        static var limitIncrease: String { Localization.translate(key: "Premium.Limit.Increase", hash: 0x2627e3ce2b36254b) }
    }

    enum presence {
        static var bot: String { Localization.translate(key: "Presence.bot", hash: 0x9e57fa25b159bc42) }
    }

    enum privacy {
        static var groupsAndChannelsInviteToChannelMultipleError: String { Localization.translate(key: "Privacy.GroupsAndChannels.InviteToChannelMultipleError", hash: 0x25d60798fd03eaa5) }
    }

    enum privacySettings {
        static var globalTimer: String { Localization.translate(key: "PrivacySettings.GlobalTimer", hash: 0x40cff35f19a28604) }
        static var globalTimerDisable: String { Localization.translate(key: "PrivacySettings.GlobalTimer.Disable", hash: 0x78beb70f65875185) }
        static var globalTimerGroup: String { Localization.translate(key: "PrivacySettings.GlobalTimer.Group", hash: 0x6fc39499fd67156a) }
        static var globalTimerNever: String { Localization.translate(key: "PrivacySettings.GlobalTimer.Never", hash: 0xde5702011a69091a) }
    }

    enum telegram {
        static var channelIntroViewController: String { Localization.translate(key: "Telegram.ChannelIntroViewController", hash: 0x96298a1c6436d119) }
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

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum usernameSettings {
        static func available(_ p1: String) -> String { Localization.translate(key: "UsernameSettings.available", hash: 0x65b250ee1083c9c7, [p1]) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
    }
}
