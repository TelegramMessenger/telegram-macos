import Foundation
import Localization

enum L {
    enum business {
        static var linksTooltipSaved: String { Localization.translate(key: "Business.Links.Tooltip.Saved", hash: 0xcedc3d8801f505c1) }
    }

    enum loomDeveloper {
        static var consentBlockedDetail: String { Localization.translate(key: "LoomDeveloper.Consent.BlockedDetail", hash: 0x10ac77ab3e281b84) }
        static var consentBlockedTitle: String { Localization.translate(key: "LoomDeveloper.Consent.BlockedTitle", hash: 0x0cdd648f668a692a) }
        static func consentOriginDemo(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.Consent.OriginDemo", hash: 0x6dbe8a0c8dbf5761, [p1]) }
        static var consentOriginScreen: String { Localization.translate(key: "LoomDeveloper.Consent.OriginScreen", hash: 0xb75bada093ccfc8e) }
        static var consentOriginTyped: String { Localization.translate(key: "LoomDeveloper.Consent.OriginTyped", hash: 0xb92fa7a1495f9751) }
        static var title: String { Localization.translate(key: "LoomDeveloper.Title", hash: 0x2e1816b242968350) }
        static func toolsOpenFolder(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToolsOpenFolder", hash: 0x187d540ae3f65e71, [p1]) }
    }

    enum storageUsage {
        static var mediaVideoMessage: String { Localization.translate(key: "StorageUsage.Media.VideoMessage", hash: 0x4a1797155cf0869d) }
        static var mediaVoice: String { Localization.translate(key: "StorageUsage.Media.Voice", hash: 0x84e36909c9065a67) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
