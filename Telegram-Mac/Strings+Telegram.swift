import Foundation
import Localization

enum L {
    enum account {
        static var confirmLogoutText: String { Localization.translate(key: "Account.Confirm.LogoutText", hash: 0x041c22cb9430bef4) }
    }

    enum accountViewController {
        static var descFailed: String { Localization.translate(key: "AccountViewController.Desc.Failed", hash: 0xb5a924b6825ef3c2) }
    }

    enum agent {
        static var scriptingLogInToTelegramFirst: String { Localization.translate(key: "Agent.Scripting.LogInToTelegramFirst", hash: 0xdaccccdd8395ad6e) }
        static func scriptingUnread(_ p1: Int) -> String { Localization.translate(key: "Agent.Scripting.Unread_other", pluralHashes: .init(zeroHolder: 0x7f25ccd8365e62fa, zero: 0x0271d3d9382a5fe5, one: 0x9169e1f08c53bd3d, two: 0x1aab356e8d8fb423, few: 0x7898f9cfe4abeb84, many: 0xbee017a9fb21315e, other: 0xcc90dfe8c841605f), [p1]) }
    }

    enum aiAssistant {
        static func safetyControllerFolders(_ p1: Int) -> String { Localization.translate(key: "AIAssistant.SafetyController.Folders_other", pluralHashes: .init(zeroHolder: 0x6acd336f9c891d6a, zero: 0x342c463659dcb2df, one: 0xa5627641228827b7, two: 0xf8cd7d23d25399f6, few: 0x7adde7dc376091c0, many: 0xfe699a255113a316, other: 0x4711688f3565cfd2), [p1]) }
    }

    enum alert {
        static var buttonOKUpdateApp: String { Localization.translate(key: "Alert.ButtonOK.UpdateApp", hash: 0x2731c5a995bf6428) }
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
        static var privateChannelAccessError: String { Localization.translate(key: "Alert.PrivateChannel.AccessError", hash: 0xbb4b9c5890ba0d33) }
        static var userDoesntExists: String { Localization.translate(key: "Alert.UserDoesntExists", hash: 0x75a594bfff672fec) }
        static var view: String { Localization.translate(key: "Alert.View", hash: 0xe773290e296b5270) }
    }

    enum app {
        static var menuServices: String { Localization.translate(key: "App.Menu.Services", hash: 0x1dd09e05d566acf4) }
    }

    enum appDelegate {
        static var localErasureFailed: String { Localization.translate(key: "AppDelegate.LocalErasureFailed", hash: 0x82307582318a2203) }
        static func localErasureFailedInfo(_ p1: String) -> String { Localization.translate(key: "AppDelegate.LocalErasureFailedInfo", hash: 0xb73d905da2ab928c, [p1]) }
        static var newerData: String { Localization.translate(key: "AppDelegate.NewerData", hash: 0xeaf7a9725cd04a8e) }
        static var newerDataInfo: String { Localization.translate(key: "AppDelegate.NewerDataInfo", hash: 0xfa771a694135b9f4) }
        static var olderCopies: String { Localization.translate(key: "AppDelegate.OlderCopies", hash: 0xf2850ffee4d4734b) }
        static func olderCopiesInfo(_ p1: String) -> String { Localization.translate(key: "AppDelegate.OlderCopiesInfo", hash: 0xd60e70a494ee6a50, [p1]) }
        static var olderCopiesKeep: String { Localization.translate(key: "AppDelegate.OlderCopiesKeep", hash: 0x79629c7e354a5771) }
        static var olderCopiesMove: String { Localization.translate(key: "AppDelegate.OlderCopiesMove", hash: 0x2936069016ce774d) }
        static var quit: String { Localization.translate(key: "AppDelegate.Quit", hash: 0xfe794b92c48fe92f) }
        static var showFolder: String { Localization.translate(key: "AppDelegate.ShowFolder", hash: 0x802c2727cffdc9f0) }
        static var tryAgain: String { Localization.translate(key: "AppDelegate.TryAgain", hash: 0x02ca22f43a45d2e7) }
        static var waitingForLocalErasure: String { Localization.translate(key: "AppDelegate.WaitingForLocalErasure", hash: 0x687fc7409e771bf2) }
        static var waitingForLocalErasureInfo: String { Localization.translate(key: "AppDelegate.WaitingForLocalErasureInfo", hash: 0x31f3617fa4d799ea) }
    }

    enum appUpdate {
        static var errorFailedDownload: String { Localization.translate(key: "AppUpdate.Error.FailedDownload", hash: 0xd7ab273d7050ea80) }
        static var errorFailedUpdating: String { Localization.translate(key: "AppUpdate.Error.FailedUpdating", hash: 0xd7b5e76665571fb4) }
        static var errorNoInternal: String { Localization.translate(key: "AppUpdate.Error.NoInternal", hash: 0x90ca9b394922093e) }
        static var errorWrongInternal: String { Localization.translate(key: "AppUpdate.Error.WrongInternal", hash: 0xa96ae27344d9a259) }
        static func updatedTo(_ p1: String) -> String { Localization.translate(key: "AppUpdate.UpdatedTo", hash: 0xbb5607c6b63f9ed2, [p1]) }
    }

    enum appearanceSettings {
        static var chatPreviewUserName1: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName1", hash: 0x0d4c67feaaaf3688) }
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

    enum boost {
        static func badgeLevel(_ p1: Int) -> String { Localization.translate(key: "Boost.Badge.Level", hash: 0x687525b6bba71a83, [p1]) }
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

    enum chat {
        static var contextClearHistory: String { Localization.translate(key: "Chat.Context.ClearHistory", hash: 0xf1f0f1ac3ce3a0fa) }
        static var contextTranslate: String { Localization.translate(key: "Chat.Context.Translate", hash: 0x92283b89b58c2fee) }
        static var inputDelete: String { Localization.translate(key: "Chat.Input.Delete", hash: 0xb92f052b8888f7a0) }
        static var payStarsConfirmCheckbox: String { Localization.translate(key: "Chat.PayStars.Confirm.Checkbox", hash: 0x11b83931343927c1) }
        static func payStarsConfirmMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Messages_other", pluralHashes: .init(zeroHolder: 0x629207e6915081d7, zero: 0x22d3cc6251fda0fe, one: 0xac89d8da21780f1d, two: 0xecee7bdc6cba67e1, few: 0x42a1a7ecc4eebf77, many: 0xc4af51fa2d9bb015, other: 0x545267dc2cf144bc), [p1]) }
        static func payStarsConfirmPay(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Pay_other", pluralHashes: .init(zeroHolder: 0x63a09e82e7fad64b, zero: 0xd961d1787fd3215d, one: 0x086116200d946ca9, two: 0xb3dfecdf80bb4344, few: 0x71cbe029d47cdff4, many: 0x974aa59c01805cca, other: 0x406c3b48d982c102), [p1]) }
        static func payStarsConfirmText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Text", hash: 0xd18683b82f8d00e0, [p1, p2, p3, p4]) }
        static var payStarsConfirmTitle: String { Localization.translate(key: "Chat.PayStars.Confirm.Title", hash: 0x536320ff3079073b) }
        static func secretChatPremiumRequired(_ p1: String) -> String { Localization.translate(key: "Chat.SecretChat.PremiumRequired", hash: 0xf4b17afc61b597fd, [p1]) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var sensitiveContentConfirm: String { Localization.translate(key: "Chat.SensitiveContent.Confirm", hash: 0x1164ed2be26bc52f) }
        static var sensitiveContentConfirmOk: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Ok", hash: 0x1394715fc7b34a15) }
        static var sensitiveContentConfirmThird: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Third", hash: 0xe7fbe748f5ebf373) }
        static var serviceOfferReject: String { Localization.translate(key: "Chat.Service.Offer.Reject", hash: 0x6749738786d92804) }
        static var serviceOfferRejectConfirm: String { Localization.translate(key: "Chat.Service.Offer.RejectConfirm", hash: 0x4b94c1ffd2b44515) }
    }

    enum chatLink {
        static var unavailable: String { Localization.translate(key: "ChatLink.Unavailable", hash: 0xaf005672636fa92e) }
    }

    enum chatList {
        static var addBottomSeparator: String { Localization.translate(key: "ChatList.Add.BottomSeparator", hash: 0x112b2922e30820af) }
        static var addTopSeparator: String { Localization.translate(key: "ChatList.Add.TopSeparator", hash: 0x1709cf4d6ca026a6) }
        static var contextClearHistory: String { Localization.translate(key: "ChatList.Context.ClearHistory", hash: 0xf943e17e1dbbab67) }
        static var contextDelete: String { Localization.translate(key: "ChatList.Context.Delete", hash: 0xfcb8261c09f653b4) }
        static var contextLeaveGroup: String { Localization.translate(key: "ChatList.Context.LeaveGroup", hash: 0x98ab713aa319f07e) }
        static var popoverConfirm: String { Localization.translate(key: "ChatList.Popover.Confirm", hash: 0x4298295afd57db9e) }
        static var popoverReadAll: String { Localization.translate(key: "ChatList.Popover.ReadAll", hash: 0x56228f5fec958835) }
    }

    enum chatListUI {
        static func hooksInstallDictatorCrashReport(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatListUI.HooksInstall.DictatorCrashReport", hash: 0xce2dc044f7825ff7, [p1, p2]) }
        static func hooksInstallDictatorQuitUnexpectedly(_ p1: Int) -> String { Localization.translate(key: "ChatListUI.HooksInstall.DictatorQuitUnexpectedly_other", pluralHashes: .init(zeroHolder: 0xa477227306fb07a8, zero: 0x86d4e5619ab0bfd4, one: 0x69d7a3ab208a3812, two: 0x605235d05b97c1a3, few: 0xa1fa7d76f53f29b8, many: 0xc53619bb65db85b0, other: 0x908e2148ee3727a2), [p1]) }
    }

    enum chatMessage {
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredReportAready: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Aready", hash: 0xecaecf9c619f0b85) }
        static var sponsoredReportLearnMore: String { Localization.translate(key: "ChatMessage.Sponsored.Report.LearnMore", hash: 0xb38d3cbc8efea94e) }
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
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

    enum compose {
        static func confirmStartSecretChat(_ p1: String) -> String { Localization.translate(key: "Compose.Confirm.StartSecretChat", hash: 0x17e02e65378b7792, [p1]) }
        static var selectSecretChat: String { Localization.translate(key: "Compose.Select.SecretChat", hash: 0x8543dc72c32abf59) }
    }

    enum confirm {
        static func addBotToGroup(_ p1: String) -> String { Localization.translate(key: "Confirm.AddBotToGroup", hash: 0xa771a2f4652096fc, [p1]) }
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum connectionStatus {
        static var connected: String { Localization.translate(key: "ConnectionStatus.Connected", hash: 0xdf841798ed275b46) }
        static var connecting: String { Localization.translate(key: "ConnectionStatus.Connecting", hash: 0xb06e698cc07b829f) }
        static var connectingToProxy: String { Localization.translate(key: "ConnectionStatus.ConnectingToProxy", hash: 0xdaf88fde057c3715) }
        static var updated: String { Localization.translate(key: "ConnectionStatus.Updated", hash: 0x1f1ddd58a66f0ffa) }
        static var updating: String { Localization.translate(key: "ConnectionStatus.Updating", hash: 0x2598e43071d8a9e5) }
        static var waitingForNetwork: String { Localization.translate(key: "ConnectionStatus.WaitingForNetwork", hash: 0xd0d0929d1a51d511) }
    }

    enum contacts {
        static var contacsSeparator: String { Localization.translate(key: "Contacts.ContacsSeparator", hash: 0x2a510b6e2ecc5c24) }
    }

    enum crashReport {
        static func caption(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CrashReport.Caption", hash: 0xb5fbe224d4939d82, [p1, p2, p3]) }
        static var cardInfo: String { Localization.translate(key: "CrashReport.CardInfo", hash: 0x52a554764d3de0ae) }
        static var cardTitle: String { Localization.translate(key: "CrashReport.CardTitle", hash: 0x28f8b6ee6d9838e3) }
        static func cardTitleTimes(_ p1: Int) -> String { Localization.translate(key: "CrashReport.CardTitleTimes_other", pluralHashes: .init(zeroHolder: 0x87641bf879150e2e, zero: 0xa4b6ccaec6471e5a, one: 0x594e7057a723364c, two: 0x648dccb2fe1d9e0c, few: 0xb54a9507e8b998ac, many: 0x9fb19367467dd304, other: 0xc0421287b2e34153), [p1]) }
        static func couldNotOpenBot(_ p1: String) -> String { Localization.translate(key: "CrashReport.CouldNotOpenBot", hash: 0xc1de36c5475ae669, [p1]) }
    }

    enum edit {
        static var postSuggestionDateTitle: String { Localization.translate(key: "Edit.PostSuggestion.Date.Title", hash: 0xbc1028b4b7937b33) }
    }

    enum editAccount {
        static var logout: String { Localization.translate(key: "EditAccount.Logout", hash: 0x452598b2998a54ef) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
    }

    enum fastSettings {
        static var disableDarkMode: String { Localization.translate(key: "FastSettings.DisableDarkMode", hash: 0x658f66f85dd05e04) }
        static var enableDarkMode: String { Localization.translate(key: "FastSettings.EnableDarkMode", hash: 0xaecb0cff92bb1a9e) }
        static var lockTelegram: String { Localization.translate(key: "FastSettings.LockTelegram", hash: 0x4a19906e92c86edd) }
        static var mute2Hours: String { Localization.translate(key: "FastSettings.Mute2Hours", hash: 0xc849345a68b83ede) }
        static var setPasscode: String { Localization.translate(key: "FastSettings.SetPasscode", hash: 0x5ba0a39bf5fa9504) }
        static var unmute: String { Localization.translate(key: "FastSettings.Unmute", hash: 0xabfbedbe6a339caf) }
    }

    enum fragment {
        static var starWithdraw: String { Localization.translate(key: "Fragment.Star.Withdraw", hash: 0x2d73808f3b4005a5) }
    }

    enum gift {
        static var moveToWalletSuccess: String { Localization.translate(key: "Gift.MoveToWallet.Success", hash: 0x545c4d33286217bd) }
        static var moveToWalletText: String { Localization.translate(key: "Gift.MoveToWallet.Text", hash: 0x288396a807332ecd) }
        static var moveToWalletTitle: String { Localization.translate(key: "Gift.MoveToWallet.Title", hash: 0x9ed689a1f5381d39) }
        static var optionsGiftBuyLimitReached: String { Localization.translate(key: "Gift.Options.Gift.BuyLimitReached", hash: 0xad821925a9ad8fe7) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
        static var transferMoveToWallet: String { Localization.translate(key: "Gift.Transfer.MoveToWallet", hash: 0x4fc16cbbc706b14f) }
        static var transferSendViaBlockchain: String { Localization.translate(key: "Gift.Transfer.SendViaBlockchain", hash: 0x27d2675563e5366d) }
        static var uniqueAvailability: String { Localization.translate(key: "Gift.Unique.Availability", hash: 0x6be92bd077604535) }
        static var uniqueBackdrop: String { Localization.translate(key: "Gift.Unique.Backdrop", hash: 0xbe76dfb54d867161) }
        static var uniqueModel: String { Localization.translate(key: "Gift.Unique.Model", hash: 0x5f3c1181504b1f2f) }
        static var uniqueSymbol: String { Localization.translate(key: "Gift.Unique.Symbol", hash: 0xda0d82a80ae5dad2) }
        static var unlistConfirmOk: String { Localization.translate(key: "Gift.Unlist.Confirm.Ok", hash: 0xf738f70779a0e76c) }
        static var withdrawComeBackLater: String { Localization.translate(key: "Gift.Withdraw.ComeBackLater", hash: 0xa1784593a4b34b0b) }
        static var withdrawProceed: String { Localization.translate(key: "Gift.Withdraw.Proceed", hash: 0xc5330c600333ce45) }
        static var withdrawSecurityCheck: String { Localization.translate(key: "Gift.Withdraw.SecurityCheck", hash: 0x5775f797a6ee3c86) }
        static var withdrawSecurityRequirements: String { Localization.translate(key: "Gift.Withdraw.SecurityRequirements", hash: 0x89192176b2562e71) }
        static var withdrawSetupTwoStepAuth: String { Localization.translate(key: "Gift.Withdraw.SetupTwoStepAuth", hash: 0x9b8d7547c0ea11b5) }
        static func withdrawText(_ p1: String) -> String { Localization.translate(key: "Gift.Withdraw.Text", hash: 0xf709ff7f356cb7df, [p1]) }
        static var withdrawTitle: String { Localization.translate(key: "Gift.Withdraw.Title", hash: 0xe77791cb2bcb966e) }
    }

    enum globalTimer {
        static func selectApply(_ p1: String) -> String { Localization.translate(key: "GlobalTimer.Select.Apply", hash: 0x98a898d590b098d1, [p1]) }
        static var selectStatusDisabled: String { Localization.translate(key: "GlobalTimer.Select.StatusDisabled", hash: 0x7b48caacb6b79f23) }
        static func selectStatusEnabled(_ p1: String) -> String { Localization.translate(key: "GlobalTimer.Select.StatusEnabled", hash: 0x8030b0320e6b2d7e, [p1]) }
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
        static var invalidWalletLink: String { Localization.translate(key: "InAppLinks.InvalidWalletLink", hash: 0xa8f6bd2541cc8086) }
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

    enum localAgent {
        static var hooksInstallAssistantSettings: String { Localization.translate(key: "LocalAgent.HooksInstall.AssistantSettings", hash: 0x2a4c4cc4a03bd961) }
        static var hooksInstallChat: String { Localization.translate(key: "LocalAgent.HooksInstall.Chat", hash: 0x587c3b0989360744) }
        static var hooksInstallClearHistory: String { Localization.translate(key: "LocalAgent.HooksInstall.ClearHistory", hash: 0x8b96300ef2019fc9) }
        static var hooksInstallContact: String { Localization.translate(key: "LocalAgent.HooksInstall.Contact", hash: 0x8f4a3e4e92f217f8) }
        static var hooksInstallDetachPage: String { Localization.translate(key: "LocalAgent.HooksInstall.DetachPage", hash: 0x86ebfb1712e99be2) }
        static var hooksInstallDetachWindow: String { Localization.translate(key: "LocalAgent.HooksInstall.DetachWindow", hash: 0xd0371ffb9754133b) }
        static func hooksInstallDetached(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.Detached", hash: 0x9164e8e4ed15f047, [p1]) }
        static func hooksInstallDownloading(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.Downloading", hash: 0x47134ebb3b8a1186, [p1]) }
        static var hooksInstallGroupCall: String { Localization.translate(key: "LocalAgent.HooksInstall.GroupCall", hash: 0x8c438dca747ff169) }
        static var hooksInstallGroupCallFallback: String { Localization.translate(key: "LocalAgent.HooksInstall.GroupCallFallback", hash: 0x53a8208df32b4843) }
        static var hooksInstallInstall: String { Localization.translate(key: "LocalAgent.HooksInstall.Install", hash: 0x2d1aa3113ef3e5a0) }
        static var hooksInstallInstalling: String { Localization.translate(key: "LocalAgent.HooksInstall.Installing", hash: 0xdfb970b70ee21953) }
        static var hooksInstallInstantView: String { Localization.translate(key: "LocalAgent.HooksInstall.InstantView", hash: 0xe3bf232e9841fe88) }
        static var hooksInstallLocationAwaitingPermission: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationAwaitingPermission", hash: 0x980d35c7eb324427) }
        static var hooksInstallLocationDenied: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationDenied", hash: 0xa25305941070f211) }
        static var hooksInstallLocationDisabled: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationDisabled", hash: 0x0ae57fb709b70a21) }
        static var hooksInstallLocationNeedsWifi: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationNeedsWifi", hash: 0xed3678514afa632d) }
        static var hooksInstallMiniApp: String { Localization.translate(key: "LocalAgent.HooksInstall.MiniApp", hash: 0x1109879d015b21c2) }
        static func hooksInstallMiniAppBot(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.MiniAppBot", hash: 0xd72725351b11d88c, [p1]) }
        static var hooksInstallOpen: String { Localization.translate(key: "LocalAgent.HooksInstall.Open", hash: 0xfb4f15b638bf4f3f) }
        static var hooksInstallPreparing: String { Localization.translate(key: "LocalAgent.HooksInstall.Preparing", hash: 0xbbdce9ba75a9a0d1) }
        static var hooksInstallProfile: String { Localization.translate(key: "LocalAgent.HooksInstall.Profile", hash: 0x51384a701e33160f) }
        static func hooksInstallScriptThrew(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.ScriptThrew", hash: 0xad2ccd4363ef0b32, [p1]) }
        static var hooksInstallSecretChat: String { Localization.translate(key: "LocalAgent.HooksInstall.SecretChat", hash: 0xa8af67440ebca11f) }
        static var hooksInstallSwitchingAccounts: String { Localization.translate(key: "LocalAgent.HooksInstall.SwitchingAccounts", hash: 0xa88d83ce2d19c8f3) }
        static var hooksInstallTelegramWindow: String { Localization.translate(key: "LocalAgent.HooksInstall.TelegramWindow", hash: 0x88daefcbe012ecd2) }
        static var hooksInstallWebPage: String { Localization.translate(key: "LocalAgent.HooksInstall.WebPage", hash: 0x697c878802d4f1bd) }
        static var hooksInstallWidgetInvalidJSON: String { Localization.translate(key: "LocalAgent.HooksInstall.WidgetInvalidJSON", hash: 0x6f4dfcb4959aa9ef) }
        static var hooksInstallWidgetNotLoaded: String { Localization.translate(key: "LocalAgent.HooksInstall.WidgetNotLoaded", hash: 0xc008950e9c04af1a) }
        static var hooksInstallWidgetStopped: String { Localization.translate(key: "LocalAgent.HooksInstall.WidgetStopped", hash: 0x0e892b7b6c44ff65) }
        static var hooksInstallWindow: String { Localization.translate(key: "LocalAgent.HooksInstall.Window", hash: 0x631a7be73c67f7c6) }
        static var hooksInstallYou: String { Localization.translate(key: "LocalAgent.HooksInstall.You", hash: 0xde891f2e803d798a) }
    }

    enum localization {
        static var previewErrorGeneric: String { Localization.translate(key: "Localization.Preview.Error.Generic", hash: 0x7d89f582ff8822d7) }
    }

    enum lockdown {
        static var blockedAssistantAction: String { Localization.translate(key: "Lockdown.Blocked.AssistantAction", hash: 0xed8b80b4bdf446d3) }
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedMiniApps: String { Localization.translate(key: "Lockdown.Blocked.MiniApps", hash: 0x35998c6cea3db81f) }
        static var confirmOpenGame: String { Localization.translate(key: "Lockdown.Confirm.OpenGame", hash: 0x6ded83f4c12581d6) }
        static var confirmOpenGameTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenGameTitle", hash: 0xaf490c2d06d6176a) }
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

    enum loomDeveloper {
        static var consentBlockedDetail: String { Localization.translate(key: "LoomDeveloper.Consent.BlockedDetail", hash: 0x10ac77ab3e281b84) }
        static var consentBlockedTitle: String { Localization.translate(key: "LoomDeveloper.Consent.BlockedTitle", hash: 0x0cdd648f668a692a) }
        static func consentOriginDemo(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.Consent.OriginDemo", hash: 0x6dbe8a0c8dbf5761, [p1]) }
        static var consentOriginScreen: String { Localization.translate(key: "LoomDeveloper.Consent.OriginScreen", hash: 0xb75bada093ccfc8e) }
        static var consentOriginTyped: String { Localization.translate(key: "LoomDeveloper.Consent.OriginTyped", hash: 0xb92fa7a1495f9751) }
        static func editedCopyPublisherChanges(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyPublisherChanges", hash: 0xbbd767f39a337ed6, [p1, p2]) }
        static func editedCopyYourEdits(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyYourEdits", hash: 0xf4324f9d5ba50026, [p1]) }
    }

    enum mainViewController {
        static var aiAssistant: String { Localization.translate(key: "MainViewController.AIAssistant", hash: 0xc1af8580074f3abd) }
        static var news: String { Localization.translate(key: "MainViewController.News", hash: 0xb63a36e554ea5b6c) }
    }

    enum modal {
        static var `set`: String { Localization.translate(key: "Modal.Set", hash: 0xc5fb3547f5f2a890) }
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var send: String { Localization.translate(key: "Modal.Send", hash: 0xdd61767489acc34f) }
    }

    enum monetization {
        static var introUnderstood: String { Localization.translate(key: "Monetization.Intro.Understood", hash: 0x36d9154435c6247c) }
        static var withdrawEnterPasswordText: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Text", hash: 0x04eb5ae53eeca11c) }
        static var withdrawEnterPasswordTitle: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Title", hash: 0xc50164f619dee3cc) }
        static var withdrawErrorText: String { Localization.translate(key: "Monetization.Withdraw.Error.Text", hash: 0x9d41ebd7395a37d9) }
    }

    enum notification {
        static func contactReacted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.Contact.Reacted", hash: 0xef8f49a6e50481b3, [p1, p2]) }
        static func groupReacted(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.Group.Reacted", hash: 0x085eb2ffdb02176a, [p1, p2, p3]) }
        static var inputReply: String { Localization.translate(key: "Notification.Input.Reply", hash: 0x7cd334691b6f3844) }
        static var lockedPreview: String { Localization.translate(key: "Notification.LockedPreview", hash: 0xc26ee4289cb97b3b) }
        static var markAsRead: String { Localization.translate(key: "Notification.MarkAsRead", hash: 0xa58fbbd116e0ccb9) }
        static var reactionHidden: String { Localization.translate(key: "Notification.Reaction.Hidden", hash: 0x975dcf72da0821c4) }
        static var reminder: String { Localization.translate(key: "Notification.Reminder", hash: 0xf2cea445bd12a53b) }
        static var reply: String { Localization.translate(key: "Notification.Reply", hash: 0xf1f5673486b28818) }
        static var storyHidden: String { Localization.translate(key: "Notification.Story.Hidden", hash: 0x274be98f5517acbc) }
        static var storyPosted: String { Localization.translate(key: "Notification.Story.Posted", hash: 0xe653f5e8a150e1ef) }
        static var titleReply: String { Localization.translate(key: "Notification.Title.Reply", hash: 0x528579c93f574bab) }
    }

    enum passcode {
        static var strengthEstimateNormal: String { Localization.translate(key: "Passcode.StrengthEstimate.Normal", hash: 0x868dfe9c49fad2c6) }
        static var strengthEstimateStrong: String { Localization.translate(key: "Passcode.StrengthEstimate.Strong", hash: 0x485bc307a0ee1769) }
        static var strengthEstimateWeak: String { Localization.translate(key: "Passcode.StrengthEstimate.Weak", hash: 0x96f64b6cea21496a) }
    }

    enum payments {
        static var invoiceAlreadyActive: String { Localization.translate(key: "Payments.Invoice.AlreadyActive", hash: 0x19d2cb4b646708cb) }
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum peerInfo {
        static var blockUser: String { Localization.translate(key: "PeerInfo.BlockUser", hash: 0x14bed85752394735) }
        static func confirmAddMembers1(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Confirm.AddMembers1_other", pluralHashes: .init(zeroHolder: 0x999aea324aa3a044, zero: 0x4a9a101c27b8c5ba, one: 0x0ef2dc8644343cbd, two: 0xacf036c3dec63bd9, few: 0xce6e687164bce8dc, many: 0x6975e32caf26181e, other: 0xb2d64c1d94bdf7d6), [p1]) }
        static var report: String { Localization.translate(key: "PeerInfo.Report", hash: 0x20d26e8d29a66f67) }
    }

    enum peerMedia {
        static var savedMessages: String { Localization.translate(key: "PeerMedia.SavedMessages", hash: 0xb98b9e929c5c2780) }
    }

    enum plugins {
        static func editFailed(_ p1: String) -> String { Localization.translate(key: "Plugins.EditFailed", hash: 0x0c3290e469c235c6, [p1]) }
        static var showInSettings: String { Localization.translate(key: "Plugins.ShowInSettings", hash: 0xc5e95c52f6392f63) }
        static func studioInstallFailed(_ p1: String) -> String { Localization.translate(key: "Plugins.StudioInstallFailed", hash: 0x603840a599e2b18d, [p1]) }
        static func studioInstalled(_ p1: String) -> String { Localization.translate(key: "Plugins.StudioInstalled", hash: 0xc9c7832165915356, [p1]) }
        static var studioInstalledFromChat: String { Localization.translate(key: "Plugins.StudioInstalledFromChat", hash: 0xf00aae38ccab0079) }
        static var studioOrigin: String { Localization.translate(key: "Plugins.StudioOrigin", hash: 0x94e09d3f3420fc2d) }
        static var studioUnavailable: String { Localization.translate(key: "Plugins.StudioUnavailable", hash: 0x284bd499caa60e0b) }
    }

    enum premium {
        static var giftTitle: String { Localization.translate(key: "Premium.Gift.Title", hash: 0x8547bdc056edb93f) }
        static var offsetAlreadyHave: String { Localization.translate(key: "Premium.Offset.AlreadyHave", hash: 0xa9eed116177fd7d2) }
    }

    enum recentSessions {
        static var confirmTerminateOthers: String { Localization.translate(key: "RecentSessions.Confirm.TerminateOthers", hash: 0xced748b0d394fdf9) }
    }

    enum requestJoin {
        static var sent: String { Localization.translate(key: "RequestJoin.Sent", hash: 0x12647f045b67e76c) }
    }

    enum savedAs {
        static var modalOk: String { Localization.translate(key: "SavedAs.ModalOk", hash: 0x4003eae4591ef1a9) }
    }

    enum secureId {
        static var appVersionOutdated: String { Localization.translate(key: "SecureId.AppVersionOutdated", hash: 0x02a423c9dac47fee) }
        static var loginText: String { Localization.translate(key: "SecureId.LoginText", hash: 0xe52fe3ade8042286) }
    }

    enum selectPeers {
        static var titleSelectChannel: String { Localization.translate(key: "SelectPeers.Title.SelectChannel", hash: 0x48612e0f3de0027e) }
        static var titleSelectChat: String { Localization.translate(key: "SelectPeers.Title.SelectChat", hash: 0xb2e7d657397e4a08) }
        static var titleSelectGroup: String { Localization.translate(key: "SelectPeers.Title.SelectGroup", hash: 0x0b3d7d4d76bfea68) }
        static var titleSelectGroupOrChannel: String { Localization.translate(key: "SelectPeers.Title.SelectGroupOrChannel", hash: 0x42ff6bf080f04bff) }
    }

    enum shareFolder {
        static var nameLinkPlaceholder: String { Localization.translate(key: "ShareFolder.NameLink.Placeholder", hash: 0x832714c093e2285f) }
        static var nameLinkTitle: String { Localization.translate(key: "ShareFolder.NameLink.Title", hash: 0x7f5c595edebc27f3) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static var nftSellButtonSell: String { Localization.translate(key: "Star.Nft.Sell.Button.Sell", hash: 0x8e3ee72434cbcc1e) }
    }

    enum starGift {
        static var offerConfirmTitle: String { Localization.translate(key: "StarGift.Offer.ConfirmTitle", hash: 0x163d3eac4ed41e73) }
    }

    enum stars {
        static var youHaveEnough: String { Localization.translate(key: "Stars.YouHaveEnough", hash: 0xf5ea18e7c9b4d0c9) }
    }

    enum statusBar {
        static var activate: String { Localization.translate(key: "StatusBar.Activate", hash: 0x5b4099d2c34aecfd) }
        static var hide: String { Localization.translate(key: "StatusBar.Hide", hash: 0x50bf7ff1b91ab585) }
        static var quit: String { Localization.translate(key: "StatusBar.Quit", hash: 0x7e10ac13536db748) }
    }

    enum storiesHooksInstall {
        static var reactionLoadFailed: String { Localization.translate(key: "StoriesHooksInstall.ReactionLoadFailed", hash: 0xb58db697eed95951) }
    }

    enum story {
        static var errorNotExist: String { Localization.translate(key: "Story.Error.NotExist", hash: 0x7db027312392f5b6) }
        static var repostToMy: String { Localization.translate(key: "Story.RepostToMy", hash: 0x048b001091267251) }
    }

    enum telegram {
        static var layoutAccountController: String { Localization.translate(key: "Telegram.LayoutAccountController", hash: 0xe63c3201f2c5c3e5) }
        static var layoutRecentCallsViewController: String { Localization.translate(key: "Telegram.LayoutRecentCallsViewController", hash: 0xb94bfcdf390472fa) }
    }

    enum text {
        static var contextCopyCode: String { Localization.translate(key: "Text.Context.Copy.Code", hash: 0x78411bebee747183) }
        static var contextCopyCommand: String { Localization.translate(key: "Text.Context.Copy.Command", hash: 0x4cfb1472a7b56984) }
        static var contextCopyEmail: String { Localization.translate(key: "Text.Context.Copy.Email", hash: 0x3967acbe0195d6e9) }
        static var contextCopyEmojiPack: String { Localization.translate(key: "Text.Context.Copy.EmojiPack", hash: 0xdb15d64bb4fa7d04) }
        static var contextCopyHashtag: String { Localization.translate(key: "Text.Context.Copy.Hashtag", hash: 0xd08f5196bbf1835c) }
        static var contextCopyInviteLink: String { Localization.translate(key: "Text.Context.Copy.InviteLink", hash: 0x2e524286b105796d) }
        static var contextCopyLink: String { Localization.translate(key: "Text.Context.Copy.Link", hash: 0x0c06cd57bf649da8) }
        static var contextCopyStickerPack: String { Localization.translate(key: "Text.Context.Copy.StickerPack", hash: 0x060b790c295f6ffe) }
        static var contextCopyUsername: String { Localization.translate(key: "Text.Context.Copy.Username", hash: 0x01762f8874e55b61) }
    }

    enum theme {
        static var getThemeError: String { Localization.translate(key: "Theme.GetTheme.Error", hash: 0xe3a0d3328328ff20) }
    }

    enum tonAmountFormat {
        static func gram(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Gram", hash: 0x38f3539525e3120d, [p1]) }
    }

    enum twoStepAuth {
        static var floodError: String { Localization.translate(key: "TwoStepAuth.FloodError", hash: 0x93235f5b577ac241) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum wallet {
        static var biometricsConfirmAccess: String { Localization.translate(key: "Wallet.Biometrics.ConfirmAccess", hash: 0x295f40fdc8a7adbd) }
        static var biometricsEnableReason: String { Localization.translate(key: "Wallet.Biometrics.EnableReason", hash: 0xff5497a22c85a760) }
        static var controllerConfirm: String { Localization.translate(key: "Wallet.Controller.Confirm", hash: 0xad704b02eafd3712) }
        static var sendControllerTransferFailedDetailedInfo: String { Localization.translate(key: "Wallet.SendController.TransferFailedDetailedInfo", hash: 0xc0bd5ca14cd677ca) }
        static var sendControllerTransferFailedTitle: String { Localization.translate(key: "Wallet.SendController.TransferFailedTitle", hash: 0x3b2afde4c4e062bb) }
        static var settingsControllerWalletChanged: String { Localization.translate(key: "Wallet.SettingsController.WalletChanged", hash: 0xd2da0e71637f217d) }
        static var settingsControllerWalletChangedInfo: String { Localization.translate(key: "Wallet.SettingsController.WalletChangedInfo", hash: 0x8460fef3dd2691ee) }
        static var tonConnectErrorBridgeUnavailable: String { Localization.translate(key: "Wallet.TonConnect.Error.BridgeUnavailable", hash: 0x2aef37601a8e4831) }
        static var tonConnectErrorConflictingLink: String { Localization.translate(key: "Wallet.TonConnect.Error.ConflictingLink", hash: 0xa307b74e43d0fbeb) }
        static var tonConnectErrorExpired: String { Localization.translate(key: "Wallet.TonConnect.Error.Expired", hash: 0x26cbda6a99f57586) }
        static var tonConnectErrorHandledElsewhere: String { Localization.translate(key: "Wallet.TonConnect.Error.HandledElsewhere", hash: 0x0116166ef85a3abf) }
        static var tonConnectErrorInsufficientBalance: String { Localization.translate(key: "Wallet.TonConnect.Error.InsufficientBalance", hash: 0xc2ddf5ad39677bf9) }
        static var tonConnectErrorInvalidLink: String { Localization.translate(key: "Wallet.TonConnect.Error.InvalidLink", hash: 0x0acebcf2085b99bf) }
        static var tonConnectErrorInvalidManifest: String { Localization.translate(key: "Wallet.TonConnect.Error.InvalidManifest", hash: 0x96e167ceed02372e) }
        static var tonConnectErrorKeyMismatch: String { Localization.translate(key: "Wallet.TonConnect.Error.KeyMismatch", hash: 0xe0bafdfb9a03c454) }
        static var tonConnectErrorOutcomeUnknown: String { Localization.translate(key: "Wallet.TonConnect.Error.OutcomeUnknown", hash: 0xd87de1444ef922da) }
        static var tonConnectErrorUnavailable: String { Localization.translate(key: "Wallet.TonConnect.Error.Unavailable", hash: 0xc828013415f46593) }
        static var tonConnectErrorWrongNetwork: String { Localization.translate(key: "Wallet.TonConnect.Error.WrongNetwork", hash: 0x6ae57481c2f68d6c) }
        static var tonConnectRetry: String { Localization.translate(key: "Wallet.TonConnect.Retry", hash: 0x2c4b7332d6865138) }
        static var transactionControllerPlatformFee: String { Localization.translate(key: "Wallet.TransactionController.PlatformFee", hash: 0x5445a27ca2c07886) }
        static var transactionControllerProceed: String { Localization.translate(key: "Wallet.TransactionController.Proceed", hash: 0xc8213204ded9f275) }
    }

    enum walletUI {
        static var integrationAwaitOnchainConfirmation: String { Localization.translate(key: "WalletUI.Integration.AwaitOnchainConfirmation", hash: 0x1230a1647b2f9f35) }
        static var integrationAwaitWalletFunds: String { Localization.translate(key: "WalletUI.Integration.AwaitWalletFunds", hash: 0x7538d9f3fcc1b92c) }
        static var integrationBuyFromFragment: String { Localization.translate(key: "WalletUI.Integration.BuyFromFragment", hash: 0x2f1bc7390f741360) }
        static func integrationBuyGift(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.BuyGift", hash: 0x9245e1174aab0324, [p1]) }
        static func integrationBuyGiftForRecipient(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.BuyGiftForRecipient", hash: 0xa3fcdfc097ea35c0, [p1]) }
        static var integrationBuyOnBlockchain: String { Localization.translate(key: "WalletUI.Integration.BuyOnBlockchain", hash: 0x65648d3d5a3e4932) }
        static var integrationChangePrice: String { Localization.translate(key: "WalletUI.Integration.ChangePrice", hash: 0xdf3949d1944c74bc) }
        static func integrationChangePriceConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.ChangePriceConfirmation", hash: 0x15674d336702fe81, [p1, p2]) }
        static var integrationCheckServiceChat: String { Localization.translate(key: "WalletUI.Integration.CheckServiceChat", hash: 0x11e47ac889f0aba7) }
        static var integrationCheckWithdrawalStatus: String { Localization.translate(key: "WalletUI.Integration.CheckWithdrawalStatus", hash: 0xbe2d060949997be1) }
        static var integrationConfirm: String { Localization.translate(key: "WalletUI.Integration.Confirm", hash: 0xdd840e3d7d9836b6) }
        static var integrationConfirmSale: String { Localization.translate(key: "WalletUI.Integration.ConfirmSale", hash: 0x88e5b3997ba7ee9b) }
        static var integrationContractFee: String { Localization.translate(key: "WalletUI.Integration.ContractFee", hash: 0xc69f34478cdf8ac9) }
        static var integrationContractPayment: String { Localization.translate(key: "WalletUI.Integration.ContractPayment", hash: 0x774ee80b917cc685) }
        static var integrationContractPaymentIncludesFees: String { Localization.translate(key: "WalletUI.Integration.ContractPaymentIncludesFees", hash: 0x04a07314395acb9c) }
        static var integrationDeclineRequested: String { Localization.translate(key: "WalletUI.Integration.DeclineRequested", hash: 0x458eefafe5c7e489) }
        static func integrationEarlyWithdrawalCost(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.EarlyWithdrawalCost", hash: 0xf407df50e5de7f8a, [p1, p2]) }
        static var integrationEarningsInWallet: String { Localization.translate(key: "WalletUI.Integration.EarningsInWallet", hash: 0x527eaca433fc4cc9) }
        static var integrationEstimatedNetworkFee: String { Localization.translate(key: "WalletUI.Integration.EstimatedNetworkFee", hash: 0x977d3deb4ef783a5) }
        static var integrationGaslessAlternative: String { Localization.translate(key: "WalletUI.Integration.GaslessAlternative", hash: 0xb1f29a8a89c72bd5) }
        static var integrationGiftNotFound: String { Localization.translate(key: "WalletUI.Integration.GiftNotFound", hash: 0x4adb634a96866f1f) }
        static var integrationGiftOfferIneligible: String { Localization.translate(key: "WalletUI.Integration.GiftOfferIneligible", hash: 0xe9a206eeb593e9fd) }
        static func integrationGramHeldUntil(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.GramHeldUntil", hash: 0x79340c26c3a0c8b3, [p1, p2]) }
        static func integrationIssuedAvailability(_ p1: Int, _ p2: String, _ p3: String) -> String { Localization.translate(key: "WalletUI.Integration.IssuedAvailability_other", pluralHashes: .init(zeroHolder: 0xc1064cda27f369d1, zero: 0x2787d1d76e8ad920, one: 0xa024092570855281, two: 0x83ca6f9e567dd5ac, few: 0xca7876a90e52dee0, many: 0x98d43e1e47d1c8f8, other: 0x64fcfb477d53031a), [p1, p2, p3]) }
        static func integrationListGiftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.ListGiftConfirmation", hash: 0xd5524d5819608663, [p1, p2]) }
        static var integrationListOnFragment: String { Localization.translate(key: "WalletUI.Integration.ListOnFragment", hash: 0x6a7d3dd1763d20e4) }
        static var integrationListingPrice: String { Localization.translate(key: "WalletUI.Integration.ListingPrice", hash: 0x30818ef99b819258) }
        static var integrationListingTransactionInProgress: String { Localization.translate(key: "WalletUI.Integration.ListingTransactionInProgress", hash: 0x2695742fe23fab0e) }
        static var integrationListingsUnavailable: String { Localization.translate(key: "WalletUI.Integration.ListingsUnavailable", hash: 0x191df8be91e679d0) }
        static func integrationMoveEarningsPassword(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.MoveEarningsPassword", hash: 0x3780f0849aaaf62c, [p1]) }
        static func integrationMoveGramEarnings(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.MoveGramEarnings", hash: 0x302d67339832587f, [p1]) }
        static func integrationNetworkFee(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.NetworkFee", hash: 0xe87594d5f7cf8863, [p1]) }
        static var integrationNewListingPrice: String { Localization.translate(key: "WalletUI.Integration.NewListingPrice", hash: 0x2ebe5ac3d6987439) }
        static var integrationNotForSale: String { Localization.translate(key: "WalletUI.Integration.NotForSale", hash: 0xac24835f58aa8e30) }
        static var integrationNotMinted: String { Localization.translate(key: "WalletUI.Integration.NotMinted", hash: 0xe02cf6b2ea0f2611) }
        static var integrationNotOwner: String { Localization.translate(key: "WalletUI.Integration.NotOwner", hash: 0x842348ae73a4197a) }
        static var integrationOfferActionExpired: String { Localization.translate(key: "WalletUI.Integration.OfferActionExpired", hash: 0xbcda522b469d7402) }
        static var integrationOfferActionInProgress: String { Localization.translate(key: "WalletUI.Integration.OfferActionInProgress", hash: 0x1e6093d1048911ce) }
        static var integrationOfferExpires: String { Localization.translate(key: "WalletUI.Integration.OfferExpires", hash: 0x6048882d390294fb) }
        static func integrationOfferGiftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.OfferGiftConfirmation", hash: 0x3e1cbb92d353e3f7, [p1, p2]) }
        static var integrationOfferRefundNote: String { Localization.translate(key: "WalletUI.Integration.OfferRefundNote", hash: 0xd778a409232737de) }
        static var integrationOfferSent: String { Localization.translate(key: "WalletUI.Integration.OfferSent", hash: 0x21c8fc0e6f559cc6) }
        static var integrationOfferSubmitted: String { Localization.translate(key: "WalletUI.Integration.OfferSubmitted", hash: 0x4709499f0b513032) }
        static var integrationOfferUnavailable: String { Localization.translate(key: "WalletUI.Integration.OfferUnavailable", hash: 0x72bc6038a47bbe53) }
        static var integrationOpenWallet: String { Localization.translate(key: "WalletUI.Integration.OpenWallet", hash: 0x75220a9e97354cb2) }
        static var integrationOpenWalletToContinue: String { Localization.translate(key: "WalletUI.Integration.OpenWalletToContinue", hash: 0xeb0ae55aa06d2645) }
        static var integrationOwnerReceives: String { Localization.translate(key: "WalletUI.Integration.OwnerReceives", hash: 0x13b68f35fead8f3a) }
        static var integrationPaidMessageRequired: String { Localization.translate(key: "WalletUI.Integration.PaidMessageRequired", hash: 0x5a6720a89e90aeb4) }
        static var integrationPrice: String { Localization.translate(key: "WalletUI.Integration.Price", hash: 0x4d763cf0e8268bbc) }
        static var integrationPriceChanged: String { Localization.translate(key: "WalletUI.Integration.PriceChanged", hash: 0xa46ae156ae03f524) }
        static var integrationPriceInvalid: String { Localization.translate(key: "WalletUI.Integration.PriceInvalid", hash: 0x643c3a585646fb8f) }
        static var integrationRecipient: String { Localization.translate(key: "WalletUI.Integration.Recipient", hash: 0x781c24c46af7f04f) }
        static var integrationRefundAfterConfirmation: String { Localization.translate(key: "WalletUI.Integration.RefundAfterConfirmation", hash: 0xfead5b1a550ad312) }
        static func integrationRequiredWalletBalance(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.RequiredWalletBalance", hash: 0x17d5303616da02e5, [p1]) }
        static var integrationSaleActive: String { Localization.translate(key: "WalletUI.Integration.SaleActive", hash: 0xbe5734c0c47abce5) }
        static var integrationSaleContract: String { Localization.translate(key: "WalletUI.Integration.SaleContract", hash: 0x96a16d1cf89aac35) }
        static var integrationSaleInactive: String { Localization.translate(key: "WalletUI.Integration.SaleInactive", hash: 0x9a65cc9d76a52a8a) }
        static var integrationSelfPurchase: String { Localization.translate(key: "WalletUI.Integration.SelfPurchase", hash: 0xb126f649af6d7cd9) }
        static func integrationSellGiftConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.SellGiftConfirmation", hash: 0x3cb155b3ff77674c, [p1, p2]) }
        static var integrationSetUpWalletForOffer: String { Localization.translate(key: "WalletUI.Integration.SetUpWalletForOffer", hash: 0xd2c738117d0f52b2) }
        static var integrationSubmissionStatusUnknown: String { Localization.translate(key: "WalletUI.Integration.SubmissionStatusUnknown", hash: 0x82e9b92fbd6556cb) }
        static var integrationSubmittedToWallet: String { Localization.translate(key: "WalletUI.Integration.SubmittedToWallet", hash: 0xf4c12c42faad2d2f) }
        static var integrationTransactionCreationFailed: String { Localization.translate(key: "WalletUI.Integration.TransactionCreationFailed", hash: 0xfc2584690e3bcaf0) }
        static var integrationUnlistSummary: String { Localization.translate(key: "WalletUI.Integration.UnlistSummary", hash: 0x8728df6cf476082b) }
        static func integrationUnlistTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.UnlistTitle", hash: 0x00868e35afe3b517, [p1, p2]) }
        static var integrationUseGramEarnings: String { Localization.translate(key: "WalletUI.Integration.UseGramEarnings", hash: 0xfd1204ab767ce5eb) }
        static var integrationWalletBalanceUpdated: String { Localization.translate(key: "WalletUI.Integration.WalletBalanceUpdated", hash: 0x4683e102945bd20c) }
        static var integrationWalletCreating: String { Localization.translate(key: "WalletUI.Integration.WalletCreating", hash: 0xdc0441bcb6698401) }
        static var integrationWalletMayCoverFee: String { Localization.translate(key: "WalletUI.Integration.WalletMayCoverFee", hash: 0x42967d9e9459e4e3) }
        static var integrationWalletPayment: String { Localization.translate(key: "WalletUI.Integration.WalletPayment", hash: 0xa016933c6ce57ce2) }
        static var integrationWalletTransfer: String { Localization.translate(key: "WalletUI.Integration.WalletTransfer", hash: 0x529de2f662da8421) }
        static var integrationWalletUnavailable: String { Localization.translate(key: "WalletUI.Integration.WalletUnavailable", hash: 0xcf31a939bf48df01) }
        static func integrationWithdrawForFee(_ p1: String) -> String { Localization.translate(key: "WalletUI.Integration.WithdrawForFee", hash: 0x049a8850ee5b359b, [p1]) }
        static var integrationWithdrawOffer: String { Localization.translate(key: "WalletUI.Integration.WithdrawOffer", hash: 0xe6980401fdf3dbd2) }
        static func integrationWithdrawOfferConfirmation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WalletUI.Integration.WithdrawOfferConfirmation", hash: 0xd3162a628d12b90b, [p1, p2]) }
        static var integrationWithdrawalStatusUnknown: String { Localization.translate(key: "WalletUI.Integration.WithdrawalStatusUnknown", hash: 0x5b9b1118204e479d) }
        static var integrationWithdrawalSubmitted: String { Localization.translate(key: "WalletUI.Integration.WithdrawalSubmitted", hash: 0x02769c64b6999608) }
        static var integrationYouReceive: String { Localization.translate(key: "WalletUI.Integration.YouReceive", hash: 0xea939425f022a373) }
        static var integrationYourOffer: String { Localization.translate(key: "WalletUI.Integration.YourOffer", hash: 0x206c314843385d4b) }
    }

    enum wallpaperPreview {
        static var doesntExists: String { Localization.translate(key: "WallpaperPreview.DoesntExists", hash: 0x3a81fd9a7850f9eb) }
    }

    enum webApp {
        static func firstOpenTerms(_ p1: String) -> String { Localization.translate(key: "WebApp.FirstOpen.Terms", hash: 0xfb5e12d5715bebaa, [p1]) }
    }
}
