import Foundation
import Localization

enum L {
    enum business {
        static var linksTooltipSaved: String { Localization.translate(key: "Business.Links.Tooltip.Saved", hash: 0xcedc3d8801f505c1) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
