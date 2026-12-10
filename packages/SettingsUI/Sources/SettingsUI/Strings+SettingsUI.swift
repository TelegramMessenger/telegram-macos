import Foundation
import Localization

enum L {
    enum about {
        static var description: String { Localization.translate(key: "About.Description", hash: 0x5c49ba476c7fa425) }
    }

    enum account {
        static var confirmAskQuestion: String { Localization.translate(key: "Account.Confirm.AskQuestion", hash: 0x277c9847577444de) }
        static var confirmGoToFaq: String { Localization.translate(key: "Account.Confirm.GoToFaq", hash: 0x19ba4e2cd0686e4f) }
        static var confirmLogout: String { Localization.translate(key: "Account.Confirm.Logout", hash: 0x0178ce463b811c36) }
        static var confirmLogoutText: String { Localization.translate(key: "Account.Confirm.LogoutText", hash: 0x041c22cb9430bef4) }
        static var openInWindow: String { Localization.translate(key: "Account.OpenInWindow", hash: 0x9f65ee27cc8b10dd) }
        static var viewControllerGramEarnings: String { Localization.translate(key: "Account.ViewController.GramEarnings", hash: 0xa1c467ffdffdca62) }
        static var viewControllerMoney: String { Localization.translate(key: "Account.ViewController.Money", hash: 0x5679eda4b63dae96) }
        static var viewControllerOn: String { Localization.translate(key: "Account.ViewController.On", hash: 0x35e48b5ab1bb2f85) }
        static var viewControllerWalletUnavailable: String { Localization.translate(key: "Account.ViewController.WalletUnavailable", hash: 0x45c123103df6c110) }
    }

    enum accountSettings {
        static var addAccount: String { Localization.translate(key: "AccountSettings.AddAccount", hash: 0xce6c9f7330ac290f) }
        static var askQuestion: String { Localization.translate(key: "AccountSettings.AskQuestion", hash: 0x511963c261c8850e) }
        static var bio: String { Localization.translate(key: "AccountSettings.Bio", hash: 0x8a999a48f210469e) }
        static var changeStatus: String { Localization.translate(key: "AccountSettings.ChangeStatus", hash: 0xc583bd1122727ebd) }
        static var dataAndStorage: String { Localization.translate(key: "AccountSettings.DataAndStorage", hash: 0x80f6c53a62e9b4ff) }
        static var deleteAccount: String { Localization.translate(key: "AccountSettings.DeleteAccount", hash: 0x87e583e06a3eb2b9) }
        static var faq: String { Localization.translate(key: "AccountSettings.FAQ", hash: 0x842f2da1bb219ff9) }
        static var filters: String { Localization.translate(key: "AccountSettings.Filters", hash: 0x0c7b0eaa8f51ae68) }
        static var general: String { Localization.translate(key: "AccountSettings.General", hash: 0x9c8b7d95c25eef61) }
        static var giftMarket: String { Localization.translate(key: "AccountSettings.GiftMarket", hash: 0xd4f3fb728f1fef28) }
        static var language: String { Localization.translate(key: "AccountSettings.Language", hash: 0x283b91d50cb82d41) }
        static var myProfile: String { Localization.translate(key: "AccountSettings.MyProfile", hash: 0x92e690dd1353bd12) }
        static var notifications: String { Localization.translate(key: "AccountSettings.Notifications", hash: 0x388f54101daec2f2) }
        static var passport: String { Localization.translate(key: "AccountSettings.Passport", hash: 0x6652c8528cf2f4ab) }
        static var premium: String { Localization.translate(key: "AccountSettings.Premium", hash: 0x3283fe697c9cec41) }
        static var privacyAndSecurity: String { Localization.translate(key: "AccountSettings.PrivacyAndSecurity", hash: 0x880a4bc066b7408e) }
        static var protectAccountInfo: String { Localization.translate(key: "AccountSettings.ProtectAccount.Info", hash: 0x81fd366d28091efa) }
        static var protectAccountSet: String { Localization.translate(key: "AccountSettings.ProtectAccount.Set", hash: 0x758b9cdd8ab8da22) }
        static var protectAccountTitle: String { Localization.translate(key: "AccountSettings.ProtectAccount.Title", hash: 0xe65e47793c796239) }
        static var proxy: String { Localization.translate(key: "AccountSettings.Proxy", hash: 0x7b21ea9c86954b97) }
        static var proxyConnected: String { Localization.translate(key: "AccountSettings.Proxy.Connected", hash: 0x3111cedd2bb6617f) }
        static var proxyConnecting: String { Localization.translate(key: "AccountSettings.Proxy.Connecting", hash: 0x4877903c7b9c3d63) }
        static var proxyDisabled: String { Localization.translate(key: "AccountSettings.Proxy.Disabled", hash: 0x5739cb9740d9bf3e) }
        static var sendGift: String { Localization.translate(key: "AccountSettings.SendGift", hash: 0xe8cc1d94ad2e92ec) }
        static var setProfileColor: String { Localization.translate(key: "AccountSettings.SetProfileColor", hash: 0xb6aa6c9fc1b0594c) }
        static var stars: String { Localization.translate(key: "AccountSettings.Stars", hash: 0x4064a58f62c9d4d4) }
        static var stickers: String { Localization.translate(key: "AccountSettings.Stickers", hash: 0x23131c9d795e05ee) }
        static var stickersAndEmoji: String { Localization.translate(key: "AccountSettings.StickersAndEmoji", hash: 0x36ded610ddfd81cd) }
        static var telegramBusiness: String { Localization.translate(key: "AccountSettings.TelegramBusiness", hash: 0x233e8573150f0d06) }
        static var theme: String { Localization.translate(key: "AccountSettings.Theme", hash: 0x46d5e87ae1f9257d) }
        static var updateStatus: String { Localization.translate(key: "AccountSettings.UpdateStatus", hash: 0xe9288109d6e5f5b3) }
    }

    enum accountViewController {
        static var descFailed: String { Localization.translate(key: "AccountViewController.Desc.Failed", hash: 0xb5a924b6825ef3c2) }
        static var dictator: String { Localization.translate(key: "AccountViewController.Dictator", hash: 0xcb886543c1d251cf) }
        static var title: String { Localization.translate(key: "AccountViewController.Title", hash: 0x001c1f3ea40b537a) }
        static var update: String { Localization.translate(key: "AccountViewController.Update", hash: 0x389f3337dc6a48db) }
    }

    enum aiAssistant {
        static var serviceChooseModel: String { Localization.translate(key: "AIAssistant.Service.ChooseModel", hash: 0x45b3eb989ab8cf8c) }
        static var serviceConnecting: String { Localization.translate(key: "AIAssistant.Service.Connecting", hash: 0x4be04404e0fcdad2) }
        static var serviceNotConnected: String { Localization.translate(key: "AIAssistant.Service.NotConnected", hash: 0x689dcb8d22ad657b) }
        static var serviceOff: String { Localization.translate(key: "AIAssistant.Service.Off", hash: 0xad4d202e16b4e43e) }
        static var serviceOffline: String { Localization.translate(key: "AIAssistant.Service.Offline", hash: 0xcc25a7cb185e015f) }
        static var serviceOnline: String { Localization.translate(key: "AIAssistant.Service.Online", hash: 0x0df952995d6cb9fe) }
        static var serviceSignInAgain: String { Localization.translate(key: "AIAssistant.Service.SignInAgain", hash: 0x89ec8e16f75d86d7) }
    }

    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
        static var yes: String { Localization.translate(key: "Alert.Yes", hash: 0xba3abfa11edadfbc) }
    }

    enum appUpdate {
        static var checkForUpdates: String { Localization.translate(key: "AppUpdate.CheckForUpdates", hash: 0x7a94b092b58d792a) }
        static var downloadUpdate: String { Localization.translate(key: "AppUpdate.DownloadUpdate", hash: 0xcfb6001977cf9aab) }
        static var downloading: String { Localization.translate(key: "AppUpdate.Downloading", hash: 0xd799f380db6a65f3) }
        static var newestAvailable: String { Localization.translate(key: "AppUpdate.NewestAvailable", hash: 0xef64b548d245ea86) }
        static var retrievingInfo: String { Localization.translate(key: "AppUpdate.RetrievingInfo", hash: 0xfdf592317efec9b8) }
        static var title: String { Localization.translate(key: "AppUpdate.Title", hash: 0x438b697b395506e0) }
        static var unarchiving: String { Localization.translate(key: "AppUpdate.Unarchiving", hash: 0xc39425fee226a239) }
        static var uptodate: String { Localization.translate(key: "AppUpdate.Uptodate", hash: 0xc0c115bafd9d3229) }
    }

    enum appearance {
        static var confirmRemoveOK: String { Localization.translate(key: "Appearance.Confirm.RemoveOK", hash: 0x5aea9878ed6790c6) }
        static var confirmRemoveText: String { Localization.translate(key: "Appearance.Confirm.RemoveText", hash: 0x9332b0aba750169d) }
        static var confirmRemoveTitle: String { Localization.translate(key: "Appearance.Confirm.RemoveTitle", hash: 0x17d25a035d418523) }
        static var exportTheme: String { Localization.translate(key: "Appearance.ExportTheme", hash: 0x3f009681606be00f) }
        static var newTheme: String { Localization.translate(key: "Appearance.NewTheme", hash: 0x290275d609ef8672) }
        static var reset: String { Localization.translate(key: "Appearance.Reset", hash: 0x1f816b264a87e246) }
        static var settingsAutoNight: String { Localization.translate(key: "Appearance.Settings.AutoNight", hash: 0xd79242d9ba10cd68) }
        static var settingsAutoNightHeader: String { Localization.translate(key: "Appearance.Settings.AutoNightHeader", hash: 0xf06eb7864e6889d7) }
        static var settingsBubblesMode: String { Localization.translate(key: "Appearance.Settings.BubblesMode", hash: 0xe4873efdabe58ac1) }
        static var settingsDarkMode: String { Localization.translate(key: "Appearance.Settings.DarkMode", hash: 0xc78fba769f78eea2) }
        static var settingsFont: String { Localization.translate(key: "Appearance.Settings.Font", hash: 0xb04d4fc086c2f5f5) }
        static var settingsFontMonospaced: String { Localization.translate(key: "Appearance.Settings.Font.Monospaced", hash: 0x86141f5e2b552845) }
        static var settingsFontRounded: String { Localization.translate(key: "Appearance.Settings.Font.Rounded", hash: 0x338b1d185c146b77) }
        static var settingsFontSerif: String { Localization.translate(key: "Appearance.Settings.Font.Serif", hash: 0x741a779d11a15f89) }
        static var settingsFontSystem: String { Localization.translate(key: "Appearance.Settings.Font.System", hash: 0x5e6cc509f0221ce6) }
        static var settingsMonochrome: String { Localization.translate(key: "Appearance.Settings.Monochrome", hash: 0x71eb80a1772504d2) }
        static var settingsMonochromeInfo: String { Localization.translate(key: "Appearance.Settings.MonochromeInfo", hash: 0xbe422a66b8ad9726) }
        static var themeAccent: String { Localization.translate(key: "Appearance.Theme.Accent", hash: 0x1b0ee914ca74e7fd) }
        static var themeAccentMessages: String { Localization.translate(key: "Appearance.Theme.Accent.Messages", hash: 0x360e6c8f8410ae09) }
        static var themeEdit: String { Localization.translate(key: "Appearance.Theme.Edit", hash: 0x2c70d47b011f20f3) }
        static var themeRemove: String { Localization.translate(key: "Appearance.Theme.Remove", hash: 0xfca4565301d9347a) }
        static var themeShare: String { Localization.translate(key: "Appearance.Theme.Share", hash: 0xd820d06851b18607) }
        static var yourNameColor: String { Localization.translate(key: "Appearance.YourNameColor", hash: 0xce9800f222f5e8d2) }
    }

    enum appearanceSettings {
        static var chatPreview1: String { Localization.translate(key: "AppearanceSettings.ChatPreview.1", hash: 0x056f943c3008f5c3) }
        static var chatPreview2: String { Localization.translate(key: "AppearanceSettings.ChatPreview.2", hash: 0x42253621af3e6b04) }
        static var chatPreview3: String { Localization.translate(key: "AppearanceSettings.ChatPreview.3", hash: 0x4232e52c6b3f8140) }
        static var chatPreviewFirstText: String { Localization.translate(key: "AppearanceSettings.ChatPreview.FirstText", hash: 0xf0f859030cd798cf) }
        static var chatPreviewHeader: String { Localization.translate(key: "AppearanceSettings.ChatPreview.Header", hash: 0xc2e43f65f6d58180) }
        static var chatPreviewSecondText: String { Localization.translate(key: "AppearanceSettings.ChatPreview.SecondText", hash: 0x417a52933d8ca01b) }
        static var chatPreviewUserName1: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName1", hash: 0x0d4c67feaaaf3688) }
        static var chatPreviewUserName2: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName2", hash: 0x1e7416f5e94959fc) }
        static var chatPreviewZeroText: String { Localization.translate(key: "AppearanceSettings.ChatPreview.ZeroText", hash: 0x5183b6ac0999cfba) }
        static var chatViewBubbles: String { Localization.translate(key: "AppearanceSettings.ChatView.Bubbles", hash: 0x2e4e3094c0130da7) }
        static var chatViewHeader: String { Localization.translate(key: "AppearanceSettings.ChatView.Header", hash: 0x4e5b3f69fef1c1e5) }
        static var colorThemeHeader: String { Localization.translate(key: "AppearanceSettings.ColorTheme.Header", hash: 0xa8bf39c8faaa208c) }
        static var dockIcon: String { Localization.translate(key: "AppearanceSettings.DockIcon", hash: 0xd213ed5159b7b7e5) }
        static var textSizeHeader: String { Localization.translate(key: "AppearanceSettings.TextSize.Header", hash: 0xa1fe721675570b1e) }
    }

    enum applyLanguage {
        static var applyLanguageAction: String { Localization.translate(key: "ApplyLanguage.ApplyLanguageAction", hash: 0x08ab0841dde3e8ab) }
        static func changeLanguageOfficialText(_ p1: String) -> String { Localization.translate(key: "ApplyLanguage.ChangeLanguageOfficialText", hash: 0xe9ddbcb655624f93, [p1]) }
        static var changeLanguageTitle: String { Localization.translate(key: "ApplyLanguage.ChangeLanguageTitle", hash: 0x523fc8ee8cbec24f) }
        static func changeLanguageUnofficialText1(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ApplyLanguage.ChangeLanguageUnofficialText1", hash: 0x430a1a0ff79d6cc6, [p1, p2]) }
    }

    enum archive {
        static var foldersDesc: String { Localization.translate(key: "Archive.Folders.Desc", hash: 0x71710356249c7a82) }
        static var foldersText: String { Localization.translate(key: "Archive.Folders.Text", hash: 0x47997d0bceb52b21) }
        static var foldersTitle: String { Localization.translate(key: "Archive.Folders.Title", hash: 0x83eda6d621b2c76c) }
        static var newChatsDesc: String { Localization.translate(key: "Archive.NewChats.Desc", hash: 0x9ee692b1bf4578d3) }
        static var newChatsPremium: String { Localization.translate(key: "Archive.NewChats.Premium", hash: 0x99aa16110f43912d) }
        static var newChatsText: String { Localization.translate(key: "Archive.NewChats.Text", hash: 0xdc029fde68af6868) }
        static var newChatsTitle: String { Localization.translate(key: "Archive.NewChats.Title", hash: 0x4bddc986548a09f7) }
        static var title: String { Localization.translate(key: "Archive.Title", hash: 0xc252eb3d4168d5f0) }
        static var unmutedChatsDesc: String { Localization.translate(key: "Archive.UnmutedChats.Desc", hash: 0x2357084b5590529e) }
        static var unmutedChatsText: String { Localization.translate(key: "Archive.UnmutedChats.Text", hash: 0x8e2262d1aba9c11f) }
        static var unmutedChatsTitle: String { Localization.translate(key: "Archive.UnmutedChats.Title", hash: 0x369093f3a0e0e6b3) }
    }

    enum autoNight {
        static var settingsDisabled: String { Localization.translate(key: "AutoNight.Settings.Disabled", hash: 0x745ee873b24bce8a) }
        static var settingsFrom: String { Localization.translate(key: "AutoNight.Settings.From", hash: 0x4308647ea1be2e17) }
        static var settingsPreferredTheme: String { Localization.translate(key: "AutoNight.Settings.PreferredTheme", hash: 0x1eb984e82992fa6e) }
        static var settingsScheduled: String { Localization.translate(key: "AutoNight.Settings.Scheduled", hash: 0x30b8a39714b6261d) }
        static func settingsSunriseDesc(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AutoNight.Settings.Sunrise.Desc", hash: 0x7843d2454905fc36, [p1, p2]) }
        static var settingsSunriseDescNA: String { Localization.translate(key: "AutoNight.Settings.Sunrise.Desc.NA", hash: 0x40aad338db627179) }
        static var settingsSunsetAndSunrise: String { Localization.translate(key: "AutoNight.Settings.SunsetAndSunrise", hash: 0x73bc1692d92a5393) }
        static var settingsSystemBased: String { Localization.translate(key: "AutoNight.Settings.SystemBased", hash: 0x9b8a149a7b9727b6) }
        static var settingsSystemBasedDesc: String { Localization.translate(key: "AutoNight.Settings.SystemBasedDesc", hash: 0x53a33ce24e2cbec9) }
        static var settingsTitle: String { Localization.translate(key: "AutoNight.Settings.Title", hash: 0xe6dd0e7e83c186d4) }
        static var settingsTo: String { Localization.translate(key: "AutoNight.Settings.To", hash: 0xb0158cd6372a0ead) }
        static var settingsUpdateLocation: String { Localization.translate(key: "AutoNight.Settings.UpdateLocation", hash: 0x44882645945a1651) }
        static var settingsUpdateLocationError: String { Localization.translate(key: "AutoNight.Settings.UpdateLocation.Error", hash: 0xeb1443482bb3252e) }
    }

    enum autoremoveMessages {
        static var desc: String { Localization.translate(key: "AutoremoveMessages.Desc", hash: 0xa582910f0753d7c1) }
        static var header: String { Localization.translate(key: "AutoremoveMessages.Header", hash: 0x539687cb56f49d1b) }
        static var never: String { Localization.translate(key: "AutoremoveMessages.Never", hash: 0x95f1b4265e24ed96) }
        static var title: String { Localization.translate(key: "AutoremoveMessages.Title", hash: 0x82c3c847874ba31e) }
    }

    enum badge {
        static var new: String { Localization.translate(key: "Badge.New", hash: 0x9b3ca6d2ee66fb58) }
    }

    enum bio {
        static var description: String { Localization.translate(key: "Bio.Description", hash: 0xbdbdf270df199733) }
        static var header: String { Localization.translate(key: "Bio.Header", hash: 0xfadc128179984712) }
        static var placeholder: String { Localization.translate(key: "Bio.Placeholder", hash: 0xb0d19a830fd5ab39) }
    }

    enum birthday {
        static var alertAdded: String { Localization.translate(key: "Birthday.Alert.Added", hash: 0x9b8e4dbd90ddf841) }
    }

    enum blockedPeers {
        static var emptyDescrpition: String { Localization.translate(key: "BlockedPeers.EmptyDescrpition", hash: 0x7a0759a4c764b706) }
    }

    enum business {
        static var hoursTitle: String { Localization.translate(key: "Business.Hours.Title", hash: 0x6b19c91fefbd179c) }
        static var locationTitle: String { Localization.translate(key: "Business.Location.Title", hash: 0xa801db922ba4a80c) }
    }

    enum cancelResetAccount {
        static func success(_ p1: String) -> String { Localization.translate(key: "CancelResetAccount.Success", hash: 0xf3cbdf826e673746, [p1]) }
        static func textSMS(_ p1: String) -> String { Localization.translate(key: "CancelResetAccount.TextSMS", hash: 0xeebb28f081ffabbb, [p1]) }
        static var title: String { Localization.translate(key: "CancelResetAccount.Title", hash: 0xa9e839306f732b95) }
    }

    enum chat {
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
        static var contextClearHistory: String { Localization.translate(key: "Chat.Context.ClearHistory", hash: 0xf1f0f1ac3ce3a0fa) }
        static var inputUnblock: String { Localization.translate(key: "Chat.Input.Unblock", hash: 0xe735d306fb7117e2) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
        static var contextMute: String { Localization.translate(key: "ChatList.Context.Mute", hash: 0xbbe7c0116b638bd0) }
        static var contextUnmute: String { Localization.translate(key: "ChatList.Context.Unmute", hash: 0x532aefe523b7a080) }
        static var mute1Hour: String { Localization.translate(key: "ChatList.Mute.1Hour", hash: 0x556a830e14bf4377) }
        static var mute3Days: String { Localization.translate(key: "ChatList.Mute.3Days", hash: 0x95a8812a9f43d8a8) }
        static var mute8Hours: String { Localization.translate(key: "ChatList.Mute.8Hours", hash: 0x3d3653742a51ccfa) }
        static var muteForever: String { Localization.translate(key: "ChatList.Mute.Forever", hash: 0x45816c4e8af4292a) }
        static var muteUntil: String { Localization.translate(key: "ChatList.Mute.Until", hash: 0x3a899cf95dcb97fc) }
        static var muteUntilOK: String { Localization.translate(key: "ChatList.Mute.Until.OK", hash: 0xbe854da8e8492a59) }
        static var muteUntilTitle: String { Localization.translate(key: "ChatList.Mute.Until.Title", hash: 0x2c88767f2bf8974d) }
    }

    enum common {
        static var restart: String { Localization.translate(key: "Common.Restart", hash: 0x096cc69c84d4c8f1) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
        static var remove: String { Localization.translate(key: "Context.Remove", hash: 0xe402cd838d4d7b96) }
    }

    enum darkMode {
        static var confirmNightModeHeader: String { Localization.translate(key: "DarkMode.Confirm.NightMode.Header", hash: 0x6cd26cbd93c29daa) }
        static var confirmNightModeOK: String { Localization.translate(key: "DarkMode.Confirm.NightMode.OK", hash: 0x7bb5cf66650383b1) }
        static var confirmNightModeText: String { Localization.translate(key: "DarkMode.Confirm.NightMode.Text", hash: 0xaa3c0576858397e6) }
    }

    enum dataAndStorage {
        static var automaticDownloadReset: String { Localization.translate(key: "DataAndStorage.AutomaticDownload.Reset", hash: 0x9ab2e34bb99cd92f) }
        static var autoplayGIFs: String { Localization.translate(key: "DataAndStorage.Autoplay.GIFs", hash: 0x9fdad6d499a2828a) }
        static var autoplayHeader: String { Localization.translate(key: "DataAndStorage.Autoplay.Header", hash: 0x55ceffd5ed8039cf) }
        static var autoplayVideos: String { Localization.translate(key: "DataAndStorage.Autoplay.Videos", hash: 0xb4e6a0dde0398065) }
        static var networkUsage: String { Localization.translate(key: "DataAndStorage.NetworkUsage", hash: 0x4e5dce4026458971) }
        static var storageUsage: String { Localization.translate(key: "DataAndStorage.StorageUsage", hash: 0x396ef35c77abfc9e) }
    }

    enum developer {
        static var settingsAccessibilityAudit: String { Localization.translate(key: "Developer.Settings.AccessibilityAudit", hash: 0xb1cdf8276fe05446) }
        static var settingsAccessibilityTree: String { Localization.translate(key: "Developer.Settings.AccessibilityTree", hash: 0x90bd87a16781c25c) }
        static var settingsAccounts: String { Localization.translate(key: "Developer.Settings.Accounts", hash: 0xd21bb46c3f05d954) }
        static var settingsAddAccount: String { Localization.translate(key: "Developer.Settings.AddAccount", hash: 0xb943ced4a556caea) }
        static var settingsAnimateInputEmoji: String { Localization.translate(key: "Developer.Settings.AnimateInputEmoji", hash: 0x10d1ad793739873c) }
        static var settingsAnimations: String { Localization.translate(key: "Developer.Settings.Animations", hash: 0x4f86b5eaa6f548de) }
        static var settingsClearDatabase: String { Localization.translate(key: "Developer.Settings.ClearDatabase", hash: 0xda1f4d6b9936afc3) }
        static var settingsClearDatabaseAndCache: String { Localization.translate(key: "Developer.Settings.ClearDatabaseAndCache", hash: 0x73312955bfe53858) }
        static var settingsCompactMemory: String { Localization.translate(key: "Developer.Settings.CompactMemory", hash: 0x0fd0c2eaeba380ca) }
        static var settingsCrash: String { Localization.translate(key: "Developer.Settings.Crash", hash: 0x3729b6870e77f41b) }
        static var settingsDebugWebApp: String { Localization.translate(key: "Developer.Settings.DebugWebApp", hash: 0xb30b3abd966f0f28) }
        static var settingsDebugging: String { Localization.translate(key: "Developer.Settings.Debugging", hash: 0xb06609e211f54408) }
        static var settingsDevInspector: String { Localization.translate(key: "Developer.Settings.DevInspector", hash: 0x8194cada5a7950fc) }
        static var settingsDevInspectorEnable: String { Localization.translate(key: "Developer.Settings.DevInspectorEnable", hash: 0x33a9feebc42b533e) }
        static var settingsDevInspectorInfo: String { Localization.translate(key: "Developer.Settings.DevInspectorInfo", hash: 0x3eb267003d98dcc3) }
        static var settingsDevInspectorInput: String { Localization.translate(key: "Developer.Settings.DevInspectorInput", hash: 0x7960f3f1dc3858ce) }
        static var settingsEnableLogs: String { Localization.translate(key: "Developer.Settings.EnableLogs", hash: 0x9f1f03a93226836e) }
        static func settingsEngineActive(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Developer.Settings.EngineActive", hash: 0xdd4067371153da98, [p1, p2]) }
        static var settingsEngineMtProtoKit: String { Localization.translate(key: "Developer.Settings.EngineMtProtoKit", hash: 0x64f5de286574707e) }
        static var settingsEngineRust: String { Localization.translate(key: "Developer.Settings.EngineRust", hash: 0x676cf09f8383586b) }
        static var settingsEngineRustRestart: String { Localization.translate(key: "Developer.Settings.EngineRustRestart", hash: 0x125f46f310ac07c2) }
        static var settingsExperimentalDownloads: String { Localization.translate(key: "Developer.Settings.ExperimentalDownloads", hash: 0xb74a37a3bbfad99c) }
        static var settingsExperimentalNetwork: String { Localization.translate(key: "Developer.Settings.ExperimentalNetwork", hash: 0xb98bcbd38256abc9) }
        static var settingsInterface: String { Localization.translate(key: "Developer.Settings.Interface", hash: 0x749c943e4d391ee6) }
        static var settingsLogs: String { Localization.translate(key: "Developer.Settings.Logs", hash: 0xb8f837b4b67a0abe) }
        static var settingsLoom: String { Localization.translate(key: "Developer.Settings.Loom", hash: 0xea0de314898a608c) }
        static var settingsLoomDeveloper: String { Localization.translate(key: "Developer.Settings.LoomDeveloper", hash: 0xcecba536c4c68b3d) }
        static var settingsLoomResetOverrides: String { Localization.translate(key: "Developer.Settings.LoomResetOverrides", hash: 0xed456a3ce0dd7383) }
        static var settingsLoomResetOverridesButton: String { Localization.translate(key: "Developer.Settings.LoomResetOverridesButton", hash: 0x272c453f191f3a58) }
        static var settingsLoomResetOverridesConfirm: String { Localization.translate(key: "Developer.Settings.LoomResetOverridesConfirm", hash: 0x7a712547f2f49da7) }
        static var settingsLoomUpdates: String { Localization.translate(key: "Developer.Settings.LoomUpdates", hash: 0xd588776c19d31c26) }
        static var settingsMemoryReport: String { Localization.translate(key: "Developer.Settings.MemoryReport", hash: 0x90a99e53ffe9717a) }
        static var settingsNativeGraphicContext: String { Localization.translate(key: "Developer.Settings.NativeGraphicContext", hash: 0xc18f3857c71e3b1d) }
        static var settingsNetwork: String { Localization.translate(key: "Developer.Settings.Network", hash: 0x30069fe5f168c336) }
        static var settingsNetworkEngine: String { Localization.translate(key: "Developer.Settings.NetworkEngine", hash: 0x2bdb89aa0a0afc33) }
        static var settingsNewsSkipReadHistory: String { Localization.translate(key: "Developer.Settings.NewsSkipReadHistory", hash: 0xb2c0fc2aeaab9561) }
        static var settingsOpenLogs: String { Localization.translate(key: "Developer.Settings.OpenLogs", hash: 0x3d25c3573d7f12c0) }
        static var settingsResetApp: String { Localization.translate(key: "Developer.Settings.ResetApp", hash: 0xe84b961a4065eba4) }
        static var settingsSandboxCallAudio: String { Localization.translate(key: "Developer.Settings.SandboxCallAudio", hash: 0x113ee69f6919c82d) }
        static var settingsSandboxCallVideo: String { Localization.translate(key: "Developer.Settings.SandboxCallVideo", hash: 0x16d4aee3755f289f) }
        static var settingsShowPeerId: String { Localization.translate(key: "Developer.Settings.ShowPeerId", hash: 0xf54960ed14c2a915) }
        static var settingsTitle: String { Localization.translate(key: "Developer.Settings.Title", hash: 0x2c59091e506d2273) }
        static var viewControllerResetApp: String { Localization.translate(key: "Developer.ViewController.ResetApp", hash: 0xa50e6cb64540aabd) }
        static var viewControllerResetAppLoginNotPreserved: String { Localization.translate(key: "Developer.ViewController.ResetAppLoginNotPreserved", hash: 0x35db0d17fad4d31c) }
    }

    enum editAccount {
        static var addAccount: String { Localization.translate(key: "EditAccount.AddAccount", hash: 0xcbc082c4f0204719) }
        static var birthdayAdd: String { Localization.translate(key: "EditAccount.Birthday.Add", hash: 0x0fd6440b78e36575) }
        static var birthdayDate: String { Localization.translate(key: "EditAccount.Birthday.Date", hash: 0x55868e6d4914402c) }
        static var birthdayRemove: String { Localization.translate(key: "EditAccount.Birthday.Remove", hash: 0x291d46c393f18243) }
        static var changeNumber: String { Localization.translate(key: "EditAccount.ChangeNumber", hash: 0x921820afc37ce236) }
        static var logout: String { Localization.translate(key: "EditAccount.Logout", hash: 0x452598b2998a54ef) }
        static var nameDesc: String { Localization.translate(key: "EditAccount.NameDesc", hash: 0xf20fe8a8c85584f2) }
        static var personalChannel: String { Localization.translate(key: "EditAccount.PersonalChannel", hash: 0x103c48c3aaceac80) }
        static var personalChannelAdd: String { Localization.translate(key: "EditAccount.PersonalChannel.Add", hash: 0x1a80d59c1897c25a) }
        static var title: String { Localization.translate(key: "EditAccount.Title", hash: 0x5774a25514855ee9) }
        static var username: String { Localization.translate(key: "EditAccount.Username", hash: 0x95b1933fb205ea13) }
    }

    enum editAccountInfo {
        static var chatAutomation: String { Localization.translate(key: "EditAccountInfo.ChatAutomation", hash: 0x1d238be2f73ca138) }
    }

    enum editAvatar {
        static var customize: String { Localization.translate(key: "EditAvatar.Customize", hash: 0x0f481a1680d02ed1) }
        static var photoOrVideo: String { Localization.translate(key: "EditAvatar.PhotoOrVideo", hash: 0x1675055a9892bac0) }
    }

    enum editThame {
        static var nameAlreadyTaken: String { Localization.translate(key: "EditThame.Name.AlreadyTaken", hash: 0xfd5995a607171a11) }
    }

    enum editTheme {
        static var edit: String { Localization.translate(key: "EditTheme.Edit", hash: 0xe592d9f1b5befe1d) }
        static var namePlaceholder: String { Localization.translate(key: "EditTheme.NamePlaceholder", hash: 0x1293a83af619edd0) }
        static var selectFile: String { Localization.translate(key: "EditTheme.SelectFile", hash: 0xee11bd14c6d84905) }
        static var selectFileDesc: String { Localization.translate(key: "EditTheme.SelectFileDesc", hash: 0xde59aafc1f20ebe5) }
        static var selectUpdatedFile: String { Localization.translate(key: "EditTheme.SelectUpdatedFile", hash: 0x3f402a12989d52a0) }
        static var selectUpdatedFileDesc: String { Localization.translate(key: "EditTheme.SelectUpdatedFileDesc", hash: 0xae1c5eb530ab8308) }
        static var slugDesc: String { Localization.translate(key: "EditTheme.SlugDesc", hash: 0x47f79935ad085244) }
        static var slugErrorAlreadyExists: String { Localization.translate(key: "EditTheme.SlugError.AlreadyExists", hash: 0xa30c859c71aa434a) }
        static var slugErrorFormat: String { Localization.translate(key: "EditTheme.SlugError.Format", hash: 0x044ce3351dc2209e) }
        static var slugPlaceholder: String { Localization.translate(key: "EditTheme.SlugPlaceholder", hash: 0x89ed0057ddfa8111) }
        static var title: String { Localization.translate(key: "EditTheme.Title", hash: 0x87ae48d3661953e7) }
    }

    enum error {
        static var anError: String { Localization.translate(key: "Error.AnError", hash: 0x02baddfb944750ae) }
        static var usernameAlreadyTaken: String { Localization.translate(key: "Error.Username.AlreadyTaken", hash: 0x4bb9ed3f0deb1921) }
        static var usernameInvalid: String { Localization.translate(key: "Error.Username.Invalid", hash: 0x07c717ed69f718eb) }
    }

    enum generalSettings {
        static var advancedHeader: String { Localization.translate(key: "GeneralSettings.AdvancedHeader", hash: 0x166d8cdec96a6772) }
        static var bigEmoji: String { Localization.translate(key: "GeneralSettings.BigEmoji", hash: 0x537d4f9c37374ee8) }
        static var callSettingsHeader: String { Localization.translate(key: "GeneralSettings.CallSettings.Header", hash: 0x8cdd8660c6c132cb) }
        static var callSettingsText: String { Localization.translate(key: "GeneralSettings.CallSettings.Text", hash: 0x8668b9aa5c60962c) }
        static var chatBackground: String { Localization.translate(key: "GeneralSettings.ChatBackground", hash: 0xf7014d9fff4363d2) }
        static var copyRTF: String { Localization.translate(key: "GeneralSettings.CopyRTF", hash: 0xa5497b866701388b) }
        static var customization: String { Localization.translate(key: "GeneralSettings.Customization", hash: 0x5907129e5976cba3) }
        static var emoji: String { Localization.translate(key: "GeneralSettings.Emoji", hash: 0xd13cd79f7a98b077) }
        static var emojiPrediction: String { Localization.translate(key: "GeneralSettings.EmojiPrediction", hash: 0x01950b880fd59d92) }
        static var emojiReplacements: String { Localization.translate(key: "GeneralSettings.EmojiReplacements", hash: 0x6361ffcbb4cbfea0) }
        static var energySaving: String { Localization.translate(key: "GeneralSettings.EnergySaving", hash: 0x86f554221996f3bb) }
        static var forceTouchEdit: String { Localization.translate(key: "GeneralSettings.ForceTouch.Edit", hash: 0xf63e88af688a030c) }
        static var forceTouchForward: String { Localization.translate(key: "GeneralSettings.ForceTouch.Forward", hash: 0xf1c2d244f1252622) }
        static var forceTouchHeader: String { Localization.translate(key: "GeneralSettings.ForceTouchHeader", hash: 0x7b4390101637c832) }
        static var forceTouchReact: String { Localization.translate(key: "GeneralSettings.ForceTouch.React", hash: 0xda44358950c54ee7) }
        static var forceTouchReply: String { Localization.translate(key: "GeneralSettings.ForceTouch.Reply", hash: 0x70ee17a473ba6030) }
        static var inputSettings: String { Localization.translate(key: "GeneralSettings.InputSettings", hash: 0x995df200177f685c) }
        static var interfaceHeader: String { Localization.translate(key: "GeneralSettings.InterfaceHeader", hash: 0xc4d9c8ae1f2da7a1) }
        static var liteMode: String { Localization.translate(key: "GeneralSettings.LiteMode", hash: 0x813d985a800468e9) }
        static var loomDeveloperInfo: String { Localization.translate(key: "GeneralSettings.LoomDeveloper.Info", hash: 0xa543e8d9feba92f7) }
        static var previewChatsInfo: String { Localization.translate(key: "GeneralSettings.PreviewChats.Info", hash: 0x79beaeec58c405bc) }
        static var previewChatsText: String { Localization.translate(key: "GeneralSettings.PreviewChats.Text", hash: 0x98d321067dd92f7b) }
        static var sendByCmdEnter: String { Localization.translate(key: "GeneralSettings.SendByCmdEnter", hash: 0x7511f4c70975e9ea) }
        static var sendByEnter: String { Localization.translate(key: "GeneralSettings.SendByEnter", hash: 0x9b0e422e288b80bf) }
        static var sendLargePhotos: String { Localization.translate(key: "GeneralSettings.SendLargePhotos", hash: 0x4e06db9c1b32e2f0) }
        static var shortcuts: String { Localization.translate(key: "GeneralSettings.Shortcuts", hash: 0x0919a3190315f92c) }
        static var shortcutsHeader: String { Localization.translate(key: "GeneralSettings.ShortcutsHeader", hash: 0x6b00a74e69c2a661) }
        static var showCallsTab: String { Localization.translate(key: "GeneralSettings.ShowCallsTab", hash: 0x1bed0875cdb0837d) }
        static var showContactsTab: String { Localization.translate(key: "GeneralSettings.ShowContactsTab", hash: 0xbcd866e7415f04d6) }
        static var showProfileIdText: String { Localization.translate(key: "GeneralSettings.ShowProfileId.Text", hash: 0x7df58598b6d1e475) }
        static var spellingCheckGrammarSpelling: String { Localization.translate(key: "GeneralSettings.Spelling.CheckGrammarSpelling", hash: 0xc38f37218979957d) }
        static var spellingCheckSpellingAutomatically: String { Localization.translate(key: "GeneralSettings.Spelling.CheckSpellingAutomatically", hash: 0xbff98b8164562d9e) }
        static var spellingCheckWhileTyping: String { Localization.translate(key: "GeneralSettings.Spelling.CheckWhileTyping", hash: 0x37c87621dc985e57) }
        static var spellingTitle: String { Localization.translate(key: "GeneralSettings.Spelling.Title", hash: 0xe269f88a5f9624a8) }
        static var statusBarItem: String { Localization.translate(key: "GeneralSettings.StatusBarItem", hash: 0x9e2cca61236d73fb) }
    }

    enum globalTimer {
        static func blockEnabledInfo(_ p1: String) -> String { Localization.translate(key: "GlobalTimer.Block.Enabled.Info", hash: 0x72622b826190a74b, [p1]) }
        static var blockHeader: String { Localization.translate(key: "GlobalTimer.Block.Header", hash: 0x39222437cf319b4b) }
        static var blockInfo: String { Localization.translate(key: "GlobalTimer.Block.Info", hash: 0xc8e353bf83a43e82) }
        static var confirmOk: String { Localization.translate(key: "GlobalTimer.Confirm.Ok", hash: 0x576ee19fcb25becb) }
        static func confirmText(_ p1: String) -> String { Localization.translate(key: "GlobalTimer.Confirm.Text", hash: 0x54f2e891c571da6e, [p1]) }
        static var confirmTitle: String { Localization.translate(key: "GlobalTimer.Confirm.Title", hash: 0x7c3e9c129cf6019b) }
        static var off: String { Localization.translate(key: "GlobalTimer.Off", hash: 0x76f0d1c197fb4d0b) }
        static var setCustomTime: String { Localization.translate(key: "GlobalTimer.SetCustomTime", hash: 0x2e9d8daba4fec196) }
        static var title: String { Localization.translate(key: "GlobalTimer.Title", hash: 0x0586e0de5c8522b0) }
    }

    enum hiddenChats {
        static var phraseTitle: String { Localization.translate(key: "HiddenChats.Phrase.Title", hash: 0xcdb8844b17795a7f) }
    }

    enum installedStickers {
        static var archived: String { Localization.translate(key: "InstalledStickers.Archived", hash: 0x22bda2039edf8bb9) }
        static var tranding: String { Localization.translate(key: "InstalledStickers.Tranding", hash: 0x934f7bf3cfd2bee9) }
    }

    enum language {
        static var removePack: String { Localization.translate(key: "Language.RemovePack", hash: 0x4e425cbe7c528ffd) }
        static var translateMessagesChannel: String { Localization.translate(key: "Language.TranslateMessages.Channel", hash: 0xe6ffcddb17466708) }
        static var translateMessagesChannelInfo: String { Localization.translate(key: "Language.TranslateMessages.Channel.Info", hash: 0x27c0af76ffb35964) }
        static var translateMessagesChannelPremium: String { Localization.translate(key: "Language.TranslateMessages.Channel.Premium", hash: 0x47bb7526b569282b) }
        static var translateMessagesDoNotTranslate: String { Localization.translate(key: "Language.TranslateMessages.DoNotTranslate", hash: 0x6f824adae8c7d3cb) }
        static var translateMessagesHeader: String { Localization.translate(key: "Language.TranslateMessages.Header", hash: 0x60cda7cab7f6817c) }
    }

    enum liteMode {
        static var disableAlert: String { Localization.translate(key: "LiteMode.DisableAlert", hash: 0x64173c9807cbd2d0) }
        static var disabled: String { Localization.translate(key: "LiteMode.Disabled", hash: 0xa1d6acdf00b6970b) }
        static var enableText: String { Localization.translate(key: "LiteMode.EnableText", hash: 0xbc8ecda891bb1ac0) }
        static var enabled: String { Localization.translate(key: "LiteMode.Enabled", hash: 0x37d73eebc66b4e99) }
        static var info: String { Localization.translate(key: "LiteMode.Info", hash: 0xcd5eafee699d585b) }
        static var keyLiquidGlassInfo: String { Localization.translate(key: "LiteMode.Key.liquidGlass.Info", hash: 0x3fd8db9888fdc562) }
        static var keyLiquidGlassTitle: String { Localization.translate(key: "LiteMode.Key.liquidGlass.Title", hash: 0x16622b0d94cf770d) }
        static var lowPower: String { Localization.translate(key: "LiteMode.LowPower", hash: 0xd478da4a79f286b0) }
        static func lowPowerInfo(_ p1: String) -> String { Localization.translate(key: "LiteMode.LowPower.Info", hash: 0x7aee450d7e983f81, [p1]) }
        static var lowPowerInfoFull: String { Localization.translate(key: "LiteMode.LowPower.InfoFull", hash: 0xe2464790d1160e78) }
        static var title: String { Localization.translate(key: "LiteMode.Title", hash: 0xd481cec66139fc2c) }
    }

    enum localAgent {
        static func hooksInstallDownloading(_ p1: String) -> String { Localization.translate(key: "LocalAgent.HooksInstall.Downloading", hash: 0x47134ebb3b8a1186, [p1]) }
        static var hooksInstallInstall: String { Localization.translate(key: "LocalAgent.HooksInstall.Install", hash: 0x2d1aa3113ef3e5a0) }
        static var hooksInstallInstalling: String { Localization.translate(key: "LocalAgent.HooksInstall.Installing", hash: 0xdfb970b70ee21953) }
        static var hooksInstallOpen: String { Localization.translate(key: "LocalAgent.HooksInstall.Open", hash: 0xfb4f15b638bf4f3f) }
        static var hooksInstallPreparing: String { Localization.translate(key: "LocalAgent.HooksInstall.Preparing", hash: 0xbbdce9ba75a9a0d1) }
    }

    enum lockdown {
        static var introDisableInfo: String { Localization.translate(key: "Lockdown.Intro.DisableInfo", hash: 0xa2d856f4cf748463) }
        static var introEnableInfo: String { Localization.translate(key: "Lockdown.Intro.EnableInfo", hash: 0x0e6d32cedf5a4a01) }
        static var introFilesText: String { Localization.translate(key: "Lockdown.Intro.FilesText", hash: 0xd175cc575d75e6d4) }
        static var introFooter: String { Localization.translate(key: "Lockdown.Intro.Footer", hash: 0x3230e6dadf55e73b) }
        static var introMediaText: String { Localization.translate(key: "Lockdown.Intro.MediaText", hash: 0xd560ff87a8a32a92) }
        static var introMediaTitle: String { Localization.translate(key: "Lockdown.Intro.MediaTitle", hash: 0x933e3cf6cfe21b94) }
        static var introWebText: String { Localization.translate(key: "Lockdown.Intro.WebText", hash: 0xff39e3e09ef40a31) }
        static var settingsControllerContactsManual: String { Localization.translate(key: "Lockdown.SettingsController.ContactsManual", hash: 0x3f158c72e2842009) }
        static var settingsControllerContactsOption: String { Localization.translate(key: "Lockdown.SettingsController.ContactsOption", hash: 0x0f6ae1f00c9b3ea6) }
        static var settingsControllerContactsText: String { Localization.translate(key: "Lockdown.SettingsController.ContactsText", hash: 0xa3a8b1c5e1ecdc6a) }
        static var settingsControllerContactsTitle: String { Localization.translate(key: "Lockdown.SettingsController.ContactsTitle", hash: 0xca49c74f922a8834) }
        static var settingsControllerDisableOk: String { Localization.translate(key: "Lockdown.SettingsController.DisableOk", hash: 0x145ed4b3d29a5518) }
        static var settingsControllerDisableTitle: String { Localization.translate(key: "Lockdown.SettingsController.DisableTitle", hash: 0x9854418b5f4b39d9) }
        static var settingsControllerEnableOk: String { Localization.translate(key: "Lockdown.SettingsController.EnableOk", hash: 0xf5b185e3bed08927) }
        static var settingsControllerEnableTitle: String { Localization.translate(key: "Lockdown.SettingsController.EnableTitle", hash: 0x6c21c912bb55d4c3) }
        static var settingsControllerFilesTitle: String { Localization.translate(key: "Lockdown.SettingsController.FilesTitle", hash: 0xaba7406792f3a67d) }
        static var settingsControllerIntroText: String { Localization.translate(key: "Lockdown.SettingsController.IntroText", hash: 0xb3bd996f5f174cd3) }
        static var settingsControllerIntroTitle: String { Localization.translate(key: "Lockdown.SettingsController.IntroTitle", hash: 0xc322d7e27cebc212) }
        static var settingsControllerWebTitle: String { Localization.translate(key: "Lockdown.SettingsController.WebTitle", hash: 0x3036896fe9dfe8d6) }
        static var settingsFooter: String { Localization.translate(key: "Lockdown.Settings.Footer", hash: 0xf83b9ca5fad40ef5) }
        static var settingsRules: String { Localization.translate(key: "Lockdown.Settings.Rules", hash: 0xa81d7a50ebf53be9) }
        static var settingsRulesFooter: String { Localization.translate(key: "Lockdown.Settings.RulesFooter", hash: 0xd701e0deda197b7c) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
        static var phoneDialed: String { Localization.translate(key: "Login.PhoneDialed", hash: 0xbeb006a60f7e9719) }
        static var sendSmsIfNotReceivedAppCode: String { Localization.translate(key: "Login.SendSmsIfNotReceivedAppCode", hash: 0x2bcb3414e741c4d1) }
    }

    enum logoutOptions {
        static var addAccountText: String { Localization.translate(key: "LogoutOptions.AddAccountText", hash: 0xee7583d35906e9b8) }
        static var addAccountTitle: String { Localization.translate(key: "LogoutOptions.AddAccountTitle", hash: 0xbffc4e473cc6f791) }
        static var alternativeOptionsSection: String { Localization.translate(key: "LogoutOptions.AlternativeOptionsSection", hash: 0x879f97f12872c87d) }
        static var changePhoneNumberText: String { Localization.translate(key: "LogoutOptions.ChangePhoneNumberText", hash: 0xd3634602970e50f6) }
        static var changePhoneNumberTitle: String { Localization.translate(key: "LogoutOptions.ChangePhoneNumberTitle", hash: 0x9591ce72982698c5) }
        static var clearCacheText: String { Localization.translate(key: "LogoutOptions.ClearCacheText", hash: 0x86f7b987ecb53a41) }
        static var clearCacheTitle: String { Localization.translate(key: "LogoutOptions.ClearCacheTitle", hash: 0x1df7364918810d8a) }
        static var contactSupportText: String { Localization.translate(key: "LogoutOptions.ContactSupportText", hash: 0xa0187245ce91c33f) }
        static var contactSupportTitle: String { Localization.translate(key: "LogoutOptions.ContactSupportTitle", hash: 0x26d41b9f2c5ad233) }
        static var logOut: String { Localization.translate(key: "LogoutOptions.LogOut", hash: 0xcef5cea32669afe4) }
        static var setPasscodeText: String { Localization.translate(key: "LogoutOptions.SetPasscodeText", hash: 0xeb30e7f2d8b1164b) }
        static var setPasscodeTitle: String { Localization.translate(key: "LogoutOptions.SetPasscodeTitle", hash: 0x7f08d83755c59eea) }
        static var title: String { Localization.translate(key: "LogoutOptions.Title", hash: 0xe39e1c584746eaeb) }
    }

    enum loomDeveloper {
        static var `open`: String { Localization.translate(key: "LoomDeveloper.Open", hash: 0xf3c093ad31c8e8b9) }
        static var `optional`: String { Localization.translate(key: "LoomDeveloper.Optional", hash: 0x414cf9db576dda72) }
        static var `required`: String { Localization.translate(key: "LoomDeveloper.Required", hash: 0xe0ec72c0308e211a) }
        static var access: String { Localization.translate(key: "LoomDeveloper.Access", hash: 0xa73241b72a4e54a8) }
        static var accessApp: String { Localization.translate(key: "LoomDeveloper.AccessApp", hash: 0x4d97c13d839ebba6) }
        static var accessAppMenu: String { Localization.translate(key: "LoomDeveloper.AccessAppMenu", hash: 0x97e204ac1380e929) }
        static var accessFull: String { Localization.translate(key: "LoomDeveloper.AccessFull", hash: 0xda020f01dc300c98) }
        static var accessHelp: String { Localization.translate(key: "LoomDeveloper.AccessHelp", hash: 0x00b0c681142748c1) }
        static var accessUser: String { Localization.translate(key: "LoomDeveloper.AccessUser", hash: 0x2c6d96455ef7fd3f) }
        static var addDocument: String { Localization.translate(key: "LoomDeveloper.AddDocument", hash: 0xcee9ef46aa13cacb) }
        static var appBadge: String { Localization.translate(key: "LoomDeveloper.AppBadge", hash: 0xdc53fab8cdb10213) }
        static var appNotice: String { Localization.translate(key: "LoomDeveloper.AppNotice", hash: 0xe409776ffc99d597) }
        static var applied: String { Localization.translate(key: "LoomDeveloper.Applied", hash: 0xe9cfd293735db6cd) }
        static var assistant: String { Localization.translate(key: "LoomDeveloper.Assistant", hash: 0x34a2b2e6c3e6ef0a) }
        static var assistantHint: String { Localization.translate(key: "LoomDeveloper.AssistantHint", hash: 0xbf1922a89add842f) }
        static var assistantNoProjectText: String { Localization.translate(key: "LoomDeveloper.AssistantNoProject.Text", hash: 0xca0342c153a4e846) }
        static var assistantNoProjectTitle: String { Localization.translate(key: "LoomDeveloper.AssistantNoProject.Title", hash: 0x7957bd6a219d5b44) }
        static var browseDemos: String { Localization.translate(key: "LoomDeveloper.BrowseDemos", hash: 0x7f67747431ee13c7) }
        static var browseScreens: String { Localization.translate(key: "LoomDeveloper.BrowseScreens", hash: 0xd56788c13430e01b) }
        static var cancel: String { Localization.translate(key: "LoomDeveloper.Cancel", hash: 0xc7976a95e7675869) }
        static var chooseTemplate: String { Localization.translate(key: "LoomDeveloper.ChooseTemplate", hash: 0xbd84d4207c81c8bd) }
        static var clear: String { Localization.translate(key: "LoomDeveloper.Clear", hash: 0xcedffaac5b43a33b) }
        static var connectedTools: String { Localization.translate(key: "LoomDeveloper.ConnectedTools", hash: 0x837e535cd6662046) }
        static var consentAllowAndRun: String { Localization.translate(key: "LoomDeveloper.Consent.AllowAndRun", hash: 0x9494f1b735816c19) }
        static var consentApp: String { Localization.translate(key: "LoomDeveloper.Consent.App", hash: 0xfede45f81ec44b8e) }
        static func consentAppExplain(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.Consent.App.Explain", hash: 0xba7addd3ab305231, [p1]) }
        static var consentNavigate: String { Localization.translate(key: "LoomDeveloper.Consent.Navigate", hash: 0x42dbe8d3b68b4ead) }
        static var consentNavigateExplain: String { Localization.translate(key: "LoomDeveloper.Consent.Navigate.Explain", hash: 0x2aaf634fa0118118) }
        static var consentNotRunUntilAllowed: String { Localization.translate(key: "LoomDeveloper.Consent.NotRunUntilAllowed", hash: 0x26b09f468caab9f7) }
        static var consentRiskApp: String { Localization.translate(key: "LoomDeveloper.Consent.Risk.App", hash: 0xd23f0b130e1db53a) }
        static var consentRiskOpen: String { Localization.translate(key: "LoomDeveloper.Consent.Risk.Open", hash: 0x4b8cc1f42f32b43a) }
        static var consentRiskRead: String { Localization.translate(key: "LoomDeveloper.Consent.Risk.Read", hash: 0x92fa185516cad24c) }
        static var consentRiskReadAndLinks: String { Localization.translate(key: "LoomDeveloper.Consent.Risk.ReadAndLinks", hash: 0xcf2080ac5196c339) }
        static var consentRiskWrite: String { Localization.translate(key: "LoomDeveloper.Consent.Risk.Write", hash: 0x54df2b778f95b642) }
        static var consentStore: String { Localization.translate(key: "LoomDeveloper.Consent.Store", hash: 0xd902bf68aa987bc4) }
        static var consentStoreExplain: String { Localization.translate(key: "LoomDeveloper.Consent.Store.Explain", hash: 0xfa1a777446f543c5) }
        static var consentTitle: String { Localization.translate(key: "LoomDeveloper.Consent.Title", hash: 0xf44ecf35f3482f72) }
        static var consentWarning: String { Localization.translate(key: "LoomDeveloper.Consent.Warning", hash: 0x0651564ce2162545) }
        static var create: String { Localization.translate(key: "LoomDeveloper.Create", hash: 0x4c9e8f35c3f7077e) }
        static var createNew: String { Localization.translate(key: "LoomDeveloper.CreateNew", hash: 0x8ecda18eb4f1628a) }
        static var delete: String { Localization.translate(key: "LoomDeveloper.Delete", hash: 0xd0eaa5e991524747) }
        static var demosDownload: String { Localization.translate(key: "LoomDeveloper.DemosDownload", hash: 0xa777340d8170c468) }
        static var demosFailed: String { Localization.translate(key: "LoomDeveloper.DemosFailed", hash: 0x7020e93dfa205ac0) }
        static func demosInfo(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.DemosInfo", hash: 0x7626a651fa351bb1, [p1]) }
        static func demosLoading(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomDeveloper.DemosLoading", hash: 0xf286001bac47d8f2, [p1, p2]) }
        static var demosUpdate: String { Localization.translate(key: "LoomDeveloper.DemosUpdate", hash: 0xc5d9ae3e5dafd948) }
        static var dictatorConnectText: String { Localization.translate(key: "LoomDeveloper.Dictator.ConnectText", hash: 0x562d9e7cc54e0c00) }
        static var dictatorConnectTitle: String { Localization.translate(key: "LoomDeveloper.Dictator.ConnectTitle", hash: 0xeb2cacc67f33f093) }
        static func dictatorDownloading(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.Dictator.Downloading", hash: 0xab57c273cb7fc853, [p1]) }
        static var dictatorInstall: String { Localization.translate(key: "LoomDeveloper.Dictator.Install", hash: 0x4dbf5dd55936ac4d) }
        static var dictatorInstallText: String { Localization.translate(key: "LoomDeveloper.Dictator.InstallText", hash: 0xc3161034aaa994b6) }
        static var dictatorInstallTitle: String { Localization.translate(key: "LoomDeveloper.Dictator.InstallTitle", hash: 0x61c826d41480ecc4) }
        static var dictatorInstalling: String { Localization.translate(key: "LoomDeveloper.Dictator.Installing", hash: 0x372a93f27618efe2) }
        static var dictatorOpen: String { Localization.translate(key: "LoomDeveloper.Dictator.Open", hash: 0x123f04bf145ae18d) }
        static var dictatorPreparing: String { Localization.translate(key: "LoomDeveloper.Dictator.Preparing", hash: 0x581f6a1550352e24) }
        static var dictatorSettings: String { Localization.translate(key: "LoomDeveloper.Dictator.Settings", hash: 0x5d9217c94d5441ec) }
        static var dictatorStoppedText: String { Localization.translate(key: "LoomDeveloper.Dictator.StoppedText", hash: 0x1799b56d153ad325) }
        static var dictatorStoppedTitle: String { Localization.translate(key: "LoomDeveloper.Dictator.StoppedTitle", hash: 0x5cd4d8ada562c78d) }
        static var dictatorUnsupportedText: String { Localization.translate(key: "LoomDeveloper.Dictator.UnsupportedText", hash: 0x6228dbae2e93d3a9) }
        static var dictatorUnsupportedTitle: String { Localization.translate(key: "LoomDeveloper.Dictator.UnsupportedTitle", hash: 0xcfc9a46eaed0bdb7) }
        static var duplicate: String { Localization.translate(key: "LoomDeveloper.Duplicate", hash: 0x8edf8120c4bc83be) }
        static var duplicateAsProject: String { Localization.translate(key: "LoomDeveloper.DuplicateAsProject", hash: 0x6b1e9951a9d10179) }
        static var duplicateFile: String { Localization.translate(key: "LoomDeveloper.DuplicateFile", hash: 0x22c53c1afaddbd1a) }
        static func editedCopyChanges(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyChanges", hash: 0x401bf68179259e9b, [p1]) }
        static func editedCopyGreeting(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyGreeting", hash: 0xcad1800e4f85e69d, [p1]) }
        static func editedCopyTitle(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.EditedCopyTitle", hash: 0x070e7dab803bc119, [p1]) }
        static var entries: String { Localization.translate(key: "LoomDeveloper.Entries", hash: 0x3bd41d8f06cec40d) }
        static var export: String { Localization.translate(key: "LoomDeveloper.Export", hash: 0xcbf3e5e1bd8f3aa0) }
        static var fieldAuthor: String { Localization.translate(key: "LoomDeveloper.FieldAuthor", hash: 0xbda43f0310690de6) }
        static var fieldIdentifier: String { Localization.translate(key: "LoomDeveloper.FieldIdentifier", hash: 0xe8ad0472289250b3) }
        static var fieldName: String { Localization.translate(key: "LoomDeveloper.FieldName", hash: 0x771d1b84e7febb5f) }
        static var fieldVersion: String { Localization.translate(key: "LoomDeveloper.FieldVersion", hash: 0xa5a7d3a953010ca2) }
        static var filter: String { Localization.translate(key: "LoomDeveloper.Filter", hash: 0x80ded7b2b7ae1ac5) }
        static var general: String { Localization.translate(key: "LoomDeveloper.General", hash: 0x3eab0cf3e297ed7d) }
        static var install: String { Localization.translate(key: "LoomDeveloper.Install", hash: 0x08fbb5f6c49301ff) }
        static var journal: String { Localization.translate(key: "LoomDeveloper.Journal", hash: 0xc797a813bc4abe86) }
        static var kindDemo: String { Localization.translate(key: "LoomDeveloper.KindDemo", hash: 0x6a49d8904010f785) }
        static var kindScreen: String { Localization.translate(key: "LoomDeveloper.KindScreen", hash: 0x680e314a6b8abf2d) }
        static var libraryAll: String { Localization.translate(key: "LoomDeveloper.LibraryAll", hash: 0x3ed89f6e03b99350) }
        static var libraryHint: String { Localization.translate(key: "LoomDeveloper.LibraryHint", hash: 0x23864e82a4bb3b31) }
        static var libraryInsert: String { Localization.translate(key: "LoomDeveloper.LibraryInsert", hash: 0xdc43becfd16f8a36) }
        static var libraryLibraries: String { Localization.translate(key: "LoomDeveloper.LibraryLibraries", hash: 0xdfd51786a1892492) }
        static var libraryModifiers: String { Localization.translate(key: "LoomDeveloper.LibraryModifiers", hash: 0x1cf166ca269579cd) }
        static var libraryPrelude: String { Localization.translate(key: "LoomDeveloper.LibraryPrelude", hash: 0x089c81cea2df9bc7) }
        static var librarySearch: String { Localization.translate(key: "LoomDeveloper.LibrarySearch", hash: 0x1921ca07160c9ec9) }
        static var libraryStdlib: String { Localization.translate(key: "LoomDeveloper.LibraryStdlib", hash: 0xb0f1ee8c1df5d839) }
        static var libraryViews: String { Localization.translate(key: "LoomDeveloper.LibraryViews", hash: 0x4b0dea850b94ec24) }
        static func lineColumn(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomDeveloper.LineColumn", hash: 0x2cc9cd5e123d3524, [p1, p2]) }
        static var manifestForm: String { Localization.translate(key: "LoomDeveloper.ManifestForm", hash: 0x885fb1946ebb265c) }
        static var manifestJSON: String { Localization.translate(key: "LoomDeveloper.ManifestJSON", hash: 0x2662dbce4a5766ee) }
        static var namePlaceholder: String { Localization.translate(key: "LoomDeveloper.NamePlaceholder", hash: 0x8b1a6ea21d20e9d3) }
        static var navDemos: String { Localization.translate(key: "LoomDeveloper.NavDemos", hash: 0x042bf2a308e99f46) }
        static var navIssues: String { Localization.translate(key: "LoomDeveloper.NavIssues", hash: 0xe4cb47ee6f90033b) }
        static var navLibrary: String { Localization.translate(key: "LoomDeveloper.NavLibrary", hash: 0xf91c1df901f571ca) }
        static var navProject: String { Localization.translate(key: "LoomDeveloper.NavProject", hash: 0xc08a6453cfbcf6de) }
        static var navProjects: String { Localization.translate(key: "LoomDeveloper.NavProjects", hash: 0xc763027c5134f0dd) }
        static var navScreens: String { Localization.translate(key: "LoomDeveloper.NavScreens", hash: 0x543577145dc16ffe) }
        static var newProjectMenu: String { Localization.translate(key: "LoomDeveloper.NewProjectMenu", hash: 0x19a0acfbdfe9fa0b) }
        static var noConnectedTools: String { Localization.translate(key: "LoomDeveloper.NoConnectedTools", hash: 0xb65444dd833f6696) }
        static var noEvents: String { Localization.translate(key: "LoomDeveloper.NoEvents", hash: 0xe169f925d4e310c0) }
        static var noJournal: String { Localization.translate(key: "LoomDeveloper.NoJournal", hash: 0x96852eb3b301af68) }
        static var noLog: String { Localization.translate(key: "LoomDeveloper.NoLog", hash: 0x1d3888a6fabe4798) }
        static var noMatches: String { Localization.translate(key: "LoomDeveloper.NoMatches", hash: 0x0a4d8b922393003e) }
        static var noProblems: String { Localization.translate(key: "LoomDeveloper.NoProblems", hash: 0x8d75149a8d0eb6d5) }
        static var noProjects: String { Localization.translate(key: "LoomDeveloper.NoProjects", hash: 0x1e3ae3747b6bd359) }
        static var openExisting: String { Localization.translate(key: "LoomDeveloper.OpenExisting", hash: 0x4873cada7dd1ede5) }
        static var permissions: String { Localization.translate(key: "LoomDeveloper.Permissions", hash: 0x13eac306f0882e22) }
        static var preview: String { Localization.translate(key: "LoomDeveloper.Preview", hash: 0x4dc7be5c1ee742bf) }
        static var promoAddonsText: String { Localization.translate(key: "LoomDeveloper.Promo.Addons.Text", hash: 0xf6c31431b6188048) }
        static var promoAddonsTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Addons.Title", hash: 0x82b467c2c406d12a) }
        static var promoAssistantText: String { Localization.translate(key: "LoomDeveloper.Promo.Assistant.Text", hash: 0x1d0e4b4c9b0799f1) }
        static var promoAssistantTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Assistant.Title", hash: 0x31877087b2c45558) }
        static var promoBackgroundText: String { Localization.translate(key: "LoomDeveloper.Promo.Background.Text", hash: 0x7b25a5e610d2f598) }
        static var promoBackgroundTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Background.Title", hash: 0x49a236820bd2c316) }
        static var promoExamplesText: String { Localization.translate(key: "LoomDeveloper.Promo.Examples.Text", hash: 0x1c7c65f2a8e82477) }
        static var promoExamplesTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Examples.Title", hash: 0xee0d5586f3fe59aa) }
        static var promoExportText: String { Localization.translate(key: "LoomDeveloper.Promo.Export.Text", hash: 0x83a6a29b9cd46167) }
        static var promoExportTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Export.Title", hash: 0xf1c6ea170bee286b) }
        static var promoGamesText: String { Localization.translate(key: "LoomDeveloper.Promo.Games.Text", hash: 0xa1f4c805ab79e1eb) }
        static var promoGamesTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Games.Title", hash: 0x3e7814e3f6d90780) }
        static var promoPrivacyText: String { Localization.translate(key: "LoomDeveloper.Promo.Privacy.Text", hash: 0xec3099bc7556757a) }
        static var promoPrivacyTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Privacy.Title", hash: 0x4c2c1d5bef292168) }
        static var promoRunText: String { Localization.translate(key: "LoomDeveloper.Promo.Run.Text", hash: 0x6646206c3684ca07) }
        static var promoRunTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Run.Title", hash: 0x0ee567506b698e03) }
        static var promoScreensText: String { Localization.translate(key: "LoomDeveloper.Promo.Screens.Text", hash: 0x08659dcd2bec0f1f) }
        static var promoScreensTitle: String { Localization.translate(key: "LoomDeveloper.Promo.Screens.Title", hash: 0x0d369ce516493578) }
        static var promoShowLess: String { Localization.translate(key: "LoomDeveloper.Promo.ShowLess", hash: 0x5dc271e9be2c7580) }
        static var promoShowMore: String { Localization.translate(key: "LoomDeveloper.Promo.ShowMore", hash: 0x745d85e4f68e0b37) }
        static var recent: String { Localization.translate(key: "LoomDeveloper.Recent", hash: 0xe9a963fb80145b73) }
        static var rename: String { Localization.translate(key: "LoomDeveloper.Rename", hash: 0x34a8098a109fe668) }
        static var renameFile: String { Localization.translate(key: "LoomDeveloper.RenameFile", hash: 0x990546864ab7a5cc) }
        static var returnToManual: String { Localization.translate(key: "LoomDeveloper.ReturnToManual", hash: 0x61a8afb3b4e8839e) }
        static var reveal: String { Localization.translate(key: "LoomDeveloper.Reveal", hash: 0x7121e03b3a87f671) }
        static var revertApplied: String { Localization.translate(key: "LoomDeveloper.RevertApplied", hash: 0x2d3bb124c30fb427) }
        static var revertBundled: String { Localization.translate(key: "LoomDeveloper.RevertBundled", hash: 0xa570a1c5b0c8f002) }
        static func saveFailed(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoomDeveloper.SaveFailed", hash: 0x0b3beb836f0d17dd, [p1, p2]) }
        static func savedFile(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.SavedFile", hash: 0x9e2653b8cc6eef55, [p1]) }
        static var scopeAll: String { Localization.translate(key: "LoomDeveloper.ScopeAll", hash: 0xe97853a791a5153b) }
        static var scopeErrors: String { Localization.translate(key: "LoomDeveloper.ScopeErrors", hash: 0xca657883045f16b1) }
        static var scopeEvents: String { Localization.translate(key: "LoomDeveloper.ScopeEvents", hash: 0x12d5ad6678d69a95) }
        static var scopeState: String { Localization.translate(key: "LoomDeveloper.ScopeState", hash: 0x0da604ec25c1fa1b) }
        static var scopeTree: String { Localization.translate(key: "LoomDeveloper.ScopeTree", hash: 0x06f06ebc40da578e) }
        static var stateApplied: String { Localization.translate(key: "LoomDeveloper.StateApplied", hash: 0x1b5dbdb18971321d) }
        static var stateBundled: String { Localization.translate(key: "LoomDeveloper.StateBundled", hash: 0x6b06a3087b30bc5d) }
        static var stateDemo: String { Localization.translate(key: "LoomDeveloper.StateDemo", hash: 0xe17f3fe7d16eb9a7) }
        static var stateInstalling: String { Localization.translate(key: "LoomDeveloper.StateInstalling", hash: 0x634818d0beb8a1e5) }
        static var stateNotApplied: String { Localization.translate(key: "LoomDeveloper.StateNotApplied", hash: 0xdfd11cfc12ddfd59) }
        static var stateReady: String { Localization.translate(key: "LoomDeveloper.StateReady", hash: 0x164ef1eb3eaabb38) }
        static var stateRunning: String { Localization.translate(key: "LoomDeveloper.StateRunning", hash: 0xbeebc22eacd16b19) }
        static func statusErrors(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.StatusErrors", hash: 0x8b54b6f4dc3f4dda, [p1]) }
        static var statusFailed: String { Localization.translate(key: "LoomDeveloper.StatusFailed", hash: 0x9aaeeb83ee7bc325) }
        static func statusFailedErrors(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.StatusFailedErrors", hash: 0x34b7bc3ac21780c4, [p1]) }
        static var tipAdd: String { Localization.translate(key: "LoomDeveloper.TipAdd", hash: 0x5acb4120001e2a87) }
        static var tipAddEntry: String { Localization.translate(key: "LoomDeveloper.TipAddEntry", hash: 0x7696a37fcadd55d3) }
        static var tipAddPermission: String { Localization.translate(key: "LoomDeveloper.TipAddPermission", hash: 0x68753748827bc123) }
        static var tipAssistant: String { Localization.translate(key: "LoomDeveloper.TipAssistant", hash: 0x6bf1c52e676a72e6) }
        static var tipDebug: String { Localization.translate(key: "LoomDeveloper.TipDebug", hash: 0x95dcf468f10300ad) }
        static var tipLibrary: String { Localization.translate(key: "LoomDeveloper.TipLibrary", hash: 0x4d1f771050701b0d) }
        static var tipNavigator: String { Localization.translate(key: "LoomDeveloper.TipNavigator", hash: 0x6f1287ed14d4de75) }
        static var tipNew: String { Localization.translate(key: "LoomDeveloper.TipNew", hash: 0x2419f88d5904d435) }
        static var tipPreview: String { Localization.translate(key: "LoomDeveloper.TipPreview", hash: 0x578187ae137536cd) }
        static var tipRemove: String { Localization.translate(key: "LoomDeveloper.TipRemove", hash: 0xbbfabd6118567d42) }
        static var tipRun: String { Localization.translate(key: "LoomDeveloper.TipRun", hash: 0xbc8d0e11d8fac9c8) }
        static var tipScheme: String { Localization.translate(key: "LoomDeveloper.TipScheme", hash: 0x97e9be469d27197e) }
        static var tipStatus: String { Localization.translate(key: "LoomDeveloper.TipStatus", hash: 0xc7d362c396e0bcd3) }
        static var tipStop: String { Localization.translate(key: "LoomDeveloper.TipStop", hash: 0xbfbe1c8fafe36f60) }
        static var title: String { Localization.translate(key: "LoomDeveloper.Title", hash: 0x2e1816b242968350) }
        static func toastDeleted(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToastDeleted", hash: 0x72e350886be1c718, [p1]) }
        static func toastRedone(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToastRedone", hash: 0xc5a78eec5a4ef4e0, [p1]) }
        static func toastUndone(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToastUndone", hash: 0xf49e45709dc706da, [p1]) }
        static var toolAllow: String { Localization.translate(key: "LoomDeveloper.ToolAllow", hash: 0x582435acd9680da0) }
        static var toolDeny: String { Localization.translate(key: "LoomDeveloper.ToolDeny", hash: 0xa71229371ca83408) }
        static var toolPairReplacement: String { Localization.translate(key: "LoomDeveloper.ToolPairReplacement", hash: 0x140193af51cb89e4) }
        static func toolPairRequest(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToolPairRequest", hash: 0x4017881f5a2769b4, [p1]) }
        static var toolSetupAdd: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Add", hash: 0xbf853339be6bf147) }
        static var toolSetupAdded: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Added", hash: 0x36156178a6c3d54b) }
        static var toolSetupClaudeAdded: String { Localization.translate(key: "LoomDeveloper.ToolSetupClaudeAdded", hash: 0x6c16bedc5fb766c1) }
        static var toolSetupClaudeAlready: String { Localization.translate(key: "LoomDeveloper.ToolSetupClaudeAlready", hash: 0xcc2e39e498f4c64b) }
        static var toolSetupClaudeCode: String { Localization.translate(key: "LoomDeveloper.ToolSetup.ClaudeCode", hash: 0x9ead64d06f957e24) }
        static var toolSetupClaudeDesktop: String { Localization.translate(key: "LoomDeveloper.ToolSetup.ClaudeDesktop", hash: 0xf063a6d5a30bad28) }
        static var toolSetupClaudeDesktopDetail: String { Localization.translate(key: "LoomDeveloper.ToolSetup.ClaudeDesktop.Detail", hash: 0x03d2609e1b677277) }
        static var toolSetupClaudeFailed: String { Localization.translate(key: "LoomDeveloper.ToolSetupClaudeFailed", hash: 0x76ddd6bbdebb6b75) }
        static var toolSetupClaudeMissing: String { Localization.translate(key: "LoomDeveloper.ToolSetupClaudeMissing", hash: 0x426ad3f69c84c76b) }
        static var toolSetupCodex: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Codex", hash: 0x520406acfef33480) }
        static var toolSetupCommandDetail: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Command.Detail", hash: 0xbf33f049b7d590aa) }
        static var toolSetupConnected: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Connected", hash: 0xa253e3af31968cfa) }
        static var toolSetupCopied: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Copied", hash: 0x6405b9003f5bb644) }
        static var toolSetupCopyCommand: String { Localization.translate(key: "LoomDeveloper.ToolSetup.CopyCommand", hash: 0x567854c2349502a6) }
        static var toolSetupCopyJSON: String { Localization.translate(key: "LoomDeveloper.ToolSetup.CopyJSON", hash: 0x886c701b421a28d6) }
        static var toolSetupFooter: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Footer", hash: 0x991c05ef65e072b1) }
        static var toolSetupOther: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Other", hash: 0x75a1163f7a2e9974) }
        static var toolSetupOtherDetail: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Other.Detail", hash: 0xc73448f3bfdffeed) }
        static var toolSetupText: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Text", hash: 0xdd0ca66a017aba80) }
        static var toolSetupTitle: String { Localization.translate(key: "LoomDeveloper.ToolSetup.Title", hash: 0x49ce9302fb2fa11b) }
        static func toolsOpenFolder(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToolsOpenFolder", hash: 0x187d540ae3f65e71, [p1]) }
        static var undo: String { Localization.translate(key: "LoomDeveloper.Undo", hash: 0x853f82cde64e07e6) }
        static var undoAccess: String { Localization.translate(key: "LoomDeveloper.UndoAccess", hash: 0x220cf8cb4d48a5d6) }
        static func undoAddEntry(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoAddEntry", hash: 0xc8389311a7240cd8, [p1]) }
        static func undoAssistant(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoAssistant", hash: 0xfc7cc31f36d5acdb, [p1]) }
        static func undoDelete(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoDelete", hash: 0x5557c315a0dd170e, [p1]) }
        static func undoDiscardDraft(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoDiscardDraft", hash: 0xdb5af97ae7ddce0d, [p1]) }
        static func undoDuplicate(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoDuplicate", hash: 0xffad5412efde5a70, [p1]) }
        static func undoField(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoField", hash: 0xdf51a5a4c548e85a, [p1]) }
        static func undoNewFile(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoNewFile", hash: 0x0f620317c22f6fef, [p1]) }
        static func undoNewProject(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoNewProject", hash: 0x7b9e19f0fef048da, [p1]) }
        static func undoOpenFolder(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoOpenFolder", hash: 0x71db3f8ec2a32deb, [p1]) }
        static func undoPermission(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoPermission", hash: 0xb0c66b87a0289ec8, [p1]) }
        static func undoRemoveEntry(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoRemoveEntry", hash: 0xbb3e64218226242f, [p1]) }
        static func undoRenameFile(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoRenameFile", hash: 0x8c52b1d2b919740b, [p1]) }
        static var undoRenameProject: String { Localization.translate(key: "LoomDeveloper.UndoRenameProject", hash: 0xd2d990104e62ce30) }
        static func undoSaveScreen(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.UndoSaveScreen", hash: 0x0fe3dcada6efb9e7, [p1]) }
        static var uninstall: String { Localization.translate(key: "LoomDeveloper.Uninstall", hash: 0x8f086b39818399d0) }
        static var unsaved: String { Localization.translate(key: "LoomDeveloper.Unsaved", hash: 0x649ae6b2e69e04d6) }
        static var welcome: String { Localization.translate(key: "LoomDeveloper.Welcome", hash: 0x05fc771e401cc6c1) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
    }

    enum messagesPrivacy {
        static var chargeforMessages: String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages", hash: 0x76d4ce793b4bb9dd) }
        static var chargeforMessagesExceptions: String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages.Exceptions", hash: 0x0c9f058bbab55561) }
        static var chargeforMessagesExceptionsInfo: String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages.Exceptions.Info", hash: 0xfaa09095b728cca9) }
        static var chargeforMessagesExceptionsRemoveFee: String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages.Exceptions.RemoveFee", hash: 0xa9b5dd312f281baf) }
        static var chargeforMessagesInfo: String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages.Info", hash: 0x2a1044c2d466e10a) }
        static var chargeforMessagesSelectHeader: String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages.Select.Header", hash: 0x662b54592c3b9d1c) }
        static func chargeforMessagesSelectInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "MessagesPrivacy.ChargeforMessages.Select.Info", hash: 0xcb3686af05f65b92, [p1, p2]) }
        static func controllerEnterWholeNumber(_ p1: Int) -> String { Localization.translate(key: "MessagesPrivacy.Controller.EnterWholeNumber", hash: 0x872c2740b8b11ce6, [p1]) }
        static var controllerPriceForEachMessage: String { Localization.translate(key: "MessagesPrivacy.Controller.PriceForEachMessage", hash: 0x95a02f449d7b5b7f) }
    }

    enum modal {
        static var `set`: String { Localization.translate(key: "Modal.Set", hash: 0xc5fb3547f5f2a890) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var remove: String { Localization.translate(key: "Modal.Remove", hash: 0x36265c7df589e997) }
        static var send: String { Localization.translate(key: "Modal.Send", hash: 0xdd61767489acc34f) }
    }

    enum navigation {
        static var close: String { Localization.translate(key: "Navigation.Close", hash: 0x0f8046ea7253d2de) }
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
        static var next: String { Localization.translate(key: "Navigation.Next", hash: 0xc0c0e8a8b69c8b4c) }
    }

    enum newTheme {
        static var create: String { Localization.translate(key: "NewTheme.Create", hash: 0xed6799ec4903ca5d) }
        static var desc: String { Localization.translate(key: "NewTheme.Desc", hash: 0x1711bd19964dff8b) }
        static var emptyTextError: String { Localization.translate(key: "NewTheme.EmptyTextError", hash: 0x0b6b92bbf14f6e66) }
        static var placeholder: String { Localization.translate(key: "NewTheme.Placeholder", hash: 0x102000a9e0b9e97e) }
        static var title: String { Localization.translate(key: "NewTheme.Title", hash: 0x3ba0137f5ac4f395) }
    }

    enum notificationSettings {
        static var allAccounts: String { Localization.translate(key: "NotificationSettings.AllAccounts", hash: 0xb89415da94955bf9) }
        static var badgeDesc: String { Localization.translate(key: "NotificationSettings.BadgeDesc", hash: 0x97fa190f5ee0dd22) }
        static var badgeEnabled: String { Localization.translate(key: "NotificationSettings.BadgeEnabled", hash: 0x34f76c0c92734e09) }
        static var badgeHeader: String { Localization.translate(key: "NotificationSettings.BadgeHeader", hash: 0x1c0c634c6ccb033f) }
        static var bounceDockIcon: String { Localization.translate(key: "NotificationSettings.BounceDockIcon", hash: 0x18c69cd0039c6e9a) }
        static var categoryShowNotifications: String { Localization.translate(key: "NotificationSettings.Category.ShowNotifications", hash: 0x230b3dd8eac99b9e) }
        static var categoryShowSender: String { Localization.translate(key: "NotificationSettings.Category.ShowSender", hash: 0xb920cb8acad4dbf5) }
        static var categorySound: String { Localization.translate(key: "NotificationSettings.Category.Sound", hash: 0xc2855ddeec100258) }
        static var channels: String { Localization.translate(key: "NotificationSettings.Channels", hash: 0x6e9435256292e3c1) }
        static var confirmReset: String { Localization.translate(key: "NotificationSettings.Confirm.Reset", hash: 0x8819750541acc4ef) }
        static var contactJoined: String { Localization.translate(key: "NotificationSettings.ContactJoined", hash: 0xddf18577cb1eb7d3) }
        static var contactJoinedInfo: String { Localization.translate(key: "NotificationSettings.ContactJoinedInfo", hash: 0x2be0cced799b491c) }
        static var countUnreadMessages: String { Localization.translate(key: "NotificationSettings.CountUnreadMessages", hash: 0xa64f47c41cc14bf1) }
        static var exceptionAlertTonesHeader: String { Localization.translate(key: "NotificationSettings.Exception.AlertTonesHeader", hash: 0x6955988b50453b09) }
        static var exceptionAuthorNameHeader: String { Localization.translate(key: "NotificationSettings.Exception.AuthorNameHeader", hash: 0x2c5a4fdeb5fce26f) }
        static var exceptionClassicTonesHeader: String { Localization.translate(key: "NotificationSettings.Exception.ClassicTonesHeader", hash: 0x2cc8080fa5df900a) }
        static var exceptionNotificationsHeader: String { Localization.translate(key: "NotificationSettings.Exception.NotificationsHeader", hash: 0x1f2cac2b9a5777a1) }
        static var exceptionPreviewHeader: String { Localization.translate(key: "NotificationSettings.Exception.PreviewHeader", hash: 0x4f2203ff741def04) }
        static var exceptionStoriesHeader: String { Localization.translate(key: "NotificationSettings.Exception.StoriesHeader", hash: 0x4bd97203a68dc250) }
        static func exceptions(_ p1: Int) -> String { Localization.translate(key: "NotificationSettings.Exceptions_other", pluralHashes: .init(zeroHolder: 0xb6ab8a55019a8bf8, zero: 0x12fbebe1faedd7f6, one: 0xf17e5f9ca7a99192, two: 0x055c1a6d50306afd, few: 0x6c804379694ec842, many: 0x7412c9ef66c70956, other: 0xa640a13f0c8cafa3), [p1]) }
        static var exceptionsAdd: String { Localization.translate(key: "NotificationSettings.Exceptions.Add", hash: 0xdd8110a38e56bc9e) }
        static var exceptionsAlwaysOff: String { Localization.translate(key: "NotificationSettings.Exceptions.AlwaysOff", hash: 0xa671835b2951e417) }
        static var exceptionsAlwaysOn: String { Localization.translate(key: "NotificationSettings.Exceptions.AlwaysOn", hash: 0x3926551fe6aa7f22) }
        static func exceptionsAutomatic(_ p1: String) -> String { Localization.translate(key: "NotificationSettings.Exceptions.Automatic", hash: 0xc59b09933062499d, [p1]) }
        static var exceptionsCustomSound: String { Localization.translate(key: "NotificationSettings.Exceptions.CustomSound", hash: 0x0e2d3878826c6350) }
        static var exceptionsDeleteAll: String { Localization.translate(key: "NotificationSettings.Exceptions.DeleteAll", hash: 0x1d74275c8cc33a8f) }
        static var exceptionsDeleteAllConfirm: String { Localization.translate(key: "NotificationSettings.Exceptions.DeleteAllConfirm", hash: 0x604fc91581e941d2) }
        static var exceptionsHeader: String { Localization.translate(key: "NotificationSettings.Exceptions.Header", hash: 0xaa9f7aec74e2cb63) }
        static var exceptionsHideName: String { Localization.translate(key: "NotificationSettings.Exceptions.HideName", hash: 0x8bbed7c6da15b28f) }
        static var exceptionsHidePreview: String { Localization.translate(key: "NotificationSettings.Exceptions.HidePreview", hash: 0x8ab258f14c55cb6c) }
        static func exceptionsMutedUntil(_ p1: String) -> String { Localization.translate(key: "NotificationSettings.Exceptions.MutedUntil", hash: 0x192b31249b4d1f51, [p1]) }
        static var exceptionsRemove: String { Localization.translate(key: "NotificationSettings.Exceptions.Remove", hash: 0xe5562d6cbe298906) }
        static var exceptionsShowName: String { Localization.translate(key: "NotificationSettings.Exceptions.ShowName", hash: 0xae55462ce1d2c7fd) }
        static var exceptionsShowPreview: String { Localization.translate(key: "NotificationSettings.Exceptions.ShowPreview", hash: 0xaf783a32d76229be) }
        static var groupChats: String { Localization.translate(key: "NotificationSettings.GroupChats", hash: 0xcab790d7a94bb8db) }
        static var includeChannels: String { Localization.translate(key: "NotificationSettings.IncludeChannels", hash: 0x6cca203e9b815a05) }
        static var includeGroups: String { Localization.translate(key: "NotificationSettings.IncludeGroups", hash: 0xf9e8d8f3bcc33ace) }
        static var messageNotifications: String { Localization.translate(key: "NotificationSettings.MessageNotifications", hash: 0x8b72120fa957d54b) }
        static var messagesPreview: String { Localization.translate(key: "NotificationSettings.MessagesPreview", hash: 0x829c594b7566a8e3) }
        static var notifyMeAbout: String { Localization.translate(key: "NotificationSettings.NotifyMeAbout", hash: 0xdd92538015c55b58) }
        static var off: String { Localization.translate(key: "NotificationSettings.Off", hash: 0xcfaa5e4f880f5fd4) }
        static var on: String { Localization.translate(key: "NotificationSettings.On", hash: 0x75d230c7dffc2ac7) }
        static var options: String { Localization.translate(key: "NotificationSettings.Options", hash: 0xa580d72af89da1fc) }
        static var privateChats: String { Localization.translate(key: "NotificationSettings.PrivateChats", hash: 0x05c2edb2b82a9086) }
        static var reactions: String { Localization.translate(key: "NotificationSettings.Reactions", hash: 0x8a6aeb2213e6184b) }
        static var reactionsContacts: String { Localization.translate(key: "NotificationSettings.Reactions.Contacts", hash: 0x6e98edd31d38b6ff) }
        static var reactionsEveryone: String { Localization.translate(key: "NotificationSettings.Reactions.Everyone", hash: 0xcb55670b62e65ccc) }
        static var reactionsFrom: String { Localization.translate(key: "NotificationSettings.Reactions.From", hash: 0x509f73f11b8e18e4) }
        static var reactionsMessages: String { Localization.translate(key: "NotificationSettings.Reactions.Messages", hash: 0x5ff44c83edd07561) }
        static var resetAll: String { Localization.translate(key: "NotificationSettings.ResetAll", hash: 0xe08e061c8e51c989) }
        static var resetAllInfo: String { Localization.translate(key: "NotificationSettings.ResetAllInfo", hash: 0x4b78fbb4efe53a7f) }
        static var sendMessageEffect: String { Localization.translate(key: "NotificationSettings.SendMessageEffect", hash: 0x519e6b64277e289a) }
        static var showNotificationsFrom: String { Localization.translate(key: "NotificationSettings.ShowNotificationsFrom", hash: 0xa0bf4520313f9828) }
        static var showNotificationsFromOff: String { Localization.translate(key: "NotificationSettings.ShowNotificationsFrom.Off", hash: 0x80fc87ca3f2e3687) }
        static var showNotificationsFromOn: String { Localization.translate(key: "NotificationSettings.ShowNotificationsFrom.On", hash: 0x89f1457ee4e2d9e4) }
        static var snoof: String { Localization.translate(key: "NotificationSettings.Snoof", hash: 0xfb527dcddb9ccc45) }
        static var snoofHeader: String { Localization.translate(key: "NotificationSettings.SnoofHeader", hash: 0x3007f75d0ec099ec) }
        static var snoofOff: String { Localization.translate(key: "NotificationSettings.Snoof.Off", hash: 0xc9ec39993bf73ab5) }
        static var snoofOn: String { Localization.translate(key: "NotificationSettings.Snoof.On", hash: 0x728f15a5754b753a) }
        static var soundEffects: String { Localization.translate(key: "NotificationSettings.SoundEffects", hash: 0x85551653afe4a0c7) }
        static var stories: String { Localization.translate(key: "NotificationSettings.Stories", hash: 0x66d0ef5937901df0) }
        static var storiesImportant: String { Localization.translate(key: "NotificationSettings.Stories.Important", hash: 0x51959f3c180d8798) }
        static var storiesImportantInfo: String { Localization.translate(key: "NotificationSettings.Stories.ImportantInfo", hash: 0x69059554e116ff4f) }
        static var storiesNew: String { Localization.translate(key: "NotificationSettings.Stories.New", hash: 0x395a616d708f6312) }
        static var thisDeviceDefaultSound: String { Localization.translate(key: "NotificationSettings.ThisDevice.DefaultSound", hash: 0xbc69505f091e64dc) }
        static var thisDeviceHeader: String { Localization.translate(key: "NotificationSettings.ThisDevice.Header", hash: 0xf4a3b1e10d081b26) }
        static var thisDeviceInfo: String { Localization.translate(key: "NotificationSettings.ThisDevice.Info", hash: 0x153f5e049c6214f6) }
        static var thisDeviceShowMessageText: String { Localization.translate(key: "NotificationSettings.ThisDevice.ShowMessageText", hash: 0x168195d13b0f4fc8) }
        static var toggleNotifications: String { Localization.translate(key: "NotificationSettings.ToggleNotifications", hash: 0x0177561f2054104c) }
        static var topChats: String { Localization.translate(key: "NotificationSettings.TopChats", hash: 0x8905de9b6f1f49a8) }
        static var turnOn: String { Localization.translate(key: "NotificationSettings.TurnOn", hash: 0x663ee5bf89cc795b) }
        static var turnOnTextText: String { Localization.translate(key: "NotificationSettings.TurnOn.Text.Text", hash: 0x0b7c2bf5577605ba) }
        static var turnOnTextTitle: String { Localization.translate(key: "NotificationSettings.TurnOn.Text.Title", hash: 0x3c65cb0d1e9eb4f0) }
    }

    enum notificationSound {
        static var title: String { Localization.translate(key: "NotificationSound.Title", hash: 0x04cb879ea9e95d5f) }
        static var toneVoice: String { Localization.translate(key: "NotificationSound.Tone.Voice", hash: 0xab8e2a726d104f55) }
        static var tonesInfo: String { Localization.translate(key: "NotificationSound.Tones.Info", hash: 0xd473dd247e079b09) }
        static func tonesSizeError(_ p1: String) -> String { Localization.translate(key: "NotificationSound.Tones.SizeError", hash: 0xa8de69be7a64bde1, [p1]) }
        static var tonesTitle: String { Localization.translate(key: "NotificationSound.Tones.Title", hash: 0xdf28e0f164d79f6d) }
        static var tonesUpload: String { Localization.translate(key: "NotificationSound.Tones.Upload", hash: 0xe4723960d89f2593) }
    }

    enum notificationsSound {
        static var alert: String { Localization.translate(key: "NotificationsSound.Alert", hash: 0x0264792507aaaeaf) }
        static var aurora: String { Localization.translate(key: "NotificationsSound.Aurora", hash: 0xd3b3304bf3459d9f) }
        static var bamboo: String { Localization.translate(key: "NotificationsSound.Bamboo", hash: 0x4c344349d93ff308) }
        static var bell: String { Localization.translate(key: "NotificationsSound.Bell", hash: 0x4f8f639bbacd6a71) }
        static var calypso: String { Localization.translate(key: "NotificationsSound.Calypso", hash: 0x8c7d79626a60a151) }
        static var chime: String { Localization.translate(key: "NotificationsSound.Chime", hash: 0x23fbdddc79bb3486) }
        static var chord: String { Localization.translate(key: "NotificationsSound.Chord", hash: 0x67de559537e02b34) }
        static var circles: String { Localization.translate(key: "NotificationsSound.Circles", hash: 0x9286ac0b222b4d58) }
        static var complete: String { Localization.translate(key: "NotificationsSound.Complete", hash: 0xfd7ceb74b9f1dead) }
        static var glass: String { Localization.translate(key: "NotificationsSound.Glass", hash: 0x3e6d29c481d10406) }
        static var hello: String { Localization.translate(key: "NotificationsSound.Hello", hash: 0xb615acfcfb7baf1d) }
        static var input: String { Localization.translate(key: "NotificationsSound.Input", hash: 0xdc2572d0621bce61) }
        static var keys: String { Localization.translate(key: "NotificationsSound.Keys", hash: 0x182fa31922366eda) }
        static var none: String { Localization.translate(key: "NotificationsSound.None", hash: 0x5187248eb4ff4962) }
        static var note: String { Localization.translate(key: "NotificationsSound.Note", hash: 0xe5ddb19bf4908d3e) }
        static var popcorn: String { Localization.translate(key: "NotificationsSound.Popcorn", hash: 0xf03483dde3f2dbc9) }
        static var pulse: String { Localization.translate(key: "NotificationsSound.Pulse", hash: 0x9be7839ec925caf0) }
        static var synth: String { Localization.translate(key: "NotificationsSound.Synth", hash: 0x70cf06e7fafdd314) }
        static var telegraph: String { Localization.translate(key: "NotificationsSound.Telegraph", hash: 0xec69a096e9e941f1) }
        static var tremolo: String { Localization.translate(key: "NotificationsSound.Tremolo", hash: 0x06e0f8c5f5973a89) }
        static var tritone: String { Localization.translate(key: "NotificationsSound.Tritone", hash: 0x15c57128d2964f85) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var statusChannel: String { Localization.translate(key: "Peer.Status.channel", hash: 0xadae555405160567) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
    }

    enum peerInfo {
        static var confirmClear: String { Localization.translate(key: "PeerInfo.Confirm.Clear", hash: 0xa31e99ee9dfc7abf) }
        static var confirmClearHistoryGroup: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.Group", hash: 0xcf247f5111ebe03c) }
        static var confirmClearHistorySavedMesssages: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.SavedMesssages", hash: 0x4e206efe3df29b14) }
        static var confirmClearHistoryUser: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.User", hash: 0x34f847f9b43daebc) }
        static var confirmClearHistoryUserBothSides: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.UserBothSides", hash: 0x222172004fd645f5) }
        static var contextOpenPhoto: String { Localization.translate(key: "PeerInfo.Context.OpenPhoto", hash: 0x3e7076d6e63f8b7a) }
        static var notificationsDefault: String { Localization.translate(key: "PeerInfo.NotificationsDefault", hash: 0xb51ca7470a9f89e6) }
        static func notificationsDefaultSound(_ p1: String) -> String { Localization.translate(key: "PeerInfo.NotificationsDefaultSound", hash: 0x1d8d27b049f62efa, [p1]) }
    }

    enum personalChannel {
        static var empty: String { Localization.translate(key: "PersonalChannel.Empty", hash: 0x2fac3f62f996bf4b) }
        static var hide: String { Localization.translate(key: "PersonalChannel.Hide", hash: 0xea6e1c27ca63d01f) }
        static var title: String { Localization.translate(key: "PersonalChannel.Title", hash: 0x69b2017c86b3a02a) }
        static var tooltipUpdated: String { Localization.translate(key: "PersonalChannel.Tooltip.Updated", hash: 0xc98f00c8308dfc49) }
    }

    enum plugins {
        static var cancel: String { Localization.translate(key: "Plugins.Cancel", hash: 0xad8763883251231d) }
        static var manage: String { Localization.translate(key: "Plugins.Manage", hash: 0xcad7a0353553cb69) }
        static var permissionBroadLinks: String { Localization.translate(key: "Plugins.Permission.BroadLinks", hash: 0x851849523b1bd3eb) }
        static var permissionBroadLinksExplain: String { Localization.translate(key: "Plugins.Permission.BroadLinks.Explain", hash: 0x5b5a41b72543c040) }
        static func permissionRead(_ p1: String) -> String { Localization.translate(key: "Plugins.Permission.Read", hash: 0xcc79f5b0839aef05, [p1]) }
        static func permissionReadExplain(_ p1: String) -> String { Localization.translate(key: "Plugins.Permission.Read.Explain", hash: 0x1eccd44206071667, [p1]) }
        static var permissions: String { Localization.translate(key: "Plugins.Permissions", hash: 0x0285f50aac6a673d) }
    }

    enum privacy {
        static var giftsAcceptedGiftTypes: String { Localization.translate(key: "Privacy.Gifts.AcceptedGiftTypes", hash: 0x27b9b9ddd2616b3d) }
        static var giftsInfo: String { Localization.translate(key: "Privacy.Gifts.Info", hash: 0x5e37374d6e34f295) }
        static var giftsLimitedEdition: String { Localization.translate(key: "Privacy.Gifts.LimitedEdition", hash: 0x80236c2688863516) }
        static var giftsPremium: String { Localization.translate(key: "Privacy.Gifts.Premium", hash: 0x019fc772fce6b060) }
        static var giftsUnique: String { Localization.translate(key: "Privacy.Gifts.Unique", hash: 0x842c9e24abe20853) }
        static var giftsUnlimited: String { Localization.translate(key: "Privacy.Gifts.Unlimited", hash: 0x60e6f907e019efde) }
        static var resetPhotoConfirm: String { Localization.translate(key: "Privacy.ResetPhoto.Confirm", hash: 0x6e3b53ba565a15ba) }
    }

    enum privacyAndSecurity {
        static func blockedUsers(_ p1: String) -> String { Localization.translate(key: "PrivacyAndSecurity.BlockedUsers", hash: 0x6210ef5efcb50d0e, [p1]) }
        static var clearCloudDrafts: String { Localization.translate(key: "PrivacyAndSecurity.ClearCloudDrafts", hash: 0x7d83ecb8d041aee7) }
        static var clearCloudDraftsHeader: String { Localization.translate(key: "PrivacyAndSecurity.ClearCloudDraftsHeader", hash: 0xe9438d76039a9063) }
        static var confirmClearCloudDrafts: String { Localization.translate(key: "PrivacyAndSecurity.Confirm.ClearCloudDrafts", hash: 0xe66d306e0ac9aba4) }
        static var itemOff: String { Localization.translate(key: "PrivacyAndSecurity.Item.Off", hash: 0x25c85ca0513ca34d) }
        static var itemOn: String { Localization.translate(key: "PrivacyAndSecurity.Item.On", hash: 0x2bc30bf76d20499c) }
        static var secretChatWebPreviewDesc: String { Localization.translate(key: "PrivacyAndSecurity.SecretChatWebPreview.Desc", hash: 0x33e6f1a885886127) }
        static var secretChatWebPreviewHeader: String { Localization.translate(key: "PrivacyAndSecurity.SecretChatWebPreview.Header", hash: 0xd7783d9e2a6928ec) }
        static var secretChatWebPreviewText: String { Localization.translate(key: "PrivacyAndSecurity.SecretChatWebPreview.Text", hash: 0x31d67998b647e533) }
        static var sensitiveDesc: String { Localization.translate(key: "PrivacyAndSecurity.SensitiveDesc", hash: 0xc91c5184afa0ee67) }
        static var sensitiveHeader: String { Localization.translate(key: "PrivacyAndSecurity.SensitiveHeader", hash: 0x796dafe83750607a) }
        static var sensitiveText: String { Localization.translate(key: "PrivacyAndSecurity.SensitiveText", hash: 0xf1f837a0baa819ec) }
        static var viewControllerLockdownHeader: String { Localization.translate(key: "PrivacyAndSecurity.ViewController.LockdownHeader", hash: 0xbd258442128b46da) }
        static var viewControllerLockdownMode: String { Localization.translate(key: "PrivacyAndSecurity.ViewController.LockdownMode", hash: 0xdce0ca53580bdc83) }
        static var webAuthorizationHeader: String { Localization.translate(key: "PrivacyAndSecurity.WebAuthorizationHeader", hash: 0x642a64b23c72d982) }
    }

    enum privacyAndSecurityViewController {
        static var lockdownDescription: String { Localization.translate(key: "PrivacyAndSecurityViewController.LockdownDescription", hash: 0xdae8298afc302c22) }
    }

    enum privacyPhoneNumberSettings {
        static var customDisabledHelp: String { Localization.translate(key: "PrivacyPhoneNumberSettings.CustomDisabledHelp", hash: 0x29f9e929b60211e1) }
        static var discoveryHeader: String { Localization.translate(key: "PrivacyPhoneNumberSettings.DiscoveryHeader", hash: 0x61a1d08ab47e4ddb) }
    }

    enum privacySettings {
        static var activeSessions: String { Localization.translate(key: "PrivacySettings.ActiveSessions", hash: 0x13da276a1f303e4e) }
        static var bio: String { Localization.translate(key: "PrivacySettings.Bio", hash: 0x73456369d9da6506) }
        static var birthday: String { Localization.translate(key: "PrivacySettings.Birthday", hash: 0x78001843f0d4d82f) }
        static var blockedUsers: String { Localization.translate(key: "PrivacySettings.BlockedUsers", hash: 0x1b4ab8e9a64fda99) }
        static var deleteAccount: String { Localization.translate(key: "PrivacySettings.DeleteAccount", hash: 0x998bdf5e0f68f412) }
        static var deleteAccountDescription: String { Localization.translate(key: "PrivacySettings.DeleteAccountDescription", hash: 0x63cc8579b558c088) }
        static var deleteAccountHeader: String { Localization.translate(key: "PrivacySettings.DeleteAccountHeader", hash: 0xacee9663f930286c) }
        static var forwards: String { Localization.translate(key: "PrivacySettings.Forwards", hash: 0xfca190513312855c) }
        static var gifts: String { Localization.translate(key: "PrivacySettings.Gifts", hash: 0x1e6edc4d2a650ede) }
        static var giftsEnableForBots: String { Localization.translate(key: "PrivacySettings.Gifts.EnableForBots", hash: 0x66d80e9d7d6729e8) }
        static var globalTimer: String { Localization.translate(key: "PrivacySettings.GlobalTimer", hash: 0x40cff35f19a28604) }
        static var globalTimerInfo: String { Localization.translate(key: "PrivacySettings.GlobalTimer.Info", hash: 0x9df0ad66f2023943) }
        static var globalTimerNever: String { Localization.translate(key: "PrivacySettings.GlobalTimer.Never", hash: 0xde5702011a69091a) }
        static func groupMembersCount(_ p1: Int) -> String { Localization.translate(key: "PrivacySettings.GroupMembersCount_other", pluralHashes: .init(zeroHolder: 0x1acac634ca81d4c1, zero: 0x7c568c6892a3dd16, one: 0x35aa1b68af36d357, two: 0x6a220cc6f61d3c52, few: 0xa84817ccf255ee69, many: 0x8cdbcfb3619e6511, other: 0xc2f53b20c0a5afa9), [p1]) }
        static var groups: String { Localization.translate(key: "PrivacySettings.Groups", hash: 0x735d95ce35d94258) }
        static var hideReadTime: String { Localization.translate(key: "PrivacySettings.HideReadTime", hash: 0x6a8888d1546de4b8) }
        static var hideReadTimeInfo: String { Localization.translate(key: "PrivacySettings.HideReadTime.Info", hash: 0x5e0b71d112e112f4) }
        static var lastSeen: String { Localization.translate(key: "PrivacySettings.LastSeen", hash: 0xa55d8da97db83706) }
        static func lastSeenContactsMinus(_ p1: String) -> String { Localization.translate(key: "PrivacySettings.LastSeenContactsMinus", hash: 0x7d25693a369f5ec3, [p1]) }
        static func lastSeenContactsMinusPlus(_ p1: String, _ p2: String) -> String { Localization.translate(key: "PrivacySettings.LastSeenContactsMinusPlus", hash: 0xdc2e52de73d3d4c5, [p1, p2]) }
        static func lastSeenContactsPlus(_ p1: String) -> String { Localization.translate(key: "PrivacySettings.LastSeenContactsPlus", hash: 0x9d2f32aa01fe073e, [p1]) }
        static func lastSeenEverybodyMinus(_ p1: String) -> String { Localization.translate(key: "PrivacySettings.LastSeenEverybodyMinus", hash: 0xb2165205be3079dc, [p1]) }
        static func lastSeenNobodyPlus(_ p1: String) -> String { Localization.translate(key: "PrivacySettings.LastSeenNobodyPlus", hash: 0xc74673934dad3e59, [p1]) }
        static var loginEmail: String { Localization.translate(key: "PrivacySettings.LoginEmail", hash: 0xaa795ffd0827d18d) }
        static var loginEmailAlertChange: String { Localization.translate(key: "PrivacySettings.LoginEmailAlertChange", hash: 0x1e3612e6dca2a7a4) }
        static var loginEmailAlertText: String { Localization.translate(key: "PrivacySettings.LoginEmailAlertText", hash: 0xe6798a9d6b61bba6) }
        static var loginEmailInfo: String { Localization.translate(key: "PrivacySettings.LoginEmailInfo", hash: 0x19ffc7e56fc13f8f) }
        static var loginEmailSetupInfo: String { Localization.translate(key: "PrivacySettings.LoginEmailSetupInfo", hash: 0x77fffbf8e12dcdb8) }
        static var messages: String { Localization.translate(key: "PrivacySettings.Messages", hash: 0x648ebde3eec5bea4) }
        static var messagesAll: String { Localization.translate(key: "PrivacySettings.Messages.All", hash: 0xede61139969ccaeb) }
        static var messagesContacts: String { Localization.translate(key: "PrivacySettings.Messages.Contacts", hash: 0xc6f8f68ba8e57ccc) }
        static var messagesEveryone: String { Localization.translate(key: "PrivacySettings.Messages.Everyone", hash: 0x8b21a1955b255f76) }
        static var messagesHeader: String { Localization.translate(key: "PrivacySettings.Messages.Header", hash: 0x19a35a64c05716f3) }
        static var messagesMyContacts: String { Localization.translate(key: "PrivacySettings.Messages.MyContacts", hash: 0x5c72dea258b39562) }
        static var messagesPremiumError: String { Localization.translate(key: "PrivacySettings.Messages.PremiumError", hash: 0xd07fda2f11d1ca12) }
        static var passcode: String { Localization.translate(key: "PrivacySettings.Passcode", hash: 0xb2aa572f719eae33) }
        static var passkey: String { Localization.translate(key: "PrivacySettings.Passkey", hash: 0x912c19d42b5ae7bd) }
        static var peerSelectAddUserOrGroup: String { Localization.translate(key: "PrivacySettings.PeerSelect.AddUserOrGroup", hash: 0x50e8efdae789276e) }
        static var phoneNumber: String { Localization.translate(key: "PrivacySettings.PhoneNumber", hash: 0x0ddb374dc2051cdf) }
        static var premium: String { Localization.translate(key: "PrivacySettings.Premium", hash: 0xd3302ef0fc411795) }
        static var premiumInfo: String { Localization.translate(key: "PrivacySettings.Premium.Info", hash: 0x81537d23996cc1fc) }
        static var premiumUsers: String { Localization.translate(key: "PrivacySettings.PremiumUsers", hash: 0xc8e08714d3ac9843) }
        static var privacyHeader: String { Localization.translate(key: "PrivacySettings.PrivacyHeader", hash: 0x8b00f673cd9203b7) }
        static var profilePhoto: String { Localization.translate(key: "PrivacySettings.ProfilePhoto", hash: 0x8217ecef5bb69cd3) }
        static var savedMusic: String { Localization.translate(key: "PrivacySettings.SavedMusic", hash: 0x010c6850db21cc42) }
        static var twoStepVerification: String { Localization.translate(key: "PrivacySettings.TwoStepVerification", hash: 0xe0c2edc754c34a9f) }
        static var voiceCalls: String { Localization.translate(key: "PrivacySettings.VoiceCalls", hash: 0x289c240c91090251) }
        static var voiceMessages: String { Localization.translate(key: "PrivacySettings.VoiceMessages", hash: 0x26d7264f884c0748) }
        static var voicePremiumError: String { Localization.translate(key: "PrivacySettings.Voice.PremiumError", hash: 0x3dfbbfa13fd4b931) }
    }

    enum privacySettingsController {
        static var addUsers: String { Localization.translate(key: "PrivacySettingsController.AddUsers", hash: 0x1c14c1ae484e8b80) }
        static var alwaysAllow: String { Localization.translate(key: "PrivacySettingsController.AlwaysAllow", hash: 0xcb2212a331d9c965) }
        static var alwaysShare: String { Localization.translate(key: "PrivacySettingsController.AlwaysShare", hash: 0x1fdc50de8ff4b608) }
        static var alwaysShareWith: String { Localization.translate(key: "PrivacySettingsController.AlwaysShareWith", hash: 0x6d51d9b43aa5ccfb) }
        static var bioCustomHelp: String { Localization.translate(key: "PrivacySettingsController.Bio.CustomHelp", hash: 0x70a0fb03cc18d2ad) }
        static var bioWhoCanSee: String { Localization.translate(key: "PrivacySettingsController.Bio.WhoCanSee", hash: 0xfd22a2ed29baf272) }
        static var birthdayAddHeader: String { Localization.translate(key: "PrivacySettingsController.Birthday.AddHeader", hash: 0x28020e52e5e2ba12) }
        static var birthdayCustomHelp: String { Localization.translate(key: "PrivacySettingsController.Birthday.CustomHelp", hash: 0xc868ea8b01ac4fbf) }
        static var birthdayWhoCanSee: String { Localization.translate(key: "PrivacySettingsController.Birthday.WhoCanSee", hash: 0x1e61c5b23e9afcbb) }
        static var everbody: String { Localization.translate(key: "PrivacySettingsController.Everbody", hash: 0x664835bb2c17fce9) }
        static var forwardsCustomHelp: String { Localization.translate(key: "PrivacySettingsController.Forwards.CustomHelp", hash: 0xc92d67c7ce7ab2d9) }
        static var forwardsWhoCanForward: String { Localization.translate(key: "PrivacySettingsController.Forwards.WhoCanForward", hash: 0x16bbdbe27f9b58c5) }
        static var giftShowGiftIcon: String { Localization.translate(key: "PrivacySettingsController.Gift.ShowGiftIcon", hash: 0x9790f543b81badbb) }
        static var giftShowGiftIconInfo: String { Localization.translate(key: "PrivacySettingsController.Gift.ShowGiftIcon.Info", hash: 0x22727dc73540ebba) }
        static var giftsCustomHelp: String { Localization.translate(key: "PrivacySettingsController.Gifts.CustomHelp", hash: 0xd959982ad6555418) }
        static var giftsWhoCanSee: String { Localization.translate(key: "PrivacySettingsController.Gifts.WhoCanSee", hash: 0x6fb258dc3640f197) }
        static var groupDescription: String { Localization.translate(key: "PrivacySettingsController.GroupDescription", hash: 0xbec8c608be5cd2a4) }
        static var groupHeader: String { Localization.translate(key: "PrivacySettingsController.GroupHeader", hash: 0x7aff44b31515d61f) }
        static var lastSeenDescription: String { Localization.translate(key: "PrivacySettingsController.LastSeenDescription", hash: 0xa80c6a9bf6cf3e03) }
        static var lastSeenHeader: String { Localization.translate(key: "PrivacySettingsController.LastSeenHeader", hash: 0x3dba39617b4ba18e) }
        static var myContacts: String { Localization.translate(key: "PrivacySettingsController.MyContacts", hash: 0xde371f5e7bf94ebc) }
        static var neverAllow: String { Localization.translate(key: "PrivacySettingsController.NeverAllow", hash: 0x55e0a3fc8fc9b26e) }
        static var neverShareWith: String { Localization.translate(key: "PrivacySettingsController.NeverShareWith", hash: 0xb668e8653d825bdd) }
        static var nobody: String { Localization.translate(key: "PrivacySettingsController.Nobody", hash: 0xdce8bc1a3694871f) }
        static var p2pAlways: String { Localization.translate(key: "PrivacySettingsController.P2p.Always", hash: 0xa0adaa1c121a7eb5) }
        static var p2pContacts: String { Localization.translate(key: "PrivacySettingsController.P2p.Contacts", hash: 0xeaeced1d37810180) }
        static var p2pDesc: String { Localization.translate(key: "PrivacySettingsController.P2p.Desc", hash: 0x3ae761e18ca11f58) }
        static var p2pHeader: String { Localization.translate(key: "PrivacySettingsController.P2p.Header", hash: 0x47634708a17e17a3) }
        static var p2pNever: String { Localization.translate(key: "PrivacySettingsController.P2p.Never", hash: 0x8a79339ae6350d14) }
        static var peerInfo: String { Localization.translate(key: "PrivacySettingsController.PeerInfo", hash: 0x30fbc544ff551fe4) }
        static var phoneCallDescription: String { Localization.translate(key: "PrivacySettingsController.PhoneCallDescription", hash: 0xb20a65fc4a9288e9) }
        static var phoneCallHeader: String { Localization.translate(key: "PrivacySettingsController.PhoneCallHeader", hash: 0x44f176a3cbe2bf17) }
        static var phoneNumberCustomHelp: String { Localization.translate(key: "PrivacySettingsController.PhoneNumber.CustomHelp", hash: 0x3087af049d77512a) }
        static var phoneNumberWhoCanSeePhoneNumber: String { Localization.translate(key: "PrivacySettingsController.PhoneNumber.WhoCanSeePhoneNumber", hash: 0x28cd1ac3d5add757) }
        static var profilePhotoCustomHelp: String { Localization.translate(key: "PrivacySettingsController.ProfilePhoto.CustomHelp", hash: 0x4c4b22481eab27de) }
        static var profilePhotoWhoCanSeeMyPhoto: String { Localization.translate(key: "PrivacySettingsController.ProfilePhoto.WhoCanSeeMyPhoto", hash: 0x3ccd333ac382ef70) }
        static var removeFee: String { Localization.translate(key: "PrivacySettingsController.RemoveFee", hash: 0x676219c1efe25e83) }
        static var removePublicPhoto: String { Localization.translate(key: "PrivacySettingsController.RemovePublicPhoto", hash: 0x3e5acf668ab71cd0) }
        static var savedMusicAlwaysShareWithTitle: String { Localization.translate(key: "PrivacySettingsController.SavedMusic.AlwaysShareWith.Title", hash: 0x0d0eabad0cff6b01) }
        static var savedMusicCustomHelp: String { Localization.translate(key: "PrivacySettingsController.SavedMusic.CustomHelp", hash: 0x49142070baedfd12) }
        static var savedMusicNeverShareWithTitle: String { Localization.translate(key: "PrivacySettingsController.SavedMusic.NeverShareWith.Title", hash: 0x28707b015ad1701e) }
        static var savedMusicWhoCanSee: String { Localization.translate(key: "PrivacySettingsController.SavedMusic.WhoCanSee", hash: 0xe79357122dce240b) }
        static var setPublicPhoto: String { Localization.translate(key: "PrivacySettingsController.SetPublicPhoto", hash: 0xc52235c5106e23c2) }
        static var setPublicPhotoInfo: String { Localization.translate(key: "PrivacySettingsController.SetPublicPhoto.Info", hash: 0x7f8245c474693635) }
        static var updatePublicPhoto: String { Localization.translate(key: "PrivacySettingsController.UpdatePublicPhoto", hash: 0xed3ddf6b455e415c) }
        static func userCount(_ p1: Int) -> String { Localization.translate(key: "PrivacySettingsController.UserCount_other", pluralHashes: .init(zeroHolder: 0xf967ea697a938cf4, zero: 0x7ed0526cbf1da843, one: 0x7372cc8844669210, two: 0x752f240c1e0667ac, few: 0x4cab81e0d4f047c8, many: 0x2e7dad28eb163256, other: 0x389b70d50add74dd), [p1]) }
        static var voiceMessagesDescription: String { Localization.translate(key: "PrivacySettingsController.VoiceMessagesDescription", hash: 0x89dcf2239d139710) }
        static var voiceMessagesDescriptionNonPremium: String { Localization.translate(key: "PrivacySettingsController.VoiceMessagesDescription.NonPremium", hash: 0x1be38bcfe36447bb) }
        static var voiceMessagesHeader: String { Localization.translate(key: "PrivacySettingsController.VoiceMessagesHeader", hash: 0x20f9ef23103caf25) }
    }

    enum proxySettings {
        static var addProxy: String { Localization.translate(key: "ProxySettings.AddProxy", hash: 0xd2074b47b313efa3) }
        static var useForCalls: String { Localization.translate(key: "ProxySettings.UseForCalls", hash: 0xd1926bc7d7ad70e4) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum secureId {
        static var warningDataLost: String { Localization.translate(key: "SecureId.Warning.DataLost", hash: 0x318d7c8543031e56) }
    }

    enum selectivePrivacy {
        static var giftChannelsFromChannels: String { Localization.translate(key: "SelectivePrivacy.GiftChannels.FromChannels", hash: 0x747d64e0fe51da9f) }
        static var savedMusic: String { Localization.translate(key: "SelectivePrivacy.SavedMusic", hash: 0x149b79d1b3cdf905) }
    }

    enum sessionPreview {
        static var acceptCalls: String { Localization.translate(key: "SessionPreview.Accept.Calls", hash: 0xa349ef3c611f2af0) }
        static var acceptHeader: String { Localization.translate(key: "SessionPreview.AcceptHeader", hash: 0x2d331d0508d4e8c8) }
        static var acceptSecret: String { Localization.translate(key: "SessionPreview.Accept.Secret", hash: 0x8c2bd5fa98890b9b) }
    }

    enum settingsSearch {
        static var emptyItem: String { Localization.translate(key: "SettingsSearch.EmptyItem", hash: 0xa954c6a76716187c) }
        static var recent: String { Localization.translate(key: "SettingsSearch.Recent", hash: 0xce55f4f59762860e) }
        static var recentClear: String { Localization.translate(key: "SettingsSearch.Recent.Clear", hash: 0x60805704e33554c7) }
        static var synonymsAppLanguage: String { Localization.translate(key: "SettingsSearch.Synonyms.AppLanguage", hash: 0x55832df5d2e6dc09) }
        static var synonymsAppearanceAutoNightTheme: String { Localization.translate(key: "SettingsSearch.Synonyms.Appearance.AutoNightTheme", hash: 0x199bb672ad274068) }
        static var synonymsAppearanceChatBackground: String { Localization.translate(key: "SettingsSearch.Synonyms.Appearance.ChatBackground", hash: 0x6e02e741de74aded) }
        static var synonymsAppearanceChatMode: String { Localization.translate(key: "SettingsSearch.Synonyms.Appearance.ChatMode", hash: 0x66df87f6f8b673ba) }
        static var synonymsAppearanceColorTheme: String { Localization.translate(key: "SettingsSearch.Synonyms.Appearance.ColorTheme", hash: 0xeca8ed2984714e21) }
        static var synonymsAppearanceTextSize: String { Localization.translate(key: "SettingsSearch.Synonyms.Appearance.TextSize", hash: 0xd3bb0a110e94d88a) }
        static var synonymsAppearanceTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Appearance.Title", hash: 0x765663674bda7b83) }
        static var synonymsDataAutoDownloadReset: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.AutoDownloadReset", hash: 0xcb5d6f2dea0996da) }
        static var synonymsDataAutoplayGifs: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.AutoplayGifs", hash: 0xfc5e5bc764c7889a) }
        static var synonymsDataAutoplayVideos: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.AutoplayVideos", hash: 0xd96d7280e1f82f27) }
        static var synonymsDataNetworkUsage: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.NetworkUsage", hash: 0xb4f48216a33b3691) }
        static var synonymsDataStorageClearCache: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.Storage.ClearCache", hash: 0x4630ac734a9ebd84) }
        static var synonymsDataStorageKeepMedia: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.Storage.KeepMedia", hash: 0x7c30e1d828775f11) }
        static var synonymsDataStorageTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.Storage.Title", hash: 0x045857896b6f41c6) }
        static var synonymsDataTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Data.Title", hash: 0x5585d128e2592ef4) }
        static var synonymsEditProfileAddAccount: String { Localization.translate(key: "SettingsSearch.Synonyms.EditProfile.AddAccount", hash: 0x78e4e829a2aa6b6a) }
        static var synonymsEditProfileLogout: String { Localization.translate(key: "SettingsSearch.Synonyms.EditProfile.Logout", hash: 0x62c41a735df4ed6a) }
        static var synonymsEditProfilePhoneNumber: String { Localization.translate(key: "SettingsSearch.Synonyms.EditProfile.PhoneNumber", hash: 0x80944c261b9f6e8d) }
        static var synonymsEditProfileTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.EditProfile.Title", hash: 0xc3507957fb591b00) }
        static var synonymsEditProfileUsername: String { Localization.translate(key: "SettingsSearch.Synonyms.EditProfile.Username", hash: 0xc3aa4d1f6b8ced43) }
        static var synonymsFAQ: String { Localization.translate(key: "SettingsSearch.Synonyms.FAQ", hash: 0xe1967a34fd951cc2) }
        static var synonymsNotificationsBadgeCountUnreadMessages: String { Localization.translate(key: "SettingsSearch.Synonyms.Notifications.BadgeCountUnreadMessages", hash: 0xbaf3ab588241e851) }
        static var synonymsNotificationsBadgeIncludeMutedChannels: String { Localization.translate(key: "SettingsSearch.Synonyms.Notifications.BadgeIncludeMutedChannels", hash: 0x35dac8f1046f3bb0) }
        static var synonymsNotificationsContactJoined: String { Localization.translate(key: "SettingsSearch.Synonyms.Notifications.ContactJoined", hash: 0xfeacb769012dc5f2) }
        static var synonymsNotificationsMessageNotificationsPreview: String { Localization.translate(key: "SettingsSearch.Synonyms.Notifications.MessageNotificationsPreview", hash: 0x4680a79da2b538a8) }
        static var synonymsNotificationsResetAllNotifications: String { Localization.translate(key: "SettingsSearch.Synonyms.Notifications.ResetAllNotifications", hash: 0x3b8d9b3724052d59) }
        static var synonymsNotificationsTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Notifications.Title", hash: 0xb7defac281c8d027) }
        static var synonymsPrivacyAuthSessions: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.AuthSessions", hash: 0xb6a10a8e7ba0dd47) }
        static var synonymsPrivacyBlockedUsers: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.BlockedUsers", hash: 0x18ef1286551b281a) }
        static var synonymsPrivacyCalls: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.Calls", hash: 0x7af9f2262e37f9b0) }
        static var synonymsPrivacyDataDeleteDrafts: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.Data.DeleteDrafts", hash: 0x009879f7b14ed7dc) }
        static var synonymsPrivacyDataTopPeers: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.Data.TopPeers", hash: 0x0ecc65e1fbb77fc4) }
        static var synonymsPrivacyDeleteAccountIfAwayFor: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.DeleteAccountIfAwayFor", hash: 0x6688eb9b241c04b6) }
        static var synonymsPrivacyForwards: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.Forwards", hash: 0x07e363a43301c1b8) }
        static var synonymsPrivacyGroupsAndChannels: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.GroupsAndChannels", hash: 0x1f7b0a2879383715) }
        static var synonymsPrivacyLastSeen: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.LastSeen", hash: 0x0b966ffd72a545e9) }
        static var synonymsPrivacyProfilePhoto: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.ProfilePhoto", hash: 0x8b50753e9ca43fa9) }
        static var synonymsPrivacyTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.Title", hash: 0x7958a3d310eb2a45) }
        static var synonymsPrivacyTwoStepAuth: String { Localization.translate(key: "SettingsSearch.Synonyms.Privacy.TwoStepAuth", hash: 0xb35590ec99e15c4c) }
        static var synonymsProxyAddProxy: String { Localization.translate(key: "SettingsSearch.Synonyms.Proxy.AddProxy", hash: 0x7527f7d404ebf075) }
        static var synonymsProxyTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Proxy.Title", hash: 0x53b94ecba9955aa4) }
        static var synonymsProxyUseForCalls: String { Localization.translate(key: "SettingsSearch.Synonyms.Proxy.UseForCalls", hash: 0xf2cac00bff7e5da4) }
        static var synonymsStickersArchivedPacks: String { Localization.translate(key: "SettingsSearch.Synonyms.Stickers.ArchivedPacks", hash: 0x19af8194566175a3) }
        static var synonymsStickersFeaturedPacks: String { Localization.translate(key: "SettingsSearch.Synonyms.Stickers.FeaturedPacks", hash: 0x12c8c189ea16f1fe) }
        static var synonymsStickersSuggestStickers: String { Localization.translate(key: "SettingsSearch.Synonyms.Stickers.SuggestStickers", hash: 0xd6efc1d20b1d0dbb) }
        static var synonymsStickersTitle: String { Localization.translate(key: "SettingsSearch.Synonyms.Stickers.Title", hash: 0xfa5469ca6f13cc2b) }
        static var synonymsSupport: String { Localization.translate(key: "SettingsSearch.Synonyms.Support", hash: 0x19446088782793a9) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum shortcutsController {
        static var chat: String { Localization.translate(key: "ShortcutsController.Chat", hash: 0xe9859c5339e006e7) }
        static var chatEditLastMessage: String { Localization.translate(key: "ShortcutsController.Chat.EditLastMessage", hash: 0xd255b1d6bc79cd00) }
        static var chatOpenInfo: String { Localization.translate(key: "ShortcutsController.Chat.OpenInfo", hash: 0x1e60ac6dd93fb5da) }
        static var chatRecordVoiceMessage: String { Localization.translate(key: "ShortcutsController.Chat.RecordVoiceMessage", hash: 0x784d0b9536a3411d) }
        static var chatSearchMessages: String { Localization.translate(key: "ShortcutsController.Chat.SearchMessages", hash: 0x40d39b2fced3e4a1) }
        static var chatSelectMessageToReply: String { Localization.translate(key: "ShortcutsController.Chat.SelectMessageToReply", hash: 0x6bd27e83a9a118ae) }
        static var gestures: String { Localization.translate(key: "ShortcutsController.Gestures", hash: 0x857d048410275268) }
        static var gesturesChatAction: String { Localization.translate(key: "ShortcutsController.Gestures.ChatAction", hash: 0xe89cb29da58b820a) }
        static var gesturesChatActionValue: String { Localization.translate(key: "ShortcutsController.Gestures.ChatAction.Value", hash: 0x437db77b52cd1939) }
        static var gesturesNavigation: String { Localization.translate(key: "ShortcutsController.Gestures.Navigation", hash: 0x1c5667115c4c52f0) }
        static var gesturesNavigationsValue: String { Localization.translate(key: "ShortcutsController.Gestures.Navigations.Value", hash: 0x1d971d84d716747c) }
        static var gesturesReply: String { Localization.translate(key: "ShortcutsController.Gestures.Reply", hash: 0xa1a9490006059a9c) }
        static var gesturesReplyValue: String { Localization.translate(key: "ShortcutsController.Gestures.Reply.Value", hash: 0x5ea07c30a5bfc4cc) }
        static var gesturesStickers: String { Localization.translate(key: "ShortcutsController.Gestures.Stickers", hash: 0x61ddd6ffd97e1f43) }
        static var gesturesStickersValue: String { Localization.translate(key: "ShortcutsController.Gestures.Stickers.Value", hash: 0xacd566a9bee0f8e0) }
        static var markdown: String { Localization.translate(key: "ShortcutsController.Markdown", hash: 0x1ecd3ee90666595e) }
        static var markdownBold: String { Localization.translate(key: "ShortcutsController.Markdown.Bold", hash: 0x1fd4582031f9845d) }
        static var markdownHyperlink: String { Localization.translate(key: "ShortcutsController.Markdown.Hyperlink", hash: 0xf23ea00d9bccb898) }
        static var markdownItalic: String { Localization.translate(key: "ShortcutsController.Markdown.Italic", hash: 0x9bef7bbd85815cb0) }
        static var markdownMonospace: String { Localization.translate(key: "ShortcutsController.Markdown.Monospace", hash: 0xb3f2f1f808df51b9) }
        static var markdownStrikethrough: String { Localization.translate(key: "ShortcutsController.Markdown.Strikethrough", hash: 0xd15ca0478fbc0b6b) }
        static var mouse: String { Localization.translate(key: "ShortcutsController.Mouse", hash: 0xae1db3075c50f1d1) }
        static var mouseFastReply: String { Localization.translate(key: "ShortcutsController.Mouse.FastReply", hash: 0x0442435e402f356d) }
        static var mouseFastReplyValue: String { Localization.translate(key: "ShortcutsController.Mouse.FastReply.Value", hash: 0xed8eda056a89a104) }
        static var mouseScheduleMessage: String { Localization.translate(key: "ShortcutsController.Mouse.ScheduleMessage", hash: 0xd8a284c3ed7403d9) }
        static var mouseScheduleMessageValue: String { Localization.translate(key: "ShortcutsController.Mouse.ScheduleMessage.Value", hash: 0x205c731c6964de9e) }
        static var others: String { Localization.translate(key: "ShortcutsController.Others", hash: 0xb6067c8b31b9c7cb) }
        static var othersLockByPasscode: String { Localization.translate(key: "ShortcutsController.Others.LockByPasscode", hash: 0x0493a2b00b3d2a65) }
        static var search: String { Localization.translate(key: "ShortcutsController.Search", hash: 0xb072bfc31598079c) }
        static var searchGlobalSearch: String { Localization.translate(key: "ShortcutsController.Search.GlobalSearch", hash: 0xe69cc26924410423) }
        static var searchQuickSearch: String { Localization.translate(key: "ShortcutsController.Search.QuickSearch", hash: 0x283dd5e1bfb848c9) }
        static var searchSwitchAccount: String { Localization.translate(key: "ShortcutsController.Search.SwitchAccount", hash: 0x61dbd72aceaf568f) }
        static var videoChat: String { Localization.translate(key: "ShortcutsController.VideoChat", hash: 0xfc052272924a7a40) }
        static var videoChatToggleCamera: String { Localization.translate(key: "ShortcutsController.VideoChat.ToggleCamera", hash: 0x17af839c32de93fb) }
        static var videoChatToggleScreencast: String { Localization.translate(key: "ShortcutsController.VideoChat.ToggleScreencast", hash: 0xe6e83585faaa7ed5) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
        static var nftSellHeader: String { Localization.translate(key: "Star.Nft.Sell.Header", hash: 0x45b1a8af73fe6b47) }
        static func nftSellInfo(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Sell.Info", hash: 0x2db598c6cc753c86, [p1]) }
    }

    enum stickers {
        static var suggestStickers: String { Localization.translate(key: "Stickers.SuggestStickers", hash: 0x75dfb2a07ef6e5cb) }
    }

    enum storageUsage {
        static var keepMedia: String { Localization.translate(key: "StorageUsage.KeepMedia", hash: 0x2339d0f42f79d07c) }
    }

    enum suggest {
        static var frequentContacts: String { Localization.translate(key: "Suggest.Frequent.Contacts", hash: 0x713620e0b49f82fa) }
        static var frequentContactsAlert: String { Localization.translate(key: "Suggest.Frequent.Contacts.Alert", hash: 0xe50da909f5bad8fd) }
        static var frequentContactsDesc: String { Localization.translate(key: "Suggest.Frequent.Contacts.Desc", hash: 0x6768532d2024af1e) }
    }

    enum telegram {
        static var appearanceViewController: String { Localization.translate(key: "Telegram.AppearanceViewController", hash: 0x573c298b4a22d36d) }
        static var generalSettingsViewController: String { Localization.translate(key: "Telegram.GeneralSettingsViewController", hash: 0x5b3e1c6e8b5090e7) }
        static var languageViewController: String { Localization.translate(key: "Telegram.LanguageViewController", hash: 0x2149c4dd35e5f362) }
        static var notificationSettingsViewController: String { Localization.translate(key: "Telegram.NotificationSettingsViewController", hash: 0x38294d2cd069363f) }
        static var privacyAndSecurityViewController: String { Localization.translate(key: "Telegram.PrivacyAndSecurityViewController", hash: 0x71796dd5d894e73b) }
        static var usernameSettingsViewController: String { Localization.translate(key: "Telegram.UsernameSettingsViewController", hash: 0x57473ce9f0d9b50f) }
        static var webSessionsController: String { Localization.translate(key: "Telegram.WebSessionsController", hash: 0x835007d4dffb9863) }
    }

    enum textView {
        static var transformQuote: String { Localization.translate(key: "TextView.Transform.Quote", hash: 0xfc0cad4050c0e47d) }
        static var transformRemoveAll: String { Localization.translate(key: "TextView.Transform.RemoveAll", hash: 0x14e58347c1ca1951) }
        static var transformSpoiler: String { Localization.translate(key: "TextView.Transform.Spoiler", hash: 0xab4fe9d5d8f6e3b5) }
        static var transformUnderline: String { Localization.translate(key: "TextView.Transform.Underline", hash: 0x012fe699176fd594) }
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

    enum twoStep {
        static var authEmailSkip: String { Localization.translate(key: "TwoStep.AuthEmailSkip", hash: 0x0cbe22f1030d0db5) }
    }

    enum twoStepAuth {
        static var anError: String { Localization.translate(key: "TwoStepAuth.AnError", hash: 0x425a4cc269251032) }
        static var cancelReset: String { Localization.translate(key: "TwoStepAuth.CancelReset", hash: 0x3096f059688deb2f) }
        static var cancelResetConfirm: String { Localization.translate(key: "TwoStepAuth.CancelReset.Confirm", hash: 0x4e44080237db9399) }
        static var cancelResetText: String { Localization.translate(key: "TwoStepAuth.CancelReset.Text", hash: 0x4ecdba59ddbc13a6) }
        static var changeEmail: String { Localization.translate(key: "TwoStepAuth.ChangeEmail", hash: 0xc1eed20dc340e73b) }
        static var changePassword: String { Localization.translate(key: "TwoStepAuth.ChangePassword", hash: 0xfca225175ab69e66) }
        static var changePasswordDesc: String { Localization.translate(key: "TwoStepAuth.ChangePasswordDesc", hash: 0xf12d824ee5055b64) }
        static var confirmDisablePassword: String { Localization.translate(key: "TwoStepAuth.Confirm.DisablePassword", hash: 0x509198e4fad4db1e) }
        static func confirmEmailCodeDesc(_ p1: String) -> String { Localization.translate(key: "TwoStepAuth.ConfirmEmailCodeDesc", hash: 0x70b45532a7d64dcb, [p1]) }
        static var confirmationAbort: String { Localization.translate(key: "TwoStepAuth.ConfirmationAbort", hash: 0xca254b162c13ff84) }
        static var confirmationTextNew: String { Localization.translate(key: "TwoStepAuth.ConfirmationTextNew", hash: 0x71f38c108e34fc40) }
        static var email: String { Localization.translate(key: "TwoStepAuth.Email", hash: 0x5d9ce35b5e38f4c1) }
        static var emailCodeExpired: String { Localization.translate(key: "TwoStepAuth.EmailCodeExpired", hash: 0xb6d3f1fc79bce286) }
        static var emailCodeInvalid: String { Localization.translate(key: "TwoStepAuth.EmailCodeInvalid", hash: 0x5606ecc629025663) }
        static var emailHelp: String { Localization.translate(key: "TwoStepAuth.EmailHelp", hash: 0x7b76f0a3c801a052) }
        static var emailHelpChange: String { Localization.translate(key: "TwoStepAuth.EmailHelpChange", hash: 0x018c45f82417b0fe) }
        static var emailInvalid: String { Localization.translate(key: "TwoStepAuth.EmailInvalid", hash: 0x18391a797049f6d8) }
        static var emailSent: String { Localization.translate(key: "TwoStepAuth.EmailSent", hash: 0x9e1e4451f75c7de0) }
        static var emailSkipAlert: String { Localization.translate(key: "TwoStepAuth.EmailSkipAlert", hash: 0xa8e954d94358bc71) }
        static var enterEmailCode: String { Localization.translate(key: "TwoStepAuth.EnterEmailCode", hash: 0x9888bcec5981f4c4) }
        static var enterPasswordForgot: String { Localization.translate(key: "TwoStepAuth.EnterPasswordForgot", hash: 0xadff7eaf4abd6b38) }
        static var enterPasswordHelp: String { Localization.translate(key: "TwoStepAuth.EnterPasswordHelp", hash: 0xad0cd5b3e4202d37) }
        static func enterPasswordHint(_ p1: String) -> String { Localization.translate(key: "TwoStepAuth.EnterPasswordHint", hash: 0xab016d9720de16ed, [p1]) }
        static var enterPasswordPassword: String { Localization.translate(key: "TwoStepAuth.EnterPasswordPassword", hash: 0x86126e9fcc6103d3) }
        static var errorGeneric: String { Localization.translate(key: "TwoStepAuth.Error.Generic", hash: 0x6624467693d82f76) }
        static var errorHaventEmailNew: String { Localization.translate(key: "TwoStepAuth.Error.HaventEmailNew", hash: 0xca8580d6c90952a7) }
        static var errorHaventEmailReset: String { Localization.translate(key: "TwoStepAuth.Error.HaventEmail.Reset", hash: 0x668fc5d8a3c14d78) }
        static var errorHaventEmailResetHeader: String { Localization.translate(key: "TwoStepAuth.Error.HaventEmail.ResetHeader", hash: 0xa3eb8b81ed5105bd) }
        static var errorInvalidEmail: String { Localization.translate(key: "TwoStepAuth.Error.InvalidEmail", hash: 0xd7c3702d654e5eda) }
        static var errorLimitExceeded: String { Localization.translate(key: "TwoStepAuth.Error.LimitExceeded", hash: 0x5efef55eecd7e447) }
        static var floodError: String { Localization.translate(key: "TwoStepAuth.FloodError", hash: 0x93235f5b577ac241) }
        static var genericError: String { Localization.translate(key: "TwoStepAuth.GenericError", hash: 0xfbb0d0050131d46e) }
        static var genericHelp: String { Localization.translate(key: "TwoStepAuth.GenericHelp", hash: 0xa26bf16aaf72b558) }
        static var invalidPasswordError: String { Localization.translate(key: "TwoStepAuth.InvalidPasswordError", hash: 0x490cbb1d54ece0ec) }
        static var recoveryCode: String { Localization.translate(key: "TwoStepAuth.RecoveryCode", hash: 0xea1f39d94ff10087) }
        static var recoveryCodeExpired: String { Localization.translate(key: "TwoStepAuth.RecoveryCodeExpired", hash: 0xb55b04ac63e2eda4) }
        static var recoveryCodeHelp: String { Localization.translate(key: "TwoStepAuth.RecoveryCodeHelp", hash: 0x88ea38b6803be6b0) }
        static var recoveryCodeInvalid: String { Localization.translate(key: "TwoStepAuth.RecoveryCodeInvalid", hash: 0x820d988d89074fe2) }
        static var recoveryEmailResetText: String { Localization.translate(key: "TwoStepAuth.RecoveryEmailResetText", hash: 0x860b8726b58de462) }
        static func recoveryEmailUnavailableNew(_ p1: String) -> String { Localization.translate(key: "TwoStepAuth.RecoveryEmailUnavailableNew", hash: 0x4268a1488aa8468e, [p1]) }
        static var recoveryTitle: String { Localization.translate(key: "TwoStepAuth.RecoveryTitle", hash: 0x12f5cbbe3dc5b8a5) }
        static var removePassword: String { Localization.translate(key: "TwoStepAuth.RemovePassword", hash: 0x1c00ad4cbdfdfd68) }
        static var reset: String { Localization.translate(key: "TwoStepAuth.Reset", hash: 0xce92e98ed3e1382b) }
        static func resetPending(_ p1: String) -> String { Localization.translate(key: "TwoStepAuth.ResetPending", hash: 0xe8792cf1e3a8b8ff, [p1]) }
        static var resetSuccess: String { Localization.translate(key: "TwoStepAuth.ResetSuccess", hash: 0xbc3383f05d07dcb4) }
        static var resetSuccessHeader: String { Localization.translate(key: "TwoStepAuth.ResetSuccess.Header", hash: 0x52ee7bcba19ae5b9) }
        static var setPassword: String { Localization.translate(key: "TwoStepAuth.SetPassword", hash: 0xbf8372d36b2591a6) }
        static var setPasswordHelp: String { Localization.translate(key: "TwoStepAuth.SetPasswordHelp", hash: 0xe803f9063be8c004) }
        static var setupEmail: String { Localization.translate(key: "TwoStepAuth.SetupEmail", hash: 0xcd60a35d3ff43550) }
        static var setupEmailTitle: String { Localization.translate(key: "TwoStepAuth.SetupEmailTitle", hash: 0x0f464756b16cbe44) }
        static var setupHintDesc: String { Localization.translate(key: "TwoStepAuth.SetupHintDesc", hash: 0x9f9f1f702677da9a) }
        static var setupHintPlaceholder: String { Localization.translate(key: "TwoStepAuth.SetupHintPlaceholder", hash: 0x4e2ca186a65e6ba7) }
        static var setupHintTitle: String { Localization.translate(key: "TwoStepAuth.SetupHintTitle", hash: 0x330ada9444e85727) }
        static var setupPasswordConfirmFailed: String { Localization.translate(key: "TwoStepAuth.SetupPasswordConfirmFailed", hash: 0x67e2ea648e6ca5ee) }
        static var setupPasswordConfirmPassword: String { Localization.translate(key: "TwoStepAuth.SetupPasswordConfirmPassword", hash: 0x7a713f9866b1d430) }
        static var setupPasswordDesc: String { Localization.translate(key: "TwoStepAuth.SetupPasswordDesc", hash: 0x39bea8274b59f5ba) }
        static var setupPasswordTitle: String { Localization.translate(key: "TwoStepAuth.SetupPasswordTitle", hash: 0x580b541c84f15b8b) }
        static func unableToReset(_ p1: String) -> String { Localization.translate(key: "TwoStepAuth.UnableToReset", hash: 0x7209ec4333d05a9d, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum update {
        static var updateTelegram: String { Localization.translate(key: "Update.UpdateTelegram", hash: 0x8e351ca0a67120f6) }
    }

    enum username {
        static var activateInfo: String { Localization.translate(key: "Username.Activate.Info", hash: 0xea642bed2b229422) }
        static var activateOk: String { Localization.translate(key: "Username.Activate.Ok", hash: 0xafcdb1c6301bf7ae) }
        static var activateTitle: String { Localization.translate(key: "Username.Activate.Title", hash: 0x762702eded56355b) }
        static var active: String { Localization.translate(key: "Username.Active", hash: 0xf63059bebc40c162) }
        static var deactivateInfo: String { Localization.translate(key: "Username.Deactivate.Info", hash: 0x0bd88e62121285f6) }
        static var deactivateOk: String { Localization.translate(key: "Username.Deactivate.Ok", hash: 0xaf047a0eaedc5a26) }
        static var deactivateTitle: String { Localization.translate(key: "Username.Deactivate.Title", hash: 0xe87a71c04a03ef26) }
        static var listInfo: String { Localization.translate(key: "Username.List.Info", hash: 0x79e0a872bd9caa93) }
        static var listTitle: String { Localization.translate(key: "Username.List.Title", hash: 0x8088878258ad119f) }
        static var notActive: String { Localization.translate(key: "Username.NotActive", hash: 0x1fcb4751ae52cef1) }
        static var usernamePurchaseAvailable: String { Localization.translate(key: "Username.UsernamePurchaseAvailable", hash: 0xec99b24764cb60ba) }
    }

    enum usernameSettings {
        static func available(_ p1: String) -> String { Localization.translate(key: "UsernameSettings.available", hash: 0x65b250ee1083c9c7, [p1]) }
        static var changeDescription: String { Localization.translate(key: "UsernameSettings.ChangeDescription", hash: 0x093aed0bcea8f8ee) }
        static var inputPlaceholder: String { Localization.translate(key: "UsernameSettings.InputPlaceholder", hash: 0x7baf59154497ec26) }
    }

    enum videoAvatar {
        static var chooseDescProfile: String { Localization.translate(key: "VideoAvatar.ChooseDesc.Profile", hash: 0x2d183a5614235d9f) }
    }

    enum voiceOver {
        static var colorBlack: String { Localization.translate(key: "VoiceOver.Color.Black", hash: 0x2cea86d848e8fec3) }
        static var colorBlue: String { Localization.translate(key: "VoiceOver.Color.Blue", hash: 0x2f27ca05f0440ca7) }
        static var colorCyan: String { Localization.translate(key: "VoiceOver.Color.Cyan", hash: 0x5e77ae307db00734) }
        static var colorGray: String { Localization.translate(key: "VoiceOver.Color.Gray", hash: 0xfced82752acc6429) }
        static var colorGreen: String { Localization.translate(key: "VoiceOver.Color.Green", hash: 0x6fcc7bd8ef382863) }
        static var colorOrange: String { Localization.translate(key: "VoiceOver.Color.Orange", hash: 0xe10d866caa09ef7b) }
        static var colorPink: String { Localization.translate(key: "VoiceOver.Color.Pink", hash: 0xa378b89bf4aa975d) }
        static var colorRed: String { Localization.translate(key: "VoiceOver.Color.Red", hash: 0x8ae1612de303c046) }
        static var colorViolet: String { Localization.translate(key: "VoiceOver.Color.Violet", hash: 0x5d16cf013a7ed063) }
        static var colorWhite: String { Localization.translate(key: "VoiceOver.Color.White", hash: 0x89f611b403eb7d07) }
        static var colorYellow: String { Localization.translate(key: "VoiceOver.Color.Yellow", hash: 0xeeea76caf750eaa2) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonColor: String { Localization.translate(key: "VoiceOver.Common.Color", hash: 0xd6d69341e4f94660) }
        static var commonCustomColor: String { Localization.translate(key: "VoiceOver.Common.CustomColor", hash: 0x62783e18a9d6848b) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonQRCode: String { Localization.translate(key: "VoiceOver.Common.QRCode", hash: 0x5414db2d26ba252c) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonShare: String { Localization.translate(key: "VoiceOver.Common.Share", hash: 0x3efb8f7b007b259b) }
        static var commonTheme: String { Localization.translate(key: "VoiceOver.Common.Theme", hash: 0x398b9bea210520d6) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
        static var segmentApplyColorTo: String { Localization.translate(key: "VoiceOver.Segment.ApplyColorTo", hash: 0xe37859a27079194d) }
    }
}
