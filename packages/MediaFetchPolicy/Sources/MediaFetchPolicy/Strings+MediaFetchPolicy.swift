import Foundation
import Localization

enum L {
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
    }

    enum quickLook {
        static var preview: String { Localization.translate(key: "QuickLook.Preview", hash: 0x0c996ba415d06607) }
    }
}
