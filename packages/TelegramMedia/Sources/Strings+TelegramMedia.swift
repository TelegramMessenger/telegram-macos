import Foundation
import Localization

enum L {
    enum appUpdate {
        static var downloading: String { Localization.translate(key: "AppUpdate.Downloading", hash: 0xd799f380db6a65f3) }
    }

    enum audio {
        static var unknownArtist: String { Localization.translate(key: "Audio.UnknownArtist", hash: 0xae138b7c579198ca) }
        static var untitledSong: String { Localization.translate(key: "Audio.UntitledSong", hash: 0x03d2258778e496db) }
    }

    enum audioController {
        static var videoMessage: String { Localization.translate(key: "AudioController.videoMessage", hash: 0x511a47f20202baf7) }
        static var voiceMessage: String { Localization.translate(key: "AudioController.voiceMessage", hash: 0xa84636425ab9b311) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
    }

    enum downloads {
        static var quitAnyway: String { Localization.translate(key: "Downloads.QuitAnyway", hash: 0x2c27f1f17b254514) }
    }

    enum lockdown {
        static var blockedNonContactMedia: String { Localization.translate(key: "Lockdown.Blocked.NonContactMedia", hash: 0x48294ac90b9f0fc0) }
        static var blockedRiskyFiles: String { Localization.translate(key: "Lockdown.Blocked.RiskyFiles", hash: 0x95b93012f211fcdf) }
        static var confirmShowMedia: String { Localization.translate(key: "Lockdown.Confirm.ShowMedia", hash: 0xdd3fe2dfdcb535c2) }
        static var confirmShowMediaInfo: String { Localization.translate(key: "Lockdown.Confirm.ShowMediaInfo", hash: 0xf1d4d822bb261d8b) }
        static var confirmShowMediaTitle: String { Localization.translate(key: "Lockdown.Confirm.ShowMediaTitle", hash: 0x9a05304fb0ca283e) }
        static var fileActionsDownload: String { Localization.translate(key: "Lockdown.FileActions.Download", hash: 0x4e637a14bd721157) }
        static func fileActionsDownloadRiskyFileInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.FileActions.DownloadRiskyFileInfo", hash: 0x954c45277f9d4597, [p1]) }
        static var fileActionsDownloadRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.DownloadRiskyFileTitle", hash: 0x47a476a6aad626b8) }
        static var fileActionsExportFile: String { Localization.translate(key: "Lockdown.FileActions.ExportFile", hash: 0xd36cddc0c1bdd863) }
        static func fileActionsExportRiskyFileInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.FileActions.ExportRiskyFileInfo", hash: 0x3b5d2a9025cd65ab, [p1]) }
        static var fileActionsExportRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.ExportRiskyFileTitle", hash: 0x690594c83e631f95) }
        static var fileActionsPlayFile: String { Localization.translate(key: "Lockdown.FileActions.PlayFile", hash: 0x395e75b4a49a37cf) }
        static var fileActionsPlayRiskyFileInfo: String { Localization.translate(key: "Lockdown.FileActions.PlayRiskyFileInfo", hash: 0xbd7ef79c23972d84) }
        static var fileActionsPlayRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.PlayRiskyFileTitle", hash: 0x0e4a1f597ff7eedf) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum quickLook {
        static var preview: String { Localization.translate(key: "QuickLook.Preview", hash: 0x0c996ba415d06607) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
