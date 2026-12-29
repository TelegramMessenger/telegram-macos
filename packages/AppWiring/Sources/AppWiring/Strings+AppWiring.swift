import Foundation
import Localization

enum L {
    enum alert {
        static var buttonOKUpdateApp: String { Localization.translate(key: "Alert.ButtonOK.UpdateApp", hash: 0x2731c5a995bf6428) }
        static var privateChannelAccessError: String { Localization.translate(key: "Alert.PrivateChannel.AccessError", hash: 0xbb4b9c5890ba0d33) }
        static var userDoesntExists: String { Localization.translate(key: "Alert.UserDoesntExists", hash: 0x75a594bfff672fec) }
    }

    enum applyLanguage {
        static func changeLanguageAlreadyActive(_ p1: String) -> String { Localization.translate(key: "ApplyLanguage.ChangeLanguageAlreadyActive", hash: 0x89d1250ff3144d3f, [p1]) }
        static var unsufficientDataOpenPlatform: String { Localization.translate(key: "ApplyLanguage.UnsufficientDataOpenPlatform", hash: 0x9eb44ec431acbe47) }
        static func unsufficientDataText(_ p1: String) -> String { Localization.translate(key: "ApplyLanguage.UnsufficientDataText", hash: 0x8f52d855682d27d1, [p1]) }
        static var unsufficientDataTitle: String { Localization.translate(key: "ApplyLanguage.UnsufficientDataTitle", hash: 0xf7d9b84167a504cd) }
    }

    enum auction {
        static var errorNotExists: String { Localization.translate(key: "Auction.Error.NotExists", hash: 0x3f0731a705f1d354) }
    }

    enum bot {
        static func allowSendMessages(_ p1: String) -> String { Localization.translate(key: "Bot.AllowSendMessages", hash: 0xe29330e15ca017db, [p1]) }
        static var launchApp: String { Localization.translate(key: "Bot.LaunchApp", hash: 0x0842a595c24bbf36) }
    }

    enum botInfo {
        static var launchInfoPrivacyUrl: String { Localization.translate(key: "BotInfo.LaunchInfo.PrivacyUrl", hash: 0xf0d9bc0b41174250) }
    }

    enum channel {
        static var boostPrivateError: String { Localization.translate(key: "Channel.Boost.PrivateError", hash: 0x7f4c2068a5587e8e) }
    }

    enum chatLink {
        static var unavailable: String { Localization.translate(key: "ChatLink.Unavailable", hash: 0xaf005672636fa92e) }
    }

    enum chatList {
        static var addBottomSeparator: String { Localization.translate(key: "ChatList.Add.BottomSeparator", hash: 0x112b2922e30820af) }
        static var addTopSeparator: String { Localization.translate(key: "ChatList.Add.TopSeparator", hash: 0x1709cf4d6ca026a6) }
    }

    enum chatListUI {
        static func hooksInstallDictatorCrashReport(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatListUI.HooksInstall.DictatorCrashReport", hash: 0xce2dc044f7825ff7, [p1, p2]) }
        static func hooksInstallDictatorQuitUnexpectedly(_ p1: Int) -> String { Localization.translate(key: "ChatListUI.HooksInstall.DictatorQuitUnexpectedly_other", pluralHashes: .init(zeroHolder: 0xa477227306fb07a8, zero: 0x86d4e5619ab0bfd4, one: 0x69d7a3ab208a3812, two: 0x605235d05b97c1a3, few: 0xa1fa7d76f53f29b8, many: 0xc53619bb65db85b0, other: 0x908e2148ee3727a2), [p1]) }
    }

    enum chatReaction {
        static var starsDisabled: String { Localization.translate(key: "ChatReaction.StarsDisabled", hash: 0x08d664cd9b305e27) }
    }

    enum chatService {
        static var giftUsedForCrafting: String { Localization.translate(key: "ChatService.GiftUsedForCrafting", hash: 0x6ba4c91ca25ba72b) }
        static var suggestSuccess: String { Localization.translate(key: "ChatService.Suggest.Success", hash: 0xac9232788291caca) }
    }

    enum common {
        static var restart: String { Localization.translate(key: "Common.Restart", hash: 0x096cc69c84d4c8f1) }
    }

    enum confirm {
        static func addBotToGroup(_ p1: String) -> String { Localization.translate(key: "Confirm.AddBotToGroup", hash: 0xa771a2f4652096fc, [p1]) }
    }

    enum crashReport {
        static func caption(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CrashReport.Caption", hash: 0xb5fbe224d4939d82, [p1, p2, p3]) }
        static var cardInfo: String { Localization.translate(key: "CrashReport.CardInfo", hash: 0x52a554764d3de0ae) }
        static var cardTitle: String { Localization.translate(key: "CrashReport.CardTitle", hash: 0x28f8b6ee6d9838e3) }
        static func cardTitleTimes(_ p1: Int) -> String { Localization.translate(key: "CrashReport.CardTitleTimes_other", pluralHashes: .init(zeroHolder: 0x87641bf879150e2e, zero: 0xa4b6ccaec6471e5a, one: 0x594e7057a723364c, two: 0x648dccb2fe1d9e0c, few: 0xb54a9507e8b998ac, many: 0x9fb19367467dd304, other: 0xc0421287b2e34153), [p1]) }
        static func couldNotOpenBot(_ p1: String) -> String { Localization.translate(key: "CrashReport.CouldNotOpenBot", hash: 0xc1de36c5475ae669, [p1]) }
    }

    enum gift {
        static var optionsGiftBuyLimitReached: String { Localization.translate(key: "Gift.Options.Gift.BuyLimitReached", hash: 0xad821925a9ad8fe7) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
    }

    enum group {
        static var unavailable: String { Localization.translate(key: "Group.Unavailable", hash: 0xbf89c864648c4ba1) }
        static var usersTooMuchError: String { Localization.translate(key: "Group.UsersTooMuchError", hash: 0x8972468b5ac8404c) }
    }

    enum groupCall {
        static var inviteLinkExpired: String { Localization.translate(key: "GroupCall.InviteLink.Expired", hash: 0x2f60625bf0a5e9ce) }
    }

    enum hiddenChats {
        static var hideChats: String { Localization.translate(key: "HiddenChats.HideChats", hash: 0x433b3b5077d692c5) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum inAppLinks {
        static var authFailed: String { Localization.translate(key: "InAppLinks.AuthFailed", hash: 0x8ba9294967425d89) }
        static func botManagementDisabled(_ p1: String) -> String { Localization.translate(key: "InAppLinks.BotManagementDisabled", hash: 0x16e25277362e792b, [p1]) }
        static var botNotFound: String { Localization.translate(key: "InAppLinks.BotNotFound", hash: 0xaf507542ffa55816) }
        static var confirmOpenExternalHeader: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.Header", hash: 0x2eaf1370d813de4b) }
        static func confirmOpenExternalNew(_ p1: String) -> String { Localization.translate(key: "InAppLinks.Confirm.OpenExternalNew", hash: 0x156b5863556d75c8, [p1]) }
        static var confirmOpenExternalOK: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.OK", hash: 0xbd07a9a13acda299) }
        static func destination(_ p1: String) -> String { Localization.translate(key: "InAppLinks.Destination", hash: 0x21bd4a3655928ec8, [p1]) }
        static var freeMessageLinkInvalid: String { Localization.translate(key: "InAppLinks.FreeMessageLinkInvalid", hash: 0xa924e817ad164e53) }
        static func idnWarning(_ p1: String, _ p2: String) -> String { Localization.translate(key: "InAppLinks.IDNWarning", hash: 0x14b27d839a55c8e8, [p1, p2]) }
        static var loginSuccess: String { Localization.translate(key: "InAppLinks.LoginSuccess", hash: 0xe293daa42029d507) }
        static var styleNotFound: String { Localization.translate(key: "InAppLinks.StyleNotFound", hash: 0xe9ec230214b5fe32) }
        static var walletUnavailable: String { Localization.translate(key: "InAppLinks.WalletUnavailable", hash: 0xea25d883560e98d5) }
    }

    enum joinLink {
        static var floodError: String { Localization.translate(key: "JoinLink.FloodError", hash: 0x4c9cef38e4f83dd2) }
    }

    enum link {
        static var expired: String { Localization.translate(key: "Link.Expired", hash: 0x07ef9478cc262bc6) }
    }

    enum localization {
        static var previewErrorGeneric: String { Localization.translate(key: "Localization.Preview.Error.Generic", hash: 0x7d89f582ff8822d7) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }

    enum log {
        static var restartInfo: String { Localization.translate(key: "Log.Restart.Info", hash: 0x05d47af2c916db7e) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum logs {
        static var enabled: String { Localization.translate(key: "Logs.Enabled", hash: 0x8f30118ea1246f70) }
    }

    enum loomApps {
        static var allow: String { Localization.translate(key: "LoomApps.Allow", hash: 0x47794d772caa9f5a) }
        static func consentText(_ p1: String) -> String { Localization.translate(key: "LoomApps.ConsentText", hash: 0x4c2a07bb98ef3378, [p1]) }
        static func consentTitle(_ p1: String) -> String { Localization.translate(key: "LoomApps.ConsentTitle", hash: 0x0daf1db387741f84, [p1]) }
        static var empty: String { Localization.translate(key: "LoomApps.Empty", hash: 0x899e9942d8a0d8ea) }
        static var installDemo: String { Localization.translate(key: "LoomApps.InstallDemo", hash: 0x17a28916c963f885) }
        static var menu: String { Localization.translate(key: "LoomApps.Menu", hash: 0x46582e131ebf0fa4) }
        static var quitAll: String { Localization.translate(key: "LoomApps.QuitAll", hash: 0x2ca57d1b2008d398) }
        static var showFolder: String { Localization.translate(key: "LoomApps.ShowFolder", hash: 0xd60fa4c000f5ad9a) }
        static func writeTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomApps.WriteTitle", hash: 0xc73eba64900195a9, [p1, p2]) }
    }

    enum modal {
        static var `set`: String { Localization.translate(key: "Modal.Set", hash: 0xc5fb3547f5f2a890) }
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum passport {
        static var notSupported: String { Localization.translate(key: "Passport.NotSupported", hash: 0xfcffe0a2a65bd4cd) }
    }

    enum payments {
        static var invoiceAlreadyActive: String { Localization.translate(key: "Payments.Invoice.AlreadyActive", hash: 0x19d2cb4b646708cb) }
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum peerInfo {
        static var blockHeader: String { Localization.translate(key: "PeerInfo.Block.Header", hash: 0x398c1bf8b1741add) }
        static var blockOK: String { Localization.translate(key: "PeerInfo.Block.OK", hash: 0xa7d7e7ce8a2f84c0) }
        static func blockText(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Block.Text", hash: 0x6f87fff58bf21adf, [p1]) }
    }

    enum plugins {
        static func chatListMenuMore(_ p1: String) -> String { Localization.translate(key: "Plugins.ChatListMenuMore", hash: 0xc7e8e1fb8a6539a0, [p1]) }
        static var updateTelegramButton: String { Localization.translate(key: "Plugins.UpdateTelegramButton", hash: 0xe764db0c87d1bebb) }
    }

    enum premium {
        static var giftTitle: String { Localization.translate(key: "Premium.Gift.Title", hash: 0x8547bdc056edb93f) }
        static var offsetAlreadyHave: String { Localization.translate(key: "Premium.Offset.AlreadyHave", hash: 0xa9eed116177fd7d2) }
    }

    enum proxySettings {
        static var invalidClipboard: String { Localization.translate(key: "ProxySettings.InvalidClipboard", hash: 0x08bf2a7f527edc37) }
    }

    enum recentSessions {
        static var confirmTerminateOthers: String { Localization.translate(key: "RecentSessions.Confirm.TerminateOthers", hash: 0xced748b0d394fdf9) }
        static var errorFreshReset: String { Localization.translate(key: "RecentSessions.Error.FreshReset", hash: 0x14e13baab8212a7d) }
    }

    enum requestJoin {
        static var sent: String { Localization.translate(key: "RequestJoin.Sent", hash: 0x12647f045b67e76c) }
    }

    enum selectPeers {
        static var titleSelectChannel: String { Localization.translate(key: "SelectPeers.Title.SelectChannel", hash: 0x48612e0f3de0027e) }
        static var titleSelectChat: String { Localization.translate(key: "SelectPeers.Title.SelectChat", hash: 0xb2e7d657397e4a08) }
        static var titleSelectGroup: String { Localization.translate(key: "SelectPeers.Title.SelectGroup", hash: 0x0b3d7d4d76bfea68) }
        static var titleSelectGroupOrChannel: String { Localization.translate(key: "SelectPeers.Title.SelectGroupOrChannel", hash: 0x42ff6bf080f04bff) }
    }

    enum stars {
        static var youHaveEnough: String { Localization.translate(key: "Stars.YouHaveEnough", hash: 0xf5ea18e7c9b4d0c9) }
    }

    enum storiesHooksInstall {
        static var reactionLoadFailed: String { Localization.translate(key: "StoriesHooksInstall.ReactionLoadFailed", hash: 0xb58db697eed95951) }
    }

    enum story {
        static var errorNotExist: String { Localization.translate(key: "Story.Error.NotExist", hash: 0x7db027312392f5b6) }
    }

    enum theme {
        static var getThemeError: String { Localization.translate(key: "Theme.GetTheme.Error", hash: 0xe3a0d3328328ff20) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum wallpaperPreview {
        static var doesntExists: String { Localization.translate(key: "WallpaperPreview.DoesntExists", hash: 0x3a81fd9a7850f9eb) }
    }

    enum webApp {
        static func firstOpenTerms(_ p1: String) -> String { Localization.translate(key: "WebApp.FirstOpen.Terms", hash: 0xfb5e12d5715bebaa, [p1]) }
    }
}
