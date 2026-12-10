import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum bot {
        static var launchApp: String { Localization.translate(key: "Bot.LaunchApp", hash: 0x0842a595c24bbf36) }
        static var moreAbout: String { Localization.translate(key: "Bot.MoreAbout", hash: 0x21c22e1b2c4e8b36) }
    }

    enum botInfo {
        static var launchInfoPrivacyUrl: String { Localization.translate(key: "BotInfo.LaunchInfo.PrivacyUrl", hash: 0xf0d9bc0b41174250) }
    }

    enum browser {
        static func stateOpenMiniAppInfo(_ p1: String) -> String { Localization.translate(key: "Browser.State.OpenMiniAppInfo", hash: 0x4f17cb2a84422065, [p1]) }
    }

    enum chat {
        static var sendJoinRequestInfo: String { Localization.translate(key: "Chat.SendJoinRequest.Info", hash: 0xbe135cb1ad6ff0c0) }
        static var sendJoinRequestTitle: String { Localization.translate(key: "Chat.SendJoinRequest.Title", hash: 0x3e8ddea15bbaa7dc) }
    }

    enum chatList {
        static var appsCloseAll: String { Localization.translate(key: "ChatList.Apps.CloseAll", hash: 0x43d7bfbc57abae54) }
        static var appsPopular: String { Localization.translate(key: "ChatList.Apps.Popular", hash: 0x3a25d91a5fedb07b) }
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum conversation {
        static func shareBotContactConfirmation(_ p1: String) -> String { Localization.translate(key: "Conversation.ShareBotContactConfirmation", hash: 0xbb0c8a2d271896ad, [p1]) }
        static var shareBotContactConfirmationOK: String { Localization.translate(key: "Conversation.ShareBotContactConfirmationOK", hash: 0xccd0b3e134ef0e5d) }
        static var shareBotContactConfirmationTitle: String { Localization.translate(key: "Conversation.ShareBotContactConfirmationTitle", hash: 0x9fcc275f12a04880) }
        static func shareBotContactConfirmationUnblock(_ p1: String) -> String { Localization.translate(key: "Conversation.ShareBotContactConfirmation.Unblock", hash: 0xfa1a326856ed1708, [p1]) }
    }

    enum emoji {
        static var contextSetStatusSuccess: String { Localization.translate(key: "Emoji.Context.SetStatus.Success", hash: 0x34bbf112a7c95df5) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedFileDownloads: String { Localization.translate(key: "Lockdown.Blocked.FileDownloads", hash: 0xc406d707dddecc61) }
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedMiniApps: String { Localization.translate(key: "Lockdown.Blocked.MiniApps", hash: 0x35998c6cea3db81f) }
        static var confirmOpen: String { Localization.translate(key: "Lockdown.Confirm.Open", hash: 0x0206bf9c28e69be5) }
        static var confirmOpenMiniAppTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenMiniAppTitle", hash: 0xb14a9f0b7fe0731c) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
        static var share: String { Localization.translate(key: "Modal.Share", hash: 0xf70fa54a581bb2f4) }
    }

    enum navigation {
        static var back: String { Localization.translate(key: "Navigation.back", hash: 0x38fb7e56a236f77c) }
        static var close: String { Localization.translate(key: "Navigation.Close", hash: 0x0f8046ea7253d2de) }
    }

    enum pageFind {
        static var noResults: String { Localization.translate(key: "PageFind.NoResults", hash: 0x28dd1b15f77c2be6) }
        static var unavailable: String { Localization.translate(key: "PageFind.Unavailable", hash: 0xbe849a2d83f473cc) }
    }

    enum payments {
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum presence {
        static var miniapp: String { Localization.translate(key: "Presence.miniapp", hash: 0xf9966bc42b688d44) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum verifyAge {
        static var alertFailedHeader: String { Localization.translate(key: "VerifyAge.Alert.Failed.Header", hash: 0xebea240ee00ef261) }
        static var alertFailedInfo: String { Localization.translate(key: "VerifyAge.Alert.Failed.Info", hash: 0x92ad98fcfe9078e8) }
        static var alertPassedHeader: String { Localization.translate(key: "VerifyAge.Alert.Passed.Header", hash: 0xad75a24587bbc2ab) }
        static var alertPassedInfo: String { Localization.translate(key: "VerifyAge.Alert.Passed.Info", hash: 0xcb385cbe24aa90b8) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
    }

    enum webApp {
        static var accessAllow: String { Localization.translate(key: "WebApp.Access.Allow", hash: 0x5c406a53a72a6985) }
        static func accessAudio(_ p1: String) -> String { Localization.translate(key: "WebApp.Access.Audio", hash: 0x86c0a935268ea924, [p1]) }
        static func accessAudioVideo(_ p1: String) -> String { Localization.translate(key: "WebApp.Access.AudioVideo", hash: 0x923e9ec27b83a537, [p1]) }
        static var accessDeny: String { Localization.translate(key: "WebApp.Access.Deny", hash: 0xdeecfe0072eff241) }
        static func accessVideo(_ p1: String) -> String { Localization.translate(key: "WebApp.Access.Video", hash: 0xdc5bd361de402d15, [p1]) }
        static func attachRemoveSuccess(_ p1: String) -> String { Localization.translate(key: "WebApp.AttachRemove.Success", hash: 0xdd384e65ba3456b1, [p1]) }
        static func attachSuccess(_ p1: String) -> String { Localization.translate(key: "WebApp.Attach.Success", hash: 0xb753071b9fff5c9e, [p1]) }
        static func biometryConfirmFaceId(_ p1: String) -> String { Localization.translate(key: "WebApp.Biometry.Confirm.FaceId", hash: 0x378fb069a28dd476, [p1]) }
        static func biometryConfirmTouchId(_ p1: String) -> String { Localization.translate(key: "WebApp.Biometry.Confirm.TouchId", hash: 0x97681b0e41b37482, [p1]) }
        static var close: String { Localization.translate(key: "WebApp.Close", hash: 0x3a4d51079dbfc4c4) }
        static var exitFullscreen: String { Localization.translate(key: "WebApp.ExitFullscreen", hash: 0xd97405161f6e7459) }
        static func firstOpenTerms(_ p1: String) -> String { Localization.translate(key: "WebApp.FirstOpen.Terms", hash: 0xfb5e12d5715bebaa, [p1]) }
        static var fullscreen: String { Localization.translate(key: "WebApp.Fullscreen", hash: 0xe1299465e5675e5a) }
        static var installBot: String { Localization.translate(key: "WebApp.InstallBot", hash: 0x5a4a9e3f7ef5d39a) }
        static var locationPermissionAllow: String { Localization.translate(key: "WebApp.LocationPermission.Allow", hash: 0xadb420cc158c4865) }
        static var locationPermissionDecline: String { Localization.translate(key: "WebApp.LocationPermission.Decline", hash: 0xb1a8abf553ed9b99) }
        static var locationPermissionDeniedError: String { Localization.translate(key: "WebApp.LocationPermission.DeniedError", hash: 0xb45fe24815fa67fa) }
        static var locationPermissionDisabledError: String { Localization.translate(key: "WebApp.LocationPermission.DisabledError", hash: 0x23ed5cf1642137c8) }
        static func locationPermissionSucceed(_ p1: String) -> String { Localization.translate(key: "WebApp.LocationPermission.Succeed", hash: 0x4061c32522064747, [p1]) }
        static func locationPermissionText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WebApp.LocationPermission.Text", hash: 0xdaba66ee03a81257, [p1, p2]) }
        static var locationPermissionWifiError: String { Localization.translate(key: "WebApp.LocationPermission.WifiError", hash: 0x4a84f3c0a330d912) }
        static var qrIsNotSupported: String { Localization.translate(key: "WebApp.QrIsNotSupported", hash: 0x989c672291461276) }
        static var reload: String { Localization.translate(key: "WebApp.Reload", hash: 0x6b2226e924c038f2) }
        static var removeBot: String { Localization.translate(key: "WebApp.RemoveBot", hash: 0xf8ef3009875572ff) }
        static var settings: String { Localization.translate(key: "WebApp.Settings", hash: 0x1b879697ba7cf2ef) }
        static var title: String { Localization.translate(key: "WebApp.Title", hash: 0x1852acca3368f89f) }
        static var transferDataAccountHeader: String { Localization.translate(key: "WebApp.TransferData.AccountHeader", hash: 0x23b234e8b7168574) }
        static func transferDataCreatedAt(_ p1: String) -> String { Localization.translate(key: "WebApp.TransferData.CreatedAt", hash: 0xcdb6abcd33a92193, [p1]) }
        static var transferDataImport: String { Localization.translate(key: "WebApp.TransferData.Import", hash: 0xe28b6c6a2912f2a5) }
        static var transferDataImportData: String { Localization.translate(key: "WebApp.TransferData.ImportData", hash: 0xce8d2866a6dcdfc7) }
        static func transferDataRequest(_ p1: String) -> String { Localization.translate(key: "WebApp.TransferData.Request", hash: 0x6d01688ed3508604, [p1]) }
        static var transferDataTransfered: String { Localization.translate(key: "WebApp.TransferData.Transfered", hash: 0xa01e8eeb065ece6d) }
    }

    enum webBot {
        static func accountDesclaimerDesc(_ p1: String) -> String { Localization.translate(key: "WebBot.Account.Desclaimer.Desc", hash: 0x347be7233789709b, [p1]) }
        static var accountDisclaimerOK: String { Localization.translate(key: "WebBot.Account.Disclaimer.OK", hash: 0xe5828380ee5a4a28) }
        static var accountDisclaimerText: String { Localization.translate(key: "WebBot.Account.Disclaimer.Text", hash: 0x47a32b088ba29b4b) }
        static var accountDisclaimerThird: String { Localization.translate(key: "WebBot.Account.Disclaimer.Third", hash: 0x4140d86d37ba44d6) }
        static var accountDisclaimerTitle: String { Localization.translate(key: "WebBot.Account.Disclaimer.Title", hash: 0xa73a28f1a9191287) }
    }

    enum webBrowser {
        static var error: String { Localization.translate(key: "WebBrowser.Error", hash: 0x39382ba678ecfe74) }
        static var instantView: String { Localization.translate(key: "WebBrowser.InstantView", hash: 0xcb721ccc5993bed6) }
        static var openMainPage: String { Localization.translate(key: "WebBrowser.OpenMainPage", hash: 0x6bb803dbc26afccf) }
    }

    enum webapp {
        static var allowMessagesOK: String { Localization.translate(key: "Webapp.AllowMessages.OK", hash: 0x5d9d86f39ee7af6d) }
        static func allowMessagesText(_ p1: String) -> String { Localization.translate(key: "Webapp.AllowMessages.Text", hash: 0x38e903ccc283da40, [p1]) }
        static var allowMessagesTitle: String { Localization.translate(key: "Webapp.AllowMessages.Title", hash: 0xa42b307f48df8454) }
        static var documentDownload: String { Localization.translate(key: "Webapp.Document.Download", hash: 0xaa3889a5c1210beb) }
        static var documentDownloadImage: String { Localization.translate(key: "Webapp.Document.Download.Image", hash: 0xa16d3340244dc1ef) }
        static func documentDownloadInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webapp.Document.Download.Info", hash: 0x49b63288bd1c3028, [p1, p2]) }
        static var documentDownloadOK: String { Localization.translate(key: "Webapp.Document.Download.OK", hash: 0xc9726ded4dd172d2) }
        static var documentDownloadPhotoTitle: String { Localization.translate(key: "Webapp.Document.DownloadPhotoTitle", hash: 0x7eac07f46a2d0f8f) }
        static var documentDownloadVideo: String { Localization.translate(key: "Webapp.Document.Download.Video", hash: 0xe32f6ddf619e38e5) }
        static var documentDownloadVideoTitle: String { Localization.translate(key: "Webapp.Document.DownloadVideoTitle", hash: 0x63b437019525e769) }
        static func emojiStatusAllowed(_ p1: String) -> String { Localization.translate(key: "Webapp.EmojiStatus.Allowed", hash: 0x1b0af31d4424726e, [p1]) }
        static func emojiStatusRequested(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webapp.EmojiStatus.Requested", hash: 0xebf2ef051357ec6f, [p1, p2]) }
        static var emojiStatusRequestedAllow: String { Localization.translate(key: "Webapp.EmojiStatus.Requested.Allow", hash: 0x46ffb685dcc19c3d) }
        static var emojiStatusRequestedDecline: String { Localization.translate(key: "Webapp.EmojiStatus.Requested.Decline", hash: 0xdd103ba5b764dedd) }
        static var setEmojiConfirm: String { Localization.translate(key: "Webapp.SetEmoji.Confirm", hash: 0x5427972d2b39d500) }
        static var setEmojiHeader: String { Localization.translate(key: "Webapp.SetEmoji.Header", hash: 0xd366e8e6dbe58671) }
        static func setEmojiInfo(_ p1: String) -> String { Localization.translate(key: "Webapp.SetEmoji.Info", hash: 0x21f4f94b6bed6d1c, [p1]) }
        static func shareMessageBotInfo(_ p1: String) -> String { Localization.translate(key: "Webapp.ShareMessage.BotInfo", hash: 0xb677139f0d02054f, [p1]) }
        static var shareMessagePreview: String { Localization.translate(key: "Webapp.ShareMessage.Preview", hash: 0x6e9100e1853ff25d) }
        static var shareMessageShare: String { Localization.translate(key: "Webapp.ShareMessage.Share", hash: 0x96e6ff57ca84c54c) }
        static var shareMessageShareWith: String { Localization.translate(key: "Webapp.ShareMessage.ShareWith", hash: 0xeca618636bba38ad) }
    }

    enum webpage {
        static var confirmClose: String { Localization.translate(key: "Webpage.Confirm.Close", hash: 0x8c522d5fc08e01cb) }
        static var confirmOk: String { Localization.translate(key: "Webpage.Confirm.Ok", hash: 0x394c3d079008684a) }
        static func modalControllerAccessMiniAppToken(_ p1: String) -> String { Localization.translate(key: "Webpage.ModalController.AccessMiniAppToken", hash: 0x761f2e7434de35a2, [p1]) }
        static var modalControllerDownload: String { Localization.translate(key: "Webpage.ModalController.Download", hash: 0xaaca3a96e359f3c8) }
        static var modalControllerDownloadFileFromMiniAppTitle: String { Localization.translate(key: "Webpage.ModalController.DownloadFileFromMiniAppTitle", hash: 0xb1fa3cf52d4c65d6) }
        static func modalControllerDownloadFileInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webpage.ModalController.DownloadFileInfo", hash: 0xa763b2e7a65c3101, [p1, p2]) }
        static var modalControllerDownloadedToTemporaryFolder: String { Localization.translate(key: "Webpage.ModalController.DownloadedToTemporaryFolder", hash: 0x96eadd7e1a54998e) }
        static var modalControllerImportExistingMiniAppToken: String { Localization.translate(key: "Webpage.ModalController.ImportExistingMiniAppToken", hash: 0x98d0c05125187c37) }
        static var modalControllerImportToken: String { Localization.translate(key: "Webpage.ModalController.ImportToken", hash: 0xf5b171219d57384f) }
        static func modalControllerImportTokenInformation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webpage.ModalController.ImportTokenInformation", hash: 0x2ae514c89c843899, [p1, p2]) }
        static var modalControllerInviteToBot: String { Localization.translate(key: "Webpage.ModalController.InviteToBot", hash: 0x772b6550f4248379) }
        static var modalControllerOpenLink: String { Localization.translate(key: "Webpage.ModalController.OpenLink", hash: 0xe5d7c544ca984a24) }
        static var modalControllerOpenLinkTitle: String { Localization.translate(key: "Webpage.ModalController.OpenLinkTitle", hash: 0x907b28edf71007e5) }
        static var modalControllerShowInFinder: String { Localization.translate(key: "Webpage.ModalController.ShowInFinder", hash: 0x4ad4a7c1acf000df) }
    }

    enum website {
        static var controllerOpenLink: String { Localization.translate(key: "Website.Controller.OpenLink", hash: 0xfc78ca23a7d0bed6) }
        static var controllerOpenLinkTitle: String { Localization.translate(key: "Website.Controller.OpenLinkTitle", hash: 0xa215c12a2f1e81f9) }
    }
}
