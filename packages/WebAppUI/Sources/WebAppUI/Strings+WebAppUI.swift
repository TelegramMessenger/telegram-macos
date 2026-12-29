import Foundation
import Localization

enum L {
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
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedMiniApps: String { Localization.translate(key: "Lockdown.Blocked.MiniApps", hash: 0x35998c6cea3db81f) }
        static var confirmOpen: String { Localization.translate(key: "Lockdown.Confirm.Open", hash: 0x0206bf9c28e69be5) }
        static var confirmOpenMiniAppTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenMiniAppTitle", hash: 0xb14a9f0b7fe0731c) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum navigation {
        static var back: String { Localization.translate(key: "Navigation.back", hash: 0x38fb7e56a236f77c) }
    }

    enum payments {
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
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
        static func firstOpenTerms(_ p1: String) -> String { Localization.translate(key: "WebApp.FirstOpen.Terms", hash: 0xfb5e12d5715bebaa, [p1]) }
        static var locationPermissionAllow: String { Localization.translate(key: "WebApp.LocationPermission.Allow", hash: 0xadb420cc158c4865) }
        static var locationPermissionDecline: String { Localization.translate(key: "WebApp.LocationPermission.Decline", hash: 0xb1a8abf553ed9b99) }
        static func locationPermissionSucceed(_ p1: String) -> String { Localization.translate(key: "WebApp.LocationPermission.Succeed", hash: 0x4061c32522064747, [p1]) }
        static func locationPermissionText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "WebApp.LocationPermission.Text", hash: 0xdaba66ee03a81257, [p1, p2]) }
    }

    enum webBot {
        static func accountDesclaimerDesc(_ p1: String) -> String { Localization.translate(key: "WebBot.Account.Desclaimer.Desc", hash: 0x347be7233789709b, [p1]) }
        static var accountDisclaimerOK: String { Localization.translate(key: "WebBot.Account.Disclaimer.OK", hash: 0xe5828380ee5a4a28) }
        static var accountDisclaimerText: String { Localization.translate(key: "WebBot.Account.Disclaimer.Text", hash: 0x47a32b088ba29b4b) }
        static var accountDisclaimerThird: String { Localization.translate(key: "WebBot.Account.Disclaimer.Third", hash: 0x4140d86d37ba44d6) }
        static var accountDisclaimerTitle: String { Localization.translate(key: "WebBot.Account.Disclaimer.Title", hash: 0xa73a28f1a9191287) }
        static var accountDisclaimerWrite: String { Localization.translate(key: "WebBot.Account.Disclaimer.Write", hash: 0x4eaea6d8aea6b7f9) }
    }

    enum webBrowser {
        static var instantView: String { Localization.translate(key: "WebBrowser.InstantView", hash: 0xcb721ccc5993bed6) }
    }

    enum webapp {
        static var allowMessagesOK: String { Localization.translate(key: "Webapp.AllowMessages.OK", hash: 0x5d9d86f39ee7af6d) }
        static func allowMessagesText(_ p1: String) -> String { Localization.translate(key: "Webapp.AllowMessages.Text", hash: 0x38e903ccc283da40, [p1]) }
        static var allowMessagesTitle: String { Localization.translate(key: "Webapp.AllowMessages.Title", hash: 0xa42b307f48df8454) }
        static var documentDownload: String { Localization.translate(key: "Webapp.Document.Download", hash: 0xaa3889a5c1210beb) }
        static func documentDownloadInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webapp.Document.Download.Info", hash: 0x49b63288bd1c3028, [p1, p2]) }
        static var documentDownloadOK: String { Localization.translate(key: "Webapp.Document.Download.OK", hash: 0xc9726ded4dd172d2) }
        static var documentDownloadPhotoTitle: String { Localization.translate(key: "Webapp.Document.DownloadPhotoTitle", hash: 0x7eac07f46a2d0f8f) }
        static var documentDownloadVideoTitle: String { Localization.translate(key: "Webapp.Document.DownloadVideoTitle", hash: 0x63b437019525e769) }
        static func emojiStatusAllowed(_ p1: String) -> String { Localization.translate(key: "Webapp.EmojiStatus.Allowed", hash: 0x1b0af31d4424726e, [p1]) }
    }

    enum webpage {
        static func modalControllerAccessMiniAppToken(_ p1: String) -> String { Localization.translate(key: "Webpage.ModalController.AccessMiniAppToken", hash: 0x761f2e7434de35a2, [p1]) }
        static var modalControllerDownload: String { Localization.translate(key: "Webpage.ModalController.Download", hash: 0xaaca3a96e359f3c8) }
        static var modalControllerDownloadFileFromMiniAppTitle: String { Localization.translate(key: "Webpage.ModalController.DownloadFileFromMiniAppTitle", hash: 0xb1fa3cf52d4c65d6) }
        static func modalControllerDownloadFileInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webpage.ModalController.DownloadFileInfo", hash: 0xa763b2e7a65c3101, [p1, p2]) }
        static var modalControllerImportExistingMiniAppToken: String { Localization.translate(key: "Webpage.ModalController.ImportExistingMiniAppToken", hash: 0x98d0c05125187c37) }
        static var modalControllerImportToken: String { Localization.translate(key: "Webpage.ModalController.ImportToken", hash: 0xf5b171219d57384f) }
        static func modalControllerImportTokenInformation(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Webpage.ModalController.ImportTokenInformation", hash: 0x2ae514c89c843899, [p1, p2]) }
        static var modalControllerOpenLink: String { Localization.translate(key: "Webpage.ModalController.OpenLink", hash: 0xe5d7c544ca984a24) }
        static var modalControllerOpenLinkTitle: String { Localization.translate(key: "Webpage.ModalController.OpenLinkTitle", hash: 0x907b28edf71007e5) }
    }

    enum website {
        static var controllerOpenLink: String { Localization.translate(key: "Website.Controller.OpenLink", hash: 0xfc78ca23a7d0bed6) }
        static var controllerOpenLinkTitle: String { Localization.translate(key: "Website.Controller.OpenLinkTitle", hash: 0xa215c12a2f1e81f9) }
    }
}
