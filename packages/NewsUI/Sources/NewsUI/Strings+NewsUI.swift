import Foundation
import Localization

enum L {
    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum news {
        static var controllerMoreSimilar: String { Localization.translate(key: "News.Controller.MoreSimilar", hash: 0x510d4e2bfce295d5) }
        static func controllerRemovedFromNews(_ p1: String) -> String { Localization.translate(key: "News.Controller.RemovedFromNews", hash: 0xcb95cea16cda6822, [p1]) }
        static var expandedPostViewShowMore: String { Localization.translate(key: "News.ExpandedPostView.ShowMore", hash: 0xf962151260bbec6e) }
        static var settingsHideLimit: String { Localization.translate(key: "News.Settings.HideLimit", hash: 0x160f4a6532b0aff1) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
