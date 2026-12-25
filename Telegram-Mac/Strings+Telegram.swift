import Foundation
import Localization

enum L {
    enum agent {
        static var scriptingLogInToTelegramFirst: String { Localization.translate(key: "Agent.Scripting.LogInToTelegramFirst", hash: 0xdaccccdd8395ad6e) }
        static func scriptingUnread(_ p1: Int) -> String { Localization.translate(key: "Agent.Scripting.Unread_other", pluralHashes: .init(zeroHolder: 0x7f25ccd8365e62fa, zero: 0x0271d3d9382a5fe5, one: 0x9169e1f08c53bd3d, two: 0x1aab356e8d8fb423, few: 0x7898f9cfe4abeb84, many: 0xbee017a9fb21315e, other: 0xcc90dfe8c841605f), [p1]) }
    }

    enum aiAssistant {
        static var setupStageOpenDictator: String { Localization.translate(key: "AIAssistant.SetupStage.OpenDictator", hash: 0x8d538508fd8d2c55) }
    }

    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var userDoesntExists: String { Localization.translate(key: "Alert.UserDoesntExists", hash: 0x75a594bfff672fec) }
        static var view: String { Localization.translate(key: "Alert.View", hash: 0xe773290e296b5270) }
    }

    enum app {
        static var menuServices: String { Localization.translate(key: "App.Menu.Services", hash: 0x1dd09e05d566acf4) }
    }

    enum appDelegate {
        static var dataUnavailable: String { Localization.translate(key: "AppDelegate.DataUnavailable", hash: 0x37d8840604f7ef4d) }
        static var dataUnavailableInfo: String { Localization.translate(key: "AppDelegate.DataUnavailableInfo", hash: 0xc10f70db7a568175) }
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

    enum chat {
        static var contextClearHistory: String { Localization.translate(key: "Chat.Context.ClearHistory", hash: 0xf1f0f1ac3ce3a0fa) }
        static var inputDelete: String { Localization.translate(key: "Chat.Input.Delete", hash: 0xb92f052b8888f7a0) }
    }

    enum chatList {
        static var contextClearHistory: String { Localization.translate(key: "ChatList.Context.ClearHistory", hash: 0xf943e17e1dbbab67) }
        static var contextDelete: String { Localization.translate(key: "ChatList.Context.Delete", hash: 0xfcb8261c09f653b4) }
        static var contextLeaveGroup: String { Localization.translate(key: "ChatList.Context.LeaveGroup", hash: 0x98ab713aa319f07e) }
    }

    enum chatListUI {
        static func hooksInstallDictatorCrashReport(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatListUI.HooksInstall.DictatorCrashReport", hash: 0xce2dc044f7825ff7, [p1, p2]) }
        static func hooksInstallDictatorQuitUnexpectedly(_ p1: Int) -> String { Localization.translate(key: "ChatListUI.HooksInstall.DictatorQuitUnexpectedly_other", pluralHashes: .init(zeroHolder: 0xa477227306fb07a8, zero: 0x86d4e5619ab0bfd4, one: 0x69d7a3ab208a3812, two: 0x605235d05b97c1a3, few: 0xa1fa7d76f53f29b8, many: 0xc53619bb65db85b0, other: 0x908e2148ee3727a2), [p1]) }
    }

    enum compose {
        static var selectSecretChat: String { Localization.translate(key: "Compose.Select.SecretChat", hash: 0x8543dc72c32abf59) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum crashReport {
        static func caption(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "CrashReport.Caption", hash: 0xb5fbe224d4939d82, [p1, p2, p3]) }
        static var cardInfo: String { Localization.translate(key: "CrashReport.CardInfo", hash: 0x52a554764d3de0ae) }
        static var cardTitle: String { Localization.translate(key: "CrashReport.CardTitle", hash: 0x28f8b6ee6d9838e3) }
        static func cardTitleTimes(_ p1: Int) -> String { Localization.translate(key: "CrashReport.CardTitleTimes_other", pluralHashes: .init(zeroHolder: 0x87641bf879150e2e, zero: 0xa4b6ccaec6471e5a, one: 0x594e7057a723364c, two: 0x648dccb2fe1d9e0c, few: 0xb54a9507e8b998ac, many: 0x9fb19367467dd304, other: 0xc0421287b2e34153), [p1]) }
        static func couldNotOpenBot(_ p1: String) -> String { Localization.translate(key: "CrashReport.CouldNotOpenBot", hash: 0xc1de36c5475ae669, [p1]) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
    }

    enum focusFilter {
        static var unavailableMessage: String { Localization.translate(key: "FocusFilter.Unavailable.Message", hash: 0xbc1f3f47b989be93) }
        static var unavailableTitle: String { Localization.translate(key: "FocusFilter.Unavailable.Title", hash: 0x8af250d16076ab39) }
    }

    enum gift {
        static var moveToWalletSuccess: String { Localization.translate(key: "Gift.MoveToWallet.Success", hash: 0x545c4d33286217bd) }
        static var moveToWalletText: String { Localization.translate(key: "Gift.MoveToWallet.Text", hash: 0x288396a807332ecd) }
        static var moveToWalletTitle: String { Localization.translate(key: "Gift.MoveToWallet.Title", hash: 0x9ed689a1f5381d39) }
        static var transferMoveToWallet: String { Localization.translate(key: "Gift.Transfer.MoveToWallet", hash: 0x4fc16cbbc706b14f) }
        static var transferSendViaBlockchain: String { Localization.translate(key: "Gift.Transfer.SendViaBlockchain", hash: 0x27d2675563e5366d) }
        static var withdrawComeBackLater: String { Localization.translate(key: "Gift.Withdraw.ComeBackLater", hash: 0xa1784593a4b34b0b) }
        static var withdrawProceed: String { Localization.translate(key: "Gift.Withdraw.Proceed", hash: 0xc5330c600333ce45) }
        static var withdrawSecurityCheck: String { Localization.translate(key: "Gift.Withdraw.SecurityCheck", hash: 0x5775f797a6ee3c86) }
        static var withdrawSecurityRequirements: String { Localization.translate(key: "Gift.Withdraw.SecurityRequirements", hash: 0x89192176b2562e71) }
        static var withdrawSetupTwoStepAuth: String { Localization.translate(key: "Gift.Withdraw.SetupTwoStepAuth", hash: 0x9b8d7547c0ea11b5) }
        static func withdrawText(_ p1: String) -> String { Localization.translate(key: "Gift.Withdraw.Text", hash: 0xf709ff7f356cb7df, [p1]) }
        static var withdrawTitle: String { Localization.translate(key: "Gift.Withdraw.Title", hash: 0xe77791cb2bcb966e) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum inAppLinks {
        static var invalidWalletLink: String { Localization.translate(key: "InAppLinks.InvalidWalletLink", hash: 0xa8f6bd2541cc8086) }
        static var walletUnavailable: String { Localization.translate(key: "InAppLinks.WalletUnavailable", hash: 0xea25d883560e98d5) }
    }

    enum localAgent {
        static var hooksInstallAssistantSettings: String { Localization.translate(key: "LocalAgent.HooksInstall.AssistantSettings", hash: 0x2a4c4cc4a03bd961) }
        static var hooksInstallChat: String { Localization.translate(key: "LocalAgent.HooksInstall.Chat", hash: 0x587c3b0989360744) }
        static var hooksInstallClearHistory: String { Localization.translate(key: "LocalAgent.HooksInstall.ClearHistory", hash: 0x8b96300ef2019fc9) }
        static var hooksInstallContact: String { Localization.translate(key: "LocalAgent.HooksInstall.Contact", hash: 0x8f4a3e4e92f217f8) }
        static var hooksInstallDetachPage: String { Localization.translate(key: "LocalAgent.HooksInstall.DetachPage", hash: 0x86ebfb1712e99be2) }
        static var hooksInstallDetachWindow: String { Localization.translate(key: "LocalAgent.HooksInstall.DetachWindow", hash: 0xd0371ffb9754133b) }
        static func hooksInstallDetached(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.Detached", hash: 0x9164e8e4ed15f047, [p1]) }
        static var hooksInstallGroupCall: String { Localization.translate(key: "LocalAgent.HooksInstall.GroupCall", hash: 0x8c438dca747ff169) }
        static var hooksInstallGroupCallFallback: String { Localization.translate(key: "LocalAgent.HooksInstall.GroupCallFallback", hash: 0x53a8208df32b4843) }
        static var hooksInstallInstantView: String { Localization.translate(key: "LocalAgent.HooksInstall.InstantView", hash: 0xe3bf232e9841fe88) }
        static var hooksInstallLocationAwaitingPermission: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationAwaitingPermission", hash: 0x980d35c7eb324427) }
        static var hooksInstallLocationDenied: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationDenied", hash: 0xa25305941070f211) }
        static var hooksInstallLocationDisabled: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationDisabled", hash: 0x0ae57fb709b70a21) }
        static var hooksInstallLocationNeedsWifi: String { Localization.translate(key: "LocalAgent.HooksInstall.LocationNeedsWifi", hash: 0xed3678514afa632d) }
        static var hooksInstallMiniApp: String { Localization.translate(key: "LocalAgent.HooksInstall.MiniApp", hash: 0x1109879d015b21c2) }
        static func hooksInstallMiniAppBot(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.MiniAppBot", hash: 0xd72725351b11d88c, [p1]) }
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

    enum lockdown {
        static var blockedAssistantAction: String { Localization.translate(key: "Lockdown.Blocked.AssistantAction", hash: 0xed8b80b4bdf446d3) }
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedMiniApps: String { Localization.translate(key: "Lockdown.Blocked.MiniApps", hash: 0x35998c6cea3db81f) }
        static var confirmOpenGame: String { Localization.translate(key: "Lockdown.Confirm.OpenGame", hash: 0x6ded83f4c12581d6) }
        static var confirmOpenGameTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenGameTitle", hash: 0xaf490c2d06d6176a) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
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

    enum loomDeveloper {
        static var consentBlockedDetail: String { Localization.translate(key: "LoomDeveloper.Consent.BlockedDetail", hash: 0x10ac77ab3e281b84) }
        static var consentBlockedTitle: String { Localization.translate(key: "LoomDeveloper.Consent.BlockedTitle", hash: 0x0cdd648f668a692a) }
        static func consentOriginDemo(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.Consent.OriginDemo", hash: 0x6dbe8a0c8dbf5761, [p1]) }
        static var consentOriginScreen: String { Localization.translate(key: "LoomDeveloper.Consent.OriginScreen", hash: 0xb75bada093ccfc8e) }
        static var consentOriginTyped: String { Localization.translate(key: "LoomDeveloper.Consent.OriginTyped", hash: 0xb92fa7a1495f9751) }
        static func editedCopyPublisherChanges(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyPublisherChanges", hash: 0xbbd767f39a337ed6, [p1, p2]) }
        static func editedCopyYourEdits(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyYourEdits", hash: 0xf4324f9d5ba50026, [p1]) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var send: String { Localization.translate(key: "Modal.Send", hash: 0xdd61767489acc34f) }
    }

    enum monetization {
        static var withdrawEnterPasswordText: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Text", hash: 0x04eb5ae53eeca11c) }
        static var withdrawEnterPasswordTitle: String { Localization.translate(key: "Monetization.Withdraw.EnterPassword.Title", hash: 0xc50164f619dee3cc) }
        static var withdrawErrorText: String { Localization.translate(key: "Monetization.Withdraw.Error.Text", hash: 0x9d41ebd7395a37d9) }
    }

    enum notification {
        static var lockedPreview: String { Localization.translate(key: "Notification.LockedPreview", hash: 0xc26ee4289cb97b3b) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum peerInfo {
        static var blockUser: String { Localization.translate(key: "PeerInfo.BlockUser", hash: 0x14bed85752394735) }
        static var report: String { Localization.translate(key: "PeerInfo.Report", hash: 0x20d26e8d29a66f67) }
    }

    enum plugins {
        static func chatListMenuMore(_ p1: String) -> String { Localization.translate(key: "Plugins.ChatListMenuMore", hash: 0xc7e8e1fb8a6539a0, [p1]) }
        static func editFailed(_ p1: String) -> String { Localization.translate(key: "Plugins.EditFailed", hash: 0x0c3290e469c235c6, [p1]) }
        static var showInSettings: String { Localization.translate(key: "Plugins.ShowInSettings", hash: 0xc5e95c52f6392f63) }
        static func studioInstallFailed(_ p1: String) -> String { Localization.translate(key: "Plugins.StudioInstallFailed", hash: 0x603840a599e2b18d, [p1]) }
        static func studioInstalled(_ p1: String) -> String { Localization.translate(key: "Plugins.StudioInstalled", hash: 0xc9c7832165915356, [p1]) }
        static var studioInstalledFromChat: String { Localization.translate(key: "Plugins.StudioInstalledFromChat", hash: 0xf00aae38ccab0079) }
        static var studioOrigin: String { Localization.translate(key: "Plugins.StudioOrigin", hash: 0x94e09d3f3420fc2d) }
        static var studioUnavailable: String { Localization.translate(key: "Plugins.StudioUnavailable", hash: 0x284bd499caa60e0b) }
        static var updateTelegramButton: String { Localization.translate(key: "Plugins.UpdateTelegramButton", hash: 0xe764db0c87d1bebb) }
    }

    enum selectPeers {
        static var titleSelectChat: String { Localization.translate(key: "SelectPeers.Title.SelectChat", hash: 0xb2e7d657397e4a08) }
    }

    enum storiesHooksInstall {
        static var reactionLoadFailed: String { Localization.translate(key: "StoriesHooksInstall.ReactionLoadFailed", hash: 0xb58db697eed95951) }
    }

    enum twoStepAuth {
        static var floodError: String { Localization.translate(key: "TwoStepAuth.FloodError", hash: 0x93235f5b577ac241) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum wallet {
        static var biometricsEnableReason: String { Localization.translate(key: "Wallet.Biometrics.EnableReason", hash: 0xff5497a22c85a760) }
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
    }
}
