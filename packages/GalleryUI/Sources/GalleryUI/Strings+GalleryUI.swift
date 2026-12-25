import Foundation
import Localization

enum L {
    enum alert {
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum appearanceSettings {
        static var chatPreviewUserName1: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName1", hash: 0x0d4c67feaaaf3688) }
        static var chatPreviewUserName2: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName2", hash: 0x1e7416f5e94959fc) }
    }

    enum chat {
        static func contextFavoriteGifsLimitInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Info", hash: 0x038dce3abaeb7ad8, [p1]) }
        static var contextFavoriteGifsLimitTitle: String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Title", hash: 0x0a8487e6086efd15) }
        static var disableAdTooltip: String { Localization.translate(key: "Chat.DisableAd.Tooltip", hash: 0x8a1d62821e909cf4) }
        static var fileQuickLookMalf: String { Localization.translate(key: "Chat.File.QuickLook.Malf", hash: 0xdc13308c6dac2115) }
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var listVideo: String { Localization.translate(key: "Chat.List.Video", hash: 0x11df520fbb8a6b5b) }
    }

    enum chatMessage {
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredReportLearnMore: String { Localization.translate(key: "ChatMessage.Sponsored.Report.LearnMore", hash: 0xb38d3cbc8efea94e) }
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
    }

    enum gallery {
        static var contactPhotoByYou: String { Localization.translate(key: "Gallery.Contact.PhotoByYou", hash: 0x8092976330532c45) }
        static var contextAlertDownloaded: String { Localization.translate(key: "Gallery.Context.Alert.Downloaded", hash: 0x00caf6f94ac61382) }
        static var contextAlertDownloading: String { Localization.translate(key: "Gallery.Context.Alert.Downloading", hash: 0x8a48ddcb1faa4a16) }
        static var publicPhoto: String { Localization.translate(key: "Gallery.PublicPhoto", hash: 0x9c7efc5cbb7f6bdc) }
    }

    enum lockdown {
        static var blockedRiskyFiles: String { Localization.translate(key: "Lockdown.Blocked.RiskyFiles", hash: 0x95b93012f211fcdf) }
    }

    enum quickLook {
        static var preview: String { Localization.translate(key: "QuickLook.Preview", hash: 0x0c996ba415d06607) }
        static func previewDisguisedArchiveInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedArchiveInfo", hash: 0xa2e7de763d23ecd9, [p1]) }
        static func previewDisguisedPDFInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedPDFInfo", hash: 0x5dad2ca0fc62cc08, [p1]) }
        static func previewDisguisedProgramInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedProgramInfo", hash: 0x5cc2473a76ecd035, [p1]) }
        static func previewDisguisedScriptInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedScriptInfo", hash: 0x33b8d06eed206b05, [p1]) }
        static var previewOpenFile: String { Localization.translate(key: "QuickLook.Preview.OpenFile", hash: 0x36e0296ef7caf6cf) }
        static func previewOpenRiskyFileInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.OpenRiskyFileInfo", hash: 0xba87d98f695fa6b8, [p1]) }
        static var previewOpenRiskyFileTitle: String { Localization.translate(key: "QuickLook.Preview.OpenRiskyFileTitle", hash: 0x51a1ac854de041a9) }
        static var previewRiskyFileBlocked: String { Localization.translate(key: "QuickLook.Preview.RiskyFileBlocked", hash: 0xd7b2fbd9d83efd6a) }
        static func previewRiskyFileBlockedInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.RiskyFileBlockedInfo", hash: 0x38dda688b781e5cd, [p1]) }
        static var previewShowInFinder: String { Localization.translate(key: "QuickLook.Preview.ShowInFinder", hash: 0xf4ae17889cecec50) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
        static var galleryTitle: String { Localization.translate(key: "VoiceOver.Gallery.Title", hash: 0xdd131f62cf100189) }
    }
}
